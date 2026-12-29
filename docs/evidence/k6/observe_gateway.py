"""Sample the ingress pod used by the manual load test without changing the cluster."""

import argparse
import json
import subprocess
import time


def route_weights(configs):
    routes = [
        route["route"]
        for config in configs
        for host in config.get("virtualHosts", [])
        if "load.local" in host["domains"]
        for route in host["routes"]
        if route.get("name") == "canary-route"
    ]
    if len(routes) != 1:
        raise ValueError("Expected one load.local canary-route")
    action = routes[0]
    if "cluster" in action:
        clusters = [{"name": action["cluster"], "weight": 100}]
    else:
        clusters = action["weightedClusters"]["clusters"]
    weights = {"stable": 0, "canary": 0}
    for cluster in clusters:
        for target in weights:
            name = f"outbound|8080||rollout-app-{target}.rollout-load.svc.cluster.local"
            if cluster["name"] == name:
                weights[target] += cluster.get("weight", 0)
                break
        else:
            raise ValueError(f"Unexpected destination {cluster['name']}")
    if min(weights.values()) < 0 or sum(weights.values()) != 100:
        raise ValueError(f"Unexpected route weights {weights}")
    return [weights["stable"], weights["canary"]]


def gateway_weights(context, pod):
    command = [
        "istioctl", "proxy-config", "routes", f"{pod}.istio-system",
        "--context", context, "-o", "json",
    ]
    return route_weights(json.loads(subprocess.check_output(command, timeout=5)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--context", required=True)
    parser.add_argument("--pod", required=True, help="Ingress pod name in istio-system")
    parser.add_argument("--seconds", type=int, default=40)
    args = parser.parse_args()
    if args.seconds <= 0 or not args.context.strip() or not args.pod.strip():
        parser.error("Provide a context, ingress pod and positive observation duration")
    deadline = time.monotonic() + args.seconds
    while time.monotonic() < deadline:
        started = time.time_ns() // 1_000_000
        try:
            weights = gateway_weights(args.context, args.pod)
            finished = time.time_ns() // 1_000_000
        except (OSError, subprocess.SubprocessError, KeyError, ValueError) as error:
            parser.error(str(error))
        print(json.dumps({
            "pod": args.pod, "started_ms": started, "finished_ms": finished, "weights": weights,
        }), flush=True)
        time.sleep(0.25)


if __name__ == "__main__":
    main()
