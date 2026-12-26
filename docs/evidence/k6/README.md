# Continuous k6 traffic during a canary promotion and abort

On December 26, 2026, k6 v2.4.0 sent requests through the local Istio v1.32.2 ingress gateway to the bundled demo on Minikube v1.38.1, Kubernetes v1.35.1 and Argo Rollouts v1.11.0. This experiment used the separate `rollout-load` namespace and a manual pause, promotion and abort. The load continued across every transition.

**Result.** The healthy promotion returned only HTTP 200. Across the entire run, 79 of 751 requests failed (10.51%). Every failure was HTTP 500 from the deliberately faulty `v2-bad` candidate. There were no transport errors or other unsuccessful responses. The aggregate k6 HTTP duration was 8.42 ms on average, with p95 14.88 ms, p99 21.58 ms and maximum 46.61 ms.

The controller reported 100/0 stable/canary weights 2.022 seconds after the abort timestamp. **28 additional requests still reached v2-bad after that observation.** The last HTTP 500 started 11.183 seconds after the abort timestamp and 9.161 seconds after the first observed 100/0 route. The remaining 84 requests all returned HTTP 200 from `v2-good`. The observed controller state preceded recovery at the gateway. This run does not establish a zero-downtime guarantee.

## Observed results

The [load script](load.js) used a constant arrival rate of five requests per second for 150 seconds. k6 recorded 751 completed iterations. The longest interval between recorded request starts was 213 ms. Each row below groups requests by start timestamp between [observed stage boundaries](load-events.ndjson). The per-stage percentiles use nearest rank over individual HTTP durations, including failed responses. The aggregate in the k6 console uses k6's own percentile calculation.

| Stage | Requests | Injected 500s | Other failures | Mean ms | p95 ms | p99 ms |
|---|---:|---:|---:|---:|---:|---:|
| Baseline | 60 | 0 | 0 | 11.54 | 26.71 | 46.61 |
| Deploy healthy candidate | 74 | 0 | 0 | 8.99 | 16.68 | 21.56 |
| Healthy 50/50 | 93 | 0 | 0 | 7.06 | 13.24 | 15.16 |
| Promote | 58 | 0 | 0 | 8.18 | 13.60 | 24.41 |
| After promotion | 78 | 0 | 0 | 7.30 | 10.85 | 13.77 |
| Deploy failing candidate | 155 | 1 | 0 | 7.96 | 12.73 | 20.94 |
| Failing 50/50 | 93 | 46 | 0 | 7.48 | 12.16 | 20.63 |
| Abort and route recovery | 10 | 4 | 0 | 9.18 | 17.07 | 17.07 |
| Stable route after abort | 53 | 28 | 0 | 9.06 | 14.85 | 20.39 |
| Restore desired version | 23 | 0 | 0 | 12.40 | 19.03 | 25.06 |
| After restoration | 54 | 0 | 0 | 8.95 | 13.77 | 38.55 |
| Total | 751 | 79 | 0 | 8.43 | 14.91 | 21.60 |

## Raw measurements

- [Unmodified per-request records](requests.ndjson) include the UTC epoch in milliseconds, HTTP response, reported version, duration and any client error.
- [k6 console output](k6-output.txt) and [native JSON summary](summary.json) contain the aggregate rates and latency values.
- [Controller commands and states](controller.txt) and [stage timestamps](load-events.ndjson) record the observed rollout phases, weights and stable ReplicaSets. The timestamps come from the local observer, so the first observed state is bounded by polling delay.
- Run `python3 docs/evidence/k6/summarize.py` to reproduce the table from the two NDJSON files.

## Reproduce

Use a dedicated local Minikube context with Argo Rollouts, Istio ingress, the bundled images and the kubectl plugin installed. Use an isolated namespace and the same kubeconfig in all terminals. The chart uses the existing basic canary values with routing enabled and a separate host.

```bash
kubectl create namespace rollout-load
kubectl label namespace rollout-load istio-injection=enabled
deploy() {
  helm upgrade --install rollout-app helm/rollout-app -n rollout-load \
    -f helm/rollout-app/values-local-canary.yaml \
    --set istio.enabled=true --set 'istio.hosts[0]=load.local' \
    --set rollout.canary.scaleDownDelaySeconds=10 \
    --set "image.tag=$1" --set "app.version=$1" --set "app.errorRate=$2"
}
deploy v1 0
kubectl argo rollouts status rollout-app -n rollout-load --timeout 180s
kubectl port-forward -n istio-system svc/istio-ingressgateway 18090:80
```

In a second terminal, write new results outside the committed evidence directory.

```bash
output="$(mktemp -d)"
k6 run --quiet --no-color --log-format raw \
  --console-output "$output/requests.ndjson" --summary-export "$output/summary.json" \
  docs/evidence/k6/load.js
```

In the first terminal, run `deploy v2-good 0` after 12 seconds of baseline traffic. Wait for the 50/50 pause, hold for 18 seconds, then run `kubectl argo rollouts promote rollout-app -n rollout-load`. After Healthy and 15 seconds of stable traffic, run `deploy v2-bad 1`. Hold the failing 50/50 pause for 18 seconds, then run `kubectl argo rollouts abort rollout-app -n rollout-load`. Observe the 100/0 route for 10 seconds before restoring the desired version with `deploy v2-good 0`. Record each boundary with the same clock used by k6. The run used separate service hosts for the manual load experiment and the automated analysis experiment.
