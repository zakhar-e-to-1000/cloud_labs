# Річки й міста, через які вони протікають

REST API (Python, FastAPI, PostgreSQL) на AWS: ALB → ECS Fargate → RDS.

**Публічна адреса:** `http://rivers-1043710777.eu-north-1.elb.amazonaws.com/` (Swagger UI: `/docs`)

## Ендпоінти
- `GET /health`
- `GET, POST /rivers`; `GET, PUT, DELETE /rivers/{id}`
- `GET, POST /cities`; `DELETE /cities/{id}`
- `GET /rivers/{id}/cities`; `PUT, DELETE /rivers/{id}/cities/{city_id}`

## Структура
- `app/`: код, Dockerfile, залежності
- `compose.yaml`: локальний запуск
- `infra/`: Terraform (`network`, `data`, `app`, `cicd`)
- `.github/workflows/deploy.yml`: CI/CD
- `scripts/db-query.sh`: показ даних із приватної БД
- `INSTRUCTIONS.md`: розгортання та докази виконання

## Локально
    cp .env.example .env
    docker compose up --build     # http://localhost:8000/docs

