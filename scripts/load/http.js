import http from 'k6/http';
import { check } from 'k6';

const rate = Number(__ENV.RATE || 10);
export const options = {
  scenarios: {
    discovery: {
      executor: 'constant-arrival-rate', rate, timeUnit: '1s', duration: __ENV.DURATION || '30s',
      preAllocatedVUs: Number(__ENV.VUS || 10), maxVUs: Number(__ENV.MAX_VUS || 100),
    },
  },
  thresholds: { checks: ['rate==1'], dropped_iterations: ['count==0'] },
};
const base = __ENV.APP_URL || 'http://127.0.0.1:18080';
if (!__ENV.ACCESS_TOKEN) throw new Error('Set ACCESS_TOKEN for this test environment');
http.setResponseCallback(http.expectedStatuses(501));

export default function () {
  const r = http.post(base + '/v1/discovery/candidates', '{}', {
    headers: { Authorization: 'Bearer ' + __ENV.ACCESS_TOKEN, 'Content-Type': 'application/json' },
    timeout: '4s',
  });
  check(r, { 'stub reached discovery RPC': (res) => res.status === 501 && res.json('error.code') === 'NOT_IMPLEMENTED' });
}
