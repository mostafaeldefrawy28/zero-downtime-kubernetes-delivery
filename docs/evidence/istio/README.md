# Local Istio canary and automatic traffic rollback

On December 26, 2026, the bundled demo ran in the isolated `rollout-mesh` namespace on Minikube v1.38.1, Kubernetes v1.35.1, Argo Rollouts v1.11.0 and Istio v1.32.2. Prometheus v2.54.1 used annotation-based service and pod discovery. The experiment used the [local values](../../../helm/rollout-app/values-istio-lab.yaml) with a 50% weight, 30-second pause, and inline analysis.

| Observation | Result |
|---|---|
| Initial route | Stable v1, 100/0, ReplicaSet `d87dbb5fd` |
| Candidate | v2-bad with `app.errorRate=1`, route 50/50, HTTP 500 observed through the gateway |
| Analysis | Three failed error-rate samples of 97.65%, 97.44% and 97.32% against a 0.5% limit |
| Controller action | `AnalysisRunFailed`, `RolloutAborted` and canary weight 50 → 0 |
| Restored traffic | Stable v1, 100/0, same ReplicaSet with two available pods. All 20 separate follow-up requests returned HTTP 200. |

The controller triggered the abort. The failed desired revision remained Degraded and the stable ReplicaSet served requests. The sampled gateway trace includes 420 successful v1 responses and 281 deliberate v2-bad failures across the entire run. These are observed responses, including warm-up and recovery, rather than a measurement of the configured split. The Prometheus ratio uses mesh request metrics and also sees service scrapes. Successful scrapes explain why the measured rate was below 100%.

The [controller transcript](controller.txt) contains actual rollout snapshots and events with trailing alignment whitespace removed. The [AnalysisRun](analysis-run.json) contains the observed spec and status. The [gateway trace](gateway.ndjson) records individual requests. These results cover the local experiment only.

## Reproduce

Use a dedicated local context with the Argo Rollouts controller and matching kubectl plugin installed, the demo images loaded, and the monitoring stack's Prometheus accessible at the address in the values file. See the [image build steps](../README.md#reproduce). Use a fresh namespace and keep the same kubeconfig across terminals.

```bash
istioctl install --set profile=default \
  --set 'components.ingressGateways[0].name=istio-ingressgateway' \
  --set 'components.ingressGateways[0].enabled=true' \
  --set 'components.ingressGateways[0].k8s.service.type=ClusterIP' \
  --set meshConfig.enablePrometheusMerge=true --skip-confirmation
kubectl create namespace rollout-mesh
kubectl label namespace rollout-mesh istio-injection=enabled
deploy() {
  helm upgrade --install rollout-app helm/rollout-app -n rollout-mesh \
    -f helm/rollout-app/values-istio-lab.yaml \
    --set "image.tag=$1" --set "app.version=$1" --set "app.errorRate=$2"
}
deploy v1 0
kubectl argo rollouts status rollout-app -n rollout-mesh --timeout 240s
kubectl port-forward -n istio-system svc/istio-ingressgateway 18090:80
```

In a second terminal, keep traffic flowing through the gateway during analysis.

```bash
while true; do
  curl -sS -w '\nHTTP %{http_code}\n' -H 'Host: rollout.local' http://127.0.0.1:18090/api/status
  sleep 0.22
done
```

In the first terminal, run the candidate deployment and observe the controller without manually aborting it.

```bash
deploy v2-bad 1
kubectl argo rollouts get rollout rollout-app -n rollout-mesh --watch
kubectl get analysisruns -n rollout-mesh
kubectl get virtualservice rollout-app -n rollout-mesh -o jsonpath='{.spec.http[0].route[*].weight}'
kubectl get events -n rollout-mesh --sort-by=.lastTimestamp
```

The analysis queries select the candidate's canonical revision. Set `app.version` alongside `image.tag` on each upgrade. The initial stable revision was visible under the canary Service name before the split, so filtering by Service name alone could mix revisions. The error-rate query treats a missing 5xx series as zero only when a request denominator exists.
