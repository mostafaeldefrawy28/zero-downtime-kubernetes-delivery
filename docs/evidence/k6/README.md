# Continuous k6 traffic during a canary promotion and abort

On December 26, 2026, k6 v2.4.0 sent requests through the local Istio v1.32.2 ingress gateway to the bundled demo on Minikube v1.38.1, Kubernetes v1.35.1 and Argo Rollouts v1.11.0. This experiment used the separate `rollout-load` namespace and a manual pause, promotion and abort. The load continued across every transition.

**Result.** The healthy promotion returned only HTTP 200. Across the entire run, 79 of 751 requests failed (10.51%). Every failure was HTTP 500 from the deliberately faulty `v2-bad` candidate. There were no transport errors or other unsuccessful responses. The aggregate k6 HTTP duration was 8.42 ms on average, with p95 14.88 ms, p99 21.58 ms and maximum 46.61 ms.

## Recovery timeline

The [event log](load-events.ndjson) records the observed route weights. The [request log](requests.ndjson) records each start time and the version that answered. Both use the same local clock.

| Time from abort | Observation |
|---:|---|
| 0 s | The operator requested an abort at 50/50 stable/canary. |
| 2.022 s | The observer first recorded 100/0. |
| 2.584 s | The first subsequent HTTP 500 started, after two successful requests. |
| 11.183 s | The last HTTP 500 started, 9.161 s after the 100/0 observation. |
| 11.383 s | The first of 84 consecutive HTTP 200 responses from `v2-good` started. |
| 12.780 s | The operator began restoring the spec. Seven requests in the successful sequence had already started. |

**28 of 53 requests** started between the 100/0 observation and spec restoration returned HTTP 500 from `v2-bad`. All 28 started after the observation, which rules out requests already in flight. A single successful probe would have suggested recovery too early.

The trace establishes a gap between the observed route and client recovery. It contains no Envoy configuration samples. The [repeat runs](repeat/README.md) measured the ingress proxy during the same manual abort sequence. The 84 successes cover the rest of this run only.

Replay the timeline without a cluster using `python3 docs/evidence/k6/recovery.py`. The script uses request start times and counts any response other than a clean HTTP 200 from `v2-good` as unexpected during recovery.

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

## Measure the ingress pod

For a repeat run, replace the Service port-forward with a forward to one ingress pod. Use the same pod for [Istio route inspection](https://istio.io/latest/docs/reference/commands/istioctl/) and HTTP traffic. Set `context` to the dedicated lab context, `pod` to the ingress pod name and `output` to the new k6 output directory in each terminal.

```bash
kubectl --context "$context" -n istio-system port-forward "pod/$pod" 18090:8080
```

The gateway Service maps port 80 to the pod's HTTP listener on 8080. Check the target port for your installation with `kubectl --context "$context" -n istio-system get svc istio-ingressgateway -o jsonpath='{.spec.ports[?(@.port==80)].targetPort}'`.

Start the read-only observer during the failing pause, before the abort. It records the start and finish of each Envoy route read and the weights for `load.local`.

```bash
python3 docs/evidence/k6/observe_gateway.py --context "$context" --pod "$pod" \
  > "$output/gateway.ndjson"
```

Record three events in `$output/load-events.ndjson` using the [existing format](load-events.ndjson). Use the local epoch in milliseconds immediately before issuing `abort`, when the first `kubectl get virtualservice` read shows 100/0 (`stable-route-restored`), and immediately before restoring the spec (`restore-spec`).

```bash
python3 docs/evidence/k6/recovery.py "$output" --gateway "$output/gateway.ndjson"
```

The last split read's start and first stable-only read's finish bound the observed transition. A split still visible after the VirtualService observation supports delayed propagation. If bad responses continue after the stable-only read, inspect gateway access logs for the selected upstream and match it to the Service endpoints. A missing transition leaves the comparison inconclusive.

To test smaller exposure, repeat the same run with `--set 'rollout.canary.steps[0].setWeight=10'` on each upgrade. Record 90/10 at abort and keep the load and pause duration fixed. Compare failures during the failing pause, after abort and after the first 100/0 read. See the [December 29 comparison](repeat/README.md).

The [guarded canary experiment](guarded/README.md) checks the candidate before exposing it to ingress traffic and verifies stable routing after an abort.
