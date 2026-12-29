import unittest
from pathlib import Path
from unittest.mock import patch

from observe_gateway import route_weights
from recovery import analyze, compare_gateway, read_rows
from verify_recovery import verify


class LiveRecoveryTests(unittest.TestCase):
    @patch("verify_recovery.time.sleep")
    @patch("verify_recovery.healthy_response")
    @patch("verify_recovery.stable_route")
    def test_a_failure_resets_the_success_sequence(self, route, response, sleep):
        route.return_value = True
        response.side_effect = [True] * 19 + [False] + [True] * 20
        self.assertTrue(verify("lab", "gateway", "v2-good", 60))
        self.assertEqual(response.call_count, 40)
        self.assertEqual(route.call_count, 3)

    @patch("verify_recovery.time.sleep")
    @patch("verify_recovery.time.monotonic", side_effect=[0, 1, 2])
    @patch("verify_recovery.stable_route", return_value=False)
    def test_split_route_cannot_pass(self, route, clock, sleep):
        self.assertFalse(verify("lab", "gateway", "v2-good", 2))


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        root = Path(__file__).resolve().parent
        self.requests = read_rows(root / "requests.ndjson")
        self.events = read_rows(root / "load-events.ndjson")

    def test_recorded_run(self):
        report = analyze(self.requests[::-1], self.events)
        self.assertEqual(report["total_requests"], 751)
        self.assertEqual(report["total_non_200"], 79)
        self.assertEqual(report["requests_before_spec_restore"], 53)
        self.assertEqual(report["injected_500_after_route_observation"], 28)
        self.assertEqual(report["last_failure_after_abort_ms"], 11183)
        self.assertEqual(report["last_failure_after_route_ms"], 9161)
        self.assertEqual(report["first_clean_tail_start_after_route_ms"], 9361)
        self.assertEqual(report["clean_tail_requests"], 84)
        self.assertEqual(report["clean_tail_before_spec_restore"], 7)

    def test_failures_between_abort_and_first_route_read(self):
        for weight, failures, last_ms, clean, read_delta in [(50, 2, 829, 208, 49), (10, 1, 477, 228, -303)]:
            with self.subTest(weight=weight):
                root = Path(__file__).resolve().parent / "repeat" / f"canary{weight}"
                requests = read_rows(root / "requests.ndjson")
                events = read_rows(root / "load-events.ndjson")
                report = analyze(requests, events)
                self.assertEqual(report["unexpected_after_abort"], failures)
                self.assertEqual(report["last_failure_after_abort_ms"], last_ms)
                self.assertIsNone(report["last_failure_after_route_ms"])
                self.assertEqual(report["clean_tail_requests"], clean)
                gateway = compare_gateway(requests, events, read_rows(root / "gateway.ndjson"))
                self.assertEqual(gateway["gateway_read_finished_after_route_ms"], read_delta)
                self.assertEqual(gateway["unexpected_after_gateway_read"], 0)

    def test_no_failures_and_missing_final_recovery(self):
        for row in self.requests:
            row.update(status=200, version="v2-good")
        report = analyze(self.requests, self.events)
        self.assertIsNone(report["last_failure_after_route_ms"])
        self.assertEqual(report["clean_tail_requests"], 130)
        self.requests[-1].update(status=0, error="timeout", version=None)
        report = analyze(self.requests, self.events)
        self.assertEqual(report["other_unexpected_responses"], 1)
        self.assertEqual(report["clean_tail_requests"], 0)
        self.assertIsNone(report["first_clean_tail_start_after_route_ms"])

    def test_gateway_observation_is_separate_from_controller(self):
        restored = next(event for event in self.events if event["stage"] == "stable-route-restored")
        start = restored["started_ms"]
        samples = [
            dict(pod="test", started_ms=start, finished_ms=start + 50, weights=[50, 50]),
            dict(pod="test", started_ms=start + 9200, finished_ms=start + 9300, weights=[100, 0]),
        ]
        gateway = compare_gateway(self.requests, self.events, samples)
        self.assertEqual(gateway["gateway_read_finished_after_route_ms"], 9300)
        self.assertEqual(gateway["requests_after_gateway_read"], 84)
        self.assertEqual(gateway["unexpected_after_gateway_read"], 0)
        with self.assertRaises(ValueError):
            compare_gateway(self.requests, self.events, samples[:1])
        samples[-1]["pod"] = "another-pod"
        with self.assertRaises(ValueError):
            compare_gateway(self.requests, self.events, samples)

    def test_gateway_routes(self):
        cluster = "outbound|8080||rollout-app-{}.rollout-load.svc.cluster.local"
        route = {"name": "canary-route", "route": {"cluster": cluster.format("stable")}}
        host = {"domains": ["load.local"], "routes": [route]}
        configs = [{"virtualHosts": [host]}]
        self.assertEqual(route_weights(configs), [100, 0])
        weighted = [
            {"name": cluster.format("canary"), "weight": 10},
            {"name": cluster.format("stable"), "weight": 90},
        ]
        route["route"] = {"weightedClusters": {"clusters": weighted}}
        self.assertEqual(route_weights(configs), [90, 10])
        weighted[0]["name"] = cluster.format("unknown")
        with self.assertRaises(ValueError):
            route_weights(configs)
