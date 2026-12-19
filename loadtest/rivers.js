// k6 run -e BASE_URL=http://<alb> [-e VUS=50] [-e CACHE=off] loadtest/rivers.js
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE = __ENV.BASE_URL;
const N = Number(__ENV.VUS || 50);
const headers = { 'Content-Type': 'application/json' };
if (__ENV.CACHE === 'off') headers['Cache-Control'] = 'no-cache'; // обхід кешу

export const options = {
  stages: [
    { duration: '3m', target: N }, // наростання
    { duration: '5m', target: N }, // стале навантаження
    { duration: '2m', target: 0 }, // спад
  ],
  thresholds: { http_req_failed: ['rate<0.01'] },
  summaryTrendStats: ['avg', 'med', 'p(90)', 'p(95)', 'p(99)'], // med = p50
};

export default function () {
  // 1 запис
  const w = http.post(`${BASE}/rivers`, JSON.stringify({
    name: `Річка-${__VU}-${__ITER}-${Date.now()}`,
    length_km: 1 + Math.floor(Math.random() * 3000),
  }), { headers });
  check(w, { 'створено (201)': (r) => r.status === 201 });
  const id = w.status === 201 ? w.json('id') : 1;

  // 10 читань: список ×4, щойно створена річка ×3, міста річки ×2, усі міста ×1
  const reads = [
    '/rivers', '/rivers', '/rivers', '/rivers',
    `/rivers/${id}`, `/rivers/${id}`, `/rivers/${id}`,
    `/rivers/${id}/cities`, '/rivers/1/cities', '/cities',
  ];
  for (const path of reads) {
    check(http.get(`${BASE}${path}`, { headers }), { 'OK (200)': (r) => r.status === 200 });
    sleep(0.2);
  }
}
