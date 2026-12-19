import json
import os
from contextlib import asynccontextmanager

import psycopg
import redis
from psycopg.rows import dict_row
from fastapi import FastAPI, Header, HTTPException, Query, Response
from pydantic import BaseModel, Field

SCHEMA = """
CREATE TABLE IF NOT EXISTS rivers (id SERIAL PRIMARY KEY, name TEXT NOT NULL UNIQUE, length_km INT NOT NULL CHECK (length_km > 0));
CREATE TABLE IF NOT EXISTS cities (id SERIAL PRIMARY KEY, name TEXT NOT NULL UNIQUE, country TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS river_cities (
  river_id INT REFERENCES rivers ON DELETE CASCADE,
  city_id INT REFERENCES cities ON DELETE CASCADE,
  PRIMARY KEY (river_id, city_id));
"""
SEED = {("Дніпро", 2201): ["Київ", "Запоріжжя"], ("Дністер", 1362): ["Галич", "Заліщики"]}


TTL = int(os.environ.get("CACHE_TTL", "30"))
_redis = None


def cache():
    """Спільний Redis; без REDIS_URL кеш вимкнений. Збій Redis не ламає сервіс (fail-open)."""
    global _redis
    if _redis is None and os.environ.get("REDIS_URL"):
        _redis = redis.Redis.from_url(os.environ["REDIS_URL"], socket_timeout=0.3, socket_connect_timeout=0.3)
    return _redis


def query(sql, params=()):
    # З'єднання на запит: простий stateless-варіант; commit виконує контекстний менеджер
    with psycopg.connect(os.environ["DATABASE_URL"], row_factory=dict_row, connect_timeout=3) as conn:
        cur = conn.execute(sql, params)
        return cur.fetchall() if cur.description else []


def init_db():
    with psycopg.connect(os.environ["DATABASE_URL"]) as conn:
        conn.execute("SELECT pg_advisory_xact_lock(1)")
        conn.execute(SCHEMA)
        if conn.execute("SELECT count(*) FROM rivers").fetchone()[0]:
            return
        for (river, length), cities in SEED.items():
            rid = conn.execute("INSERT INTO rivers (name, length_km) VALUES (%s, %s) RETURNING id", (river, length)).fetchone()[0]
            for city in cities:
                cid = conn.execute("INSERT INTO cities (name, country) VALUES (%s, 'Україна') RETURNING id", (city,)).fetchone()[0]
                conn.execute("INSERT INTO river_cities VALUES (%s, %s)", (rid, cid))


@asynccontextmanager
async def lifespan(_):
    init_db()
    yield


app = FastAPI(title="Річки й міста", version="1.0", lifespan=lifespan)


@app.get("/")
def root():
    return {
        "description": "REST API для управління річками та містами",
        "endpoints": [
            "/health",
            "/rivers",
            "/cities",
            "/docs",
        ],
        "version": "1.1",
    }


class River(BaseModel):
    name: str = Field(min_length=1)
    length_km: int = Field(gt=0)


class City(BaseModel):
    name: str = Field(min_length=1)
    country: str = Field(min_length=1)


def one(rows):
    if not rows:
        raise HTTPException(404, "Не знайдено")
    return rows[0]


def write(sql, params):
    try:
        return query(sql, params)
    except psycopg.errors.UniqueViolation:
        raise HTTPException(409, "Такий запис уже існує")


@app.get("/health")
def health():
    query("SELECT 1")
    return {"status": "ok"}


@app.get("/rivers")
def list_rivers(response: Response, limit: int = Query(100, ge=1, le=1000), cache_control: str | None = Header(None)):
    """Cache-aside. `Cache-Control: no-cache` обходить кеш (для порівняння «без кешу / з кешем»)."""
    r, key = cache(), f"rivers:list:{limit}"
    use = r is not None and cache_control != "no-cache"
    if use:
        try:
            hit = r.get(key)
            r.incr("stats:hits" if hit is not None else "stats:misses")
            if hit is not None:
                response.headers["X-Cache"] = "HIT"
                return json.loads(hit)
        except redis.RedisError:
            use = False
    rows = query("SELECT * FROM rivers ORDER BY id DESC LIMIT %s", (limit,))
    if use:
        try:
            r.setex(key, TTL, json.dumps(rows))
        except redis.RedisError:
            pass
    response.headers["X-Cache"] = "MISS" if use else "BYPASS"
    return rows


@app.get("/stats/cache")
def cache_stats():
    r = cache()
    if r is None:
        return {"enabled": False}
    hits, misses = int(r.get("stats:hits") or 0), int(r.get("stats:misses") or 0)
    return {"enabled": True, "hits": hits, "misses": misses, "hit_ratio": round(hits / (hits + misses), 3) if hits + misses else None}


@app.post("/stats/cache/reset", status_code=204)
def cache_reset():
    if cache():
        cache().delete("stats:hits", "stats:misses")


@app.post("/rivers", status_code=201)
def add_river(r: River):
    return write("INSERT INTO rivers (name, length_km) VALUES (%s, %s) RETURNING *", (r.name, r.length_km))[0]


@app.get("/rivers/{rid}")
def get_river(rid: int):
    return one(query("SELECT * FROM rivers WHERE id = %s", (rid,)))


@app.put("/rivers/{rid}")
def update_river(rid: int, r: River):
    return one(write("UPDATE rivers SET name = %s, length_km = %s WHERE id = %s RETURNING *", (r.name, r.length_km, rid)))


@app.delete("/rivers/{rid}", status_code=204)
def delete_river(rid: int):
    one(query("DELETE FROM rivers WHERE id = %s RETURNING id", (rid,)))


@app.get("/cities")
def list_cities():
    return query("SELECT * FROM cities ORDER BY id")


@app.post("/cities", status_code=201)
def add_city(c: City):
    return write("INSERT INTO cities (name, country) VALUES (%s, %s) RETURNING *", (c.name, c.country))[0]


@app.delete("/cities/{cid}", status_code=204)
def delete_city(cid: int):
    one(query("DELETE FROM cities WHERE id = %s RETURNING id", (cid,)))


@app.get("/rivers/{rid}/cities")
def river_cities(rid: int):
    get_river(rid)
    return query("SELECT c.* FROM cities c JOIN river_cities rc ON rc.city_id = c.id WHERE rc.river_id = %s ORDER BY c.id", (rid,))


@app.put("/rivers/{rid}/cities/{cid}", status_code=204)
def link(rid: int, cid: int):
    try:
        query("INSERT INTO river_cities VALUES (%s, %s) ON CONFLICT DO NOTHING", (rid, cid))
    except psycopg.errors.ForeignKeyViolation:
        raise HTTPException(404, "Річку або місто не знайдено")


@app.delete("/rivers/{rid}/cities/{cid}", status_code=204)
def unlink(rid: int, cid: int):
    one(query("DELETE FROM river_cities WHERE river_id = %s AND city_id = %s RETURNING river_id", (rid, cid)))
