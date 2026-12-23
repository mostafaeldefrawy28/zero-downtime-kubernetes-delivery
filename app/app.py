"""Small self-contained HTTP service for rollout and failure-injection exercises."""

import json
import os
import random
import threading
import time
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VERSION = os.getenv("APP_VERSION", "v1")
ENVIRONMENT = os.getenv("APP_ENVIRONMENT", "local")
GREETING = os.getenv("APP_GREETING", "Zero-Downtime Kubernetes Delivery Demo")
ERROR_RATE = min(1.0, max(0.0, float(os.getenv("ERROR_RATE", "0"))))
LATENCY_MS = max(0, int(os.getenv("LATENCY_MS", "0")))
FAIL_HEALTHCHECK = os.getenv("FAIL_HEALTHCHECK", "false").lower() == "true"
FAIL_READY = os.getenv("FAIL_READY", "false").lower() == "true"
REQUESTS = Counter()
LOCK = threading.Lock()


class Handler(BaseHTTPRequestHandler):
    def send_body(self, status, data, content_type="application/json"):
        body = json.dumps(data).encode() if content_type == "application/json" else data.encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in ("/actuator/health", "/actuator/health/liveness", "/actuator/health/readiness"):
            failed = (FAIL_HEALTHCHECK if path.endswith("liveness") else FAIL_READY
                      if path.endswith("readiness") else FAIL_HEALTHCHECK or FAIL_READY)
            self.send_body(503 if failed else 200, {"status": "DOWN" if failed else "UP"})
            return
        if path == "/actuator/prometheus":
            with LOCK:
                counter = sum(REQUESTS.values())
                errors = REQUESTS[500]
            # Expose a counter even before the first application request.
            metrics = ("# TYPE platform_app_requests_total counter\n"
                       f"platform_app_requests_total {counter}\n"
                       "# TYPE platform_app_errors_total counter\n"
                       f"platform_app_errors_total {errors}\n")
            self.send_body(200, metrics, "text/plain; version=0.0.4; charset=utf-8")
            return
        if path not in ("/", "/api/status"):
            self.send_body(404, {"status": "not found"})
            return
        time.sleep(LATENCY_MS / 1000)
        failed = random.random() < ERROR_RATE
        status = 500 if failed else 200
        with LOCK:
            REQUESTS[status] += 1
        self.send_body(status, {"service": "platform-app", "message": GREETING,
                                "environment": ENVIRONMENT, "version": VERSION,
                                "status": "error" if failed else "ok"})


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", int(os.getenv("PORT", "8080"))), Handler).serve_forever()
