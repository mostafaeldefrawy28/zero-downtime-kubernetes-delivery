# Check the candidate before allowing ingress traffic

The [manual abort tests](../repeat/README.md) exposed users to the bad candidate before the operator could act. The guarded profile starts one candidate replica at 0% ingress weight. An Argo Rollouts analysis Job checks the canary Service 20 times at half-second intervals. It requires HTTP 200, the expected version and a healthy application status. The rollout then assigns 10% of traffic before returning replica scaling to Argo. A second Job takes ten samples one second apart and checks the application's error counter. Any failed check aborts the rollout. Both Jobs must succeed before the operator review pause.

## Initial ten-probe experiment

On December 29, 2026, the [same Minikube lab](../repeat/README.md#how-to-verify) ran k6 at five requests per second for 150 seconds. The [request trace](requests.ndjson) and [Envoy upstream extract](upstream.ndjson) matched in start order within 14 ms. All 751 requests returned HTTP 200. The gateway served 549 responses from `v2-good` and 202 from `v1`. All 13 requests routed to the canary reached `v1`.

| UTC | Observed result |
|---|---|
| 15:00:33–15:00:39 | The `v2-bad` Job reported `Candidate returned HTTP 500`. AnalysisRun `rollout-app-776b6b575b-9-2` failed and Argo aborted revision 9. The stable ReplicaSet kept two available replicas. |
| After abort | The recovery check verified 100/0 on the VirtualService and Envoy with 20 consecutive HTTP 200s from `v2-good`. The rollback script restored the stable spec as revision 10 with status Healthy. |
| 15:01:35–15:01:41 | AnalysisRun `rollout-app-d87dbb5fd-11-2` succeeded. The Job reported `10/10 checks passed for v1`. |
| 15:01:48 | The first gateway request reached the healthy canary. The recovery check refused to confirm stable-only routing during the 90/10 pause. |
| After promotion | Revision 11 reached Healthy with two stable replicas. The recovery check verified 100/0 and 20 consecutive HTTP 200s from `v1`. |

## Delayed failure follow-up

In an isolated copy of the demo, the first ten application requests succeeded. Starting with request 11, the candidate alternated between HTTP 500 and HTTP 200. Each trial used k6 at five requests per second for 60 seconds with `v1` as the stable version. The two health endpoints remained healthy.

| Trial | Gateway failures | Rollout behavior |
|---|---:|---|
| [Original ten probes](delayed/before.ndjson) | 4/301 | Argo scaled the checked replica from one to zero and back to one before routing 10%. The replacement pod failed under traffic. The operator aborted manually. |
| [Keep the replica and check at 10%](delayed/after.ndjson) | 4/301 | The second Job detected the fault and triggered an automatic abort. The final failing request started about seven seconds after the abort event. |
| [Twenty probes before traffic](delayed/protected.ndjson) | 0/301 | Probe 11 returned HTTP 500. Argo aborted at 0% and every gateway response came from `v1`. |
| Healthy candidate with both checks | 0/301 | `v2-good` passed 20/20 preflight probes and 10/10 live checks. The rollout paused at 10% and reached Healthy after manual promotion. |

For the healthy trial, the request log showed 286 HTTP 200 responses from `v1` and 15 from `v2-good`. Both AnalysisRuns for revision 18 succeeded and the gateway route returned to 100/0 after promotion. Only the counts recorded during the run are available for this trial. The temporary per-request log is unavailable.

The lab fixture replaced only the failure decision in a temporary copy of `app/app.py` with `failed = sum(REQUESTS.values()) >= 10 and sum(REQUESTS.values()) % 2 == 0`. The same change can be tested by building that copy as `zero-downtime-rollout-app:lab-delayed` and using `deploy_guarded lab-delayed 0`. For the 60-second test, use a copy of `load.js` with the duration set to `60s`.

The extended check caught this fault before exposure. Errors that start later or require live traffic can still reach clients. The original 28 failures after a manual abort remain unexplained.

## Repeat in the local lab

Use the [isolated Istio setup](../README.md#measure-the-ingress-pod) with a healthy stable release, the demo images and an ingress pod forward on port 18090. Use the same lab kubeconfig throughout. Start the [k6 load](../README.md#reproduce) in another terminal. The guarded profile uses the bundled Python demo image and a direct Service probe in the permissive local mesh.

```bash
deploy_guarded() {
  helm upgrade --install rollout-app helm/rollout-app --kube-context "$context" -n rollout-load \
    -f helm/rollout-app/values-local-canary.yaml -f helm/rollout-app/values-guarded-canary.yaml \
    --set "image.tag=$1" --set "app.version=$1" --set "app.errorRate=$2"
}

deploy_guarded v2-bad 1
kubectl --context "$context" get analysisruns,jobs -n rollout-load
kubectl argo rollouts get rollout rollout-app --context "$context" -n rollout-load
python3 docs/evidence/k6/verify_recovery.py --context "$context" --pod "$pod" --version v2-good
```

Set `--version` to the actual stable version. The check requires stable-only routing before and after 20 consecutive successful probes. A failed HTTP response resets the count. A timeout or an unavailable route read exits with an error.

Once the abort is confirmed, restore the desired release with `deploy_guarded v2-good 0`. For manual undo, `bash scripts/rollback-rollout.sh rollout-load` uses Argo's previous revision. Verify that revision first and reconcile the Helm values after undo. To exercise the healthy path, deploy a different healthy version, wait for the pause and promote with `kubectl argo rollouts promote rollout-app --context "$context" -n rollout-load`.
