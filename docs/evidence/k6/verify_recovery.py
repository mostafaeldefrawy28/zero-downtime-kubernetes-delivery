"""Verify stable routing and consecutive healthy responses in the local Istio lab."""

import argparse
import http.client
import json
import subprocess
import time

from observe_gateway import gateway_weights


def stable_route(context, pod):
    command = [
        "kubectl", "--context", context, "-n", "rollout-load", "get",
        "virtualservice", "rollout-app", "-o", "json",
    ]
    spec = json.loads(subprocess.check_output(command, timeout=5))["spec"]
    routes = [item for item in spec["http"] if item["name"] == "canary-route"]
    if len(routes) != 1 or "load.local" not in spec["hosts"]:
        raise ValueError("Expected one canary-route for load.local")
    weights = {item["destination"]["host"]: item["weight"] for item in routes[0]["route"]}
    return (
        weights == {"rollout-app-stable": 100, "rollout-app-canary": 0}
        and gateway_weights(context, pod) == [100, 0]
    )


def healthy_response(expected):
    connection = http.client.HTTPConnection("127.0.0.1", 18090, timeout=2)
    try:
        connection.request("GET", "/api/status", headers={"Host": "load.local"})
        response = connection.getresponse()
        if response.status != 200:
            return False
        body = json.load(response)
        return body.get("version") == expected and body.get("status") == "ok"
    finally:
        connection.close()


def verify(context, pod, expected, timeout):
    deadline = time.monotonic() + timeout
    consecutive = 0
    while time.monotonic() < deadline:
        if consecutive == 0 and not stable_route(context, pod):
            time.sleep(0.5)
            continue
        consecutive = consecutive + 1 if healthy_response(expected) else 0
        if consecutive == 20:
            if stable_route(context, pod) and time.monotonic() <= deadline:
                return True
            consecutive = 0
        time.sleep(0.2)
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--context", required=True)
    parser.add_argument("--pod", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--timeout", type=int, default=60)
    args = parser.parse_args()
    try:
        if not verify(args.context, args.pod, args.version, args.timeout):
            parser.error("Stable routing and 20 consecutive healthy responses were not confirmed")
    except (OSError, subprocess.SubprocessError, http.client.HTTPException, KeyError, ValueError) as error:
        parser.error(str(error))
    print(f"Verified 100/0 on VirtualService and Envoy, with 20 consecutive HTTP 200s from {args.version}")


if __name__ == "__main__":
    main()
