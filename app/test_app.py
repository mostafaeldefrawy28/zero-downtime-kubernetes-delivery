import json
import threading
import unittest
from http.server import ThreadingHTTPServer
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import urlopen

import app


class DemoAppTests(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), app.Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def test_health_and_metrics(self):
        with urlopen(self.base + "/actuator/health/readiness") as response:
            self.assertEqual(json.load(response)["status"], "UP")
        with urlopen(self.base + "/actuator/prometheus") as response:
            self.assertIn(b"platform_app_requests_total", response.read())

    def test_bad_release_returns_500_and_keeps_probes_healthy(self):
        with patch.object(app, "ERROR_RATE", 1.0):
            with self.assertRaises(HTTPError) as error:
                urlopen(self.base + "/api/status")
            self.assertEqual(error.exception.code, 500)
            error.exception.close()
            with urlopen(self.base + "/actuator/health/liveness") as response:
                self.assertEqual(response.status, 200)
        with patch.object(app, "FAIL_READY", True):
            with self.assertRaises(HTTPError) as error:
                urlopen(self.base + "/actuator/health/readiness")
            self.assertEqual(error.exception.code, 503)
            error.exception.close()


if __name__ == "__main__":
    unittest.main()
