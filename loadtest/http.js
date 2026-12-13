// HTTP load test for the gateway.
//
//   k6 run -e BASE_URL=http://gateway:9080 -e JWT_ACCESS_MOBILE_SECRET=... loadtest/http.js
//   k6 run -e RATE=2000 -e DURATION=10m -e USERS=5000 ... loadtest/http.js
//
// RATE is the target request rate (req/s) for the whole test, spread over
// USERS synthetic users. Keep RATE / USERS below the per-user route limits
// (see apisix-config/routes) or the test measures the rate limiter, not the
// gateway. 429 responses are counted separately and are not errors.
import http from 'k6/http';
import { check } from 'k6';
import { Counter, Rate } from 'k6/metrics';
import { accessToken, vuUser } from './lib/token.js';

const BASE_URL = __ENV.BASE_URL || 'http://127.0.0.1:9080';
const RATE = Number(__ENV.RATE || 200);
const DURATION = __ENV.DURATION || '2m';
const USERS = Number(__ENV.USERS || 500);

const rateLimited = new Counter('rate_limited');
const gatewayErrors = new Rate('gateway_errors');

export const options = {
  scenarios: {
    api: {
      executor: 'ramping-arrival-rate',
      startRate: Math.max(1, Math.floor(RATE / 10)),
      timeUnit: '1s',
      preAllocatedVUs: Math.min(USERS, 200),
      maxVUs: USERS,
      stages: [
        { target: RATE, duration: '30s' },
        { target: RATE, duration: DURATION },
        { target: 0, duration: '10s' },
      ],
    },
  },
  thresholds: {
    gateway_errors: ['rate<0.001'],
    http_req_duration: ['p(95)<300', 'p(99)<800'],
  },
};

// Read-only, idempotent endpoints. Weights approximate a client session.
const ENDPOINTS = [
  { weight: 5, name: 'contacts-list', path: '/api/contacts/v1/list' },
  { weight: 5, name: 'story-list', path: '/api/stories/v1/list' },
  { weight: 2, name: 'signal-keys-count', path: '/api/signal/v1/keys/count' },
  { weight: 1, name: 'app-version-check', path: '/api/app-version/v1/client/check-update' },
];
const TOTAL_WEIGHT = ENDPOINTS.reduce((sum, e) => sum + e.weight, 0);

function pick() {
  let roll = Math.random() * TOTAL_WEIGHT;
  for (const endpoint of ENDPOINTS) {
    roll -= endpoint.weight;
    if (roll <= 0) return endpoint;
  }
  return ENDPOINTS[0];
}

let token; // per-VU, minted once

export default function () {
  token = token || accessToken(vuUser(__VU));
  const endpoint = pick();
  const res = http.get(`${BASE_URL}${endpoint.path}`, {
    headers: { Authorization: `Bearer ${token}` },
    tags: { name: endpoint.name },
  });

  if (res.status === 429) {
    rateLimited.add(1, { name: endpoint.name });
  }
  // 5xx (and network failures, status 0) are what the gateway is judged on.
  gatewayErrors.add(res.status === 0 || res.status >= 500, { name: endpoint.name });
  check(res, { 'not 5xx': (r) => r.status > 0 && r.status < 500 });
}
