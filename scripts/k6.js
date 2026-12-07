import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.BASE_URL || 'http://127.0.0.1:8080';
const RATE = parseInt(__ENV.RATE || '50', 10);
const DURATION = __ENV.DURATION || '90s';

export const options = {
  scenarios: {
    steady: {
      executor: 'constant-arrival-rate',
      rate: RATE,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: Math.max(20, Math.ceil(RATE / 2)),
      maxVUs: Math.max(100, RATE * 3),
    },
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max', 'count'],
};

const PAYLOAD = JSON.stringify({
  answer:
    'Under section 124 of the Employment Rights Act 1996, the compensatory award limit is 52 weeks.',
  sources: [
    {
      title: 'Employment Rights Act 1996',
      citation: 's124',
      text: 'Under section 124 of the Employment Rights Act 1996, the compensatory award shall not exceed 52 weeks.',
    },
  ],
});

const PARAMS = {
  headers: { 'content-type': 'application/json' },
  timeout: '5s',
};

export default function () {
  const res = http.post(`${BASE}/check`, PAYLOAD, PARAMS);
  check(res, { 'status 200': (r) => r.status === 200 });
}

export function handleSummary(data) {
  const out = __ENV.SUMMARY_OUT || 'results/summary.json';
  const reqs = data.metrics.http_reqs ? data.metrics.http_reqs.values.count : 0;
  const failedRate = data.metrics.http_req_failed ? data.metrics.http_req_failed.values.rate : 0;
  const failedCount = Math.round(reqs * failedRate);
  const p95 = data.metrics.http_req_duration ? data.metrics.http_req_duration.values['p(95)'] : 0;
  const p99 = data.metrics.http_req_duration ? data.metrics.http_req_duration.values['p(99)'] : 0;
  const line =
    `\nk6 summary: requests=${reqs}  failed=${failedCount} (${(failedRate * 100).toFixed(2)}%)` +
    `  p95=${p95.toFixed(1)}ms  p99=${p99.toFixed(1)}ms  saved=${out}\n`;
  return {
    [out]: JSON.stringify(data, null, 2),
    stdout: line,
  };
}
