"""Measure recovery by request start time in the manual canary experiment."""

import argparse
import json
from pathlib import Path


def read_rows(path):
    with path.open() as source:
        return [json.loads(line) for line in source]


def find_event(events, stage, *allowed_weights):
    matches = [event for event in events if event["stage"] == stage]
    if len(matches) != 1 or matches[0]["weights"] not in allowed_weights:
        raise ValueError(f"Expected one {stage} event with weights in {allowed_weights}")
    return matches[0]


def stable_response(row):
    return row["status"] == 200 and row["version"] == "v2-good" and not row["error"]


def analyze(requests, events):
    abort_event = find_event(events, "abort", [50, 50], [90, 10])
    abort = abort_event["started_ms"]
    restored = find_event(events, "stable-route-restored", [100, 0])["started_ms"]
    restore_spec = find_event(events, "restore-spec", [100, 0])["started_ms"]
    requests = sorted(requests, key=lambda row: row["started_ms"])
    if not requests or not (
        requests[0]["started_ms"] < abort < restored < restore_spec <= requests[-1]["started_ms"]
    ):
        raise ValueError("Expected traffic spanning abort, route observation and spec restoration")

    after_abort = [row for row in requests if row["started_ms"] >= abort]
    abort_failures = [row for row in after_abort if not stable_response(row)]
    after = [row for row in after_abort if row["started_ms"] >= restored]
    before_restore = [row for row in after if row["started_ms"] < restore_spec]
    if not before_restore:
        raise ValueError("No traffic between the route observation and spec restoration")
    failures = [row for row in after if not stable_response(row)]
    injected = [row for row in failures if row["status"] == 500 and row["version"] == "v2-bad"]
    last_failure = failures[-1]["started_ms"] if failures else None
    tail = [row for row in after if last_failure is None or row["started_ms"] > last_failure]
    return {
        "abort_weights": abort_event["weights"],
        "total_requests": len(requests),
        "total_non_200": sum(row["status"] != 200 for row in requests),
        "abort_to_route_observation_ms": restored - abort,
        "requests_after_route_observation": len(after),
        "requests_before_spec_restore": len(before_restore),
        "injected_500_before_spec_restore": sum(row["started_ms"] < restore_spec for row in injected),
        "injected_500_after_route_observation": len(injected),
        "other_unexpected_responses": len(failures) - len(injected),
        "unexpected_after_abort": len(abort_failures),
        "last_failure_after_abort_ms": abort_failures[-1]["started_ms"] - abort if abort_failures else None,
        "last_failure_after_route_ms": last_failure - restored if failures else None,
        "first_clean_tail_start_after_route_ms": tail[0]["started_ms"] - restored if tail else None,
        "clean_tail_requests": len(tail),
        "clean_tail_before_spec_restore": sum(row["started_ms"] < restore_spec for row in tail),
        "max_request_start_gap_ms": max(
            right["started_ms"] - left["started_ms"] for left, right in zip(requests, requests[1:])
        ),
    }


def compare_gateway(requests, events, samples):
    """Bound the transition by the last split read and the first stable-only read."""
    abort_event = find_event(events, "abort", [50, 50], [90, 10])
    abort = abort_event["started_ms"]
    restored = find_event(events, "stable-route-restored", [100, 0])["started_ms"]
    restore_spec = find_event(events, "restore-spec", [100, 0])["started_ms"]
    if len({sample["pod"] for sample in samples}) != 1:
        raise ValueError("Expected samples from one gateway pod")
    last_split = None
    first_stable = None
    previous_end = 0
    for sample in samples:
        if not previous_end <= sample["started_ms"] <= sample["finished_ms"]:
            raise ValueError("Gateway reads must be ordered and non-overlapping")
        previous_end = sample["finished_ms"]
        if sample["finished_ms"] >= restore_spec:
            continue
        if sample["weights"] == abort_event["weights"]:
            if first_stable:
                raise ValueError("Gateway returned to the canary split after stable-only routing")
            last_split = sample
        elif sample["weights"] == [100, 0] and last_split and not first_stable:
            first_stable = sample
        elif sample["weights"] != [100, 0]:
            raise ValueError(f"Unexpected gateway weights {sample['weights']}")
    if not first_stable or first_stable["finished_ms"] < abort:
        raise ValueError("No split to 100/0 gateway transition observed around abort")
    observed = first_stable["finished_ms"]
    following = [row for row in requests if row["started_ms"] >= observed]
    if not following:
        raise ValueError("No traffic after the gateway observation")
    return {
        "pod": first_stable["pod"],
        "last_split_read_started_after_abort_ms": last_split["started_ms"] - abort,
        "first_stable_read_finished_after_abort_ms": observed - abort,
        "gateway_read_finished_after_route_ms": observed - restored,
        "requests_after_gateway_read": len(following),
        "unexpected_after_gateway_read": sum(not stable_response(row) for row in following),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, nargs="?", default=Path(__file__).resolve().parent)
    parser.add_argument("--gateway", type=Path, help="Optional samples from observe_gateway.py")
    args = parser.parse_args()
    try:
        requests = read_rows(args.directory / "requests.ndjson")
        events = read_rows(args.directory / "load-events.ndjson")
        report = analyze(requests, events)
        if args.gateway:
            report["gateway"] = compare_gateway(requests, events, read_rows(args.gateway))
    except (OSError, ValueError, KeyError) as error:
        parser.error(str(error))
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
