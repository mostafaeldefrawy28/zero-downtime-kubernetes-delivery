import http from 'k6/http';

export const options = {
  scenarios: {
    canary: {
      executor: 'constant-arrival-rate',
      rate: 5,
      timeUnit: '1s',
      duration: '150s',
      preAllocatedVUs: 6,
      maxVUs: 15,
    },
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const started = Date.now();
  const response = http.get('http://127.0.0.1:18090/api/status', {
    headers: { Host: 'load.local' },
    timeout: '5s',
    redirects: 0,
  });
  let version = null;
  try {
    version = response.json('version');
  } catch (_) {
    // Connection and proxy errors can have no JSON body.
  }
  console.log(JSON.stringify({
    started_ms: started,
    status: response.status,
    version,
    duration_ms: response.timings.duration,
    error: response.error || null,
  }));
}
