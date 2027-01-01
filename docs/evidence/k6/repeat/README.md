# Canary exposure and recovery under continuous load

On December 29, 2026, two local runs measured how many clients reached a deliberately failing release and when they stopped seeing errors. Reducing the canary weight from 50% to 10% coincided with **46 versus 15 HTTP 500 responses** across 751 requests per run. Both runs returned only HTTP 200 from the stable revision after the first observed 100/0 VirtualService route.

| Measurement | [50% canary](canary50/) | [10% canary](canary10/) |
|---|---:|---:|
| HTTP 500 during the 18-second failing pause | 43/90 | 14/90 |
| HTTP 500 during the entire run | 46/751 | 15/751 |
| HTTP 500 after the abort command began | 2 | 1 |
| Last failing request started after abort | 829 ms | 477 ms |
| First 100/0 VirtualService read completed after abort | 1,175 ms | 1,583 ms |
| First 100/0 Envoy read completed after abort | 1,224 ms | 1,280 ms |
| HTTP 500 after the VirtualService observation | 0/208 | 0/228 |
| HTTP 500 after the Envoy observation | 0/208 | 0/229 |

## What the measurements establish

The [December 26 run](../README.md#recovery-timeline) had 28 failures after the 100/0 observation. Neither repeat reproduced that tail. The original trace lacks Envoy samples, so the cause of the earlier gap remains unresolved. A smaller canary limited exposure in this comparison. One run per weight cannot establish a reliable improvement in recovery time.

The 50% run's last split read began 534 ms after abort and the first stable-only read ended at 1,224 ms. The corresponding bounds in the 10% run were 428 and 1,280 ms. The VirtualService and Envoy reads overlapped in both runs. Their completion times reflect polling and command latency, so the difference between them cannot establish propagation delay.

## How to verify

The [manual load procedure](../README.md#reproduce) ran on a dedicated Minikube v1.38.1 profile with Kubernetes v1.35.1, Argo Rollouts v1.11.0 and Istio v1.32.2. k6 v2.4.0 sent five requests per second for 150 seconds through a port-forward to one ingress pod. Both runs started on `v1`, promoted `v2-good`, held `v2-bad` at the configured weight for 18 seconds, then aborted manually. The operator restored the desired spec ten seconds after observing 100/0. The second run reset the baseline to `v1` before starting k6.

Each directory contains the k6 request log and console output, stage timestamps, VirtualService reads and Envoy samples. The ingress access log used `meshConfig.accessLogFile=/dev/stdout`. The `upstream.ndjson` extracts retain only request time, status and selected upstream. Matching the k6 and Envoy logs in start-time order gave 751 matching status codes per run. During the failing pause through spec restoration, paired start times differed by at most 17 ms. All 61 errors went to the canary upstream.

Run from the repository root to replay both traces.

```bash
for run in docs/evidence/k6/repeat/canary{50,10}; do
  python3 docs/evidence/k6/recovery.py "$run" --gateway "$run/gateway.ndjson"
done
```
