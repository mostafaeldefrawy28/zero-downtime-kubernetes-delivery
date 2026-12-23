# Local manual canary promotion and rollback evidence

Run on December 23, 2026 in the dedicated `codex-round6-evidence` Minikube v1.38.1 profile (Docker driver, four CPUs, 4096 MiB, Kubernetes v1.35.1). The Argo Rollouts controller and CLI were v1.11.0, and the images were built from this repository's `app/` context and loaded locally.

The [CLI transcript](manual-canary-rollout.txt) contains the actual Helm and kubectl output, including each `kubectl argo rollouts get rollout` snapshot and HTTP status/version response. Terminal alignment whitespace was trimmed. The [Argo dashboard screenshot](argo-rollout-restored.png) was captured from the local UI after restoration, showing the healthy stable revision and failed revision scaled down.

| Stage | Observed state |
|---|---|
| Initial v1 | Healthy, stable endpoint HTTP 200 and version v1 |
| v2-good canary | Paused at 50% replica weight, canary v2-good HTTP 200, stable v1 HTTP 200 |
| Manual promotion | Healthy at 100%, stable v2-good HTTP 200 |
| v2-bad canary | Paused at 50%, canary v2-bad HTTP 500, stable v2-good HTTP 200 |
| Manual abort | Degraded with RolloutAborted, desired canary weight 0 while scaling converged, stable v2-good HTTP 200 |
| Restore the healthy Helm values | Healthy, two available stable replicas, stable v2-good HTTP 200, bad revision subsequently scaled down |

The experiment used basic canary replica weighting and separate stable/canary Service probes. Istio routing, Prometheus analysis, auto-scaling and automated rollback were disabled in the local values. It did not measure continuous traffic, latency, actual weighted request distribution or a zero-downtime SLO. The existing mesh-backed configuration and production runtime remain separate tests.

## Reproduce

Use a newly isolated kubeconfig and Minikube profile. The run reused the dedicated profile initialized during the monitoring experiment.

```bash
export KUBECONFIG="$(mktemp -d)/kubeconfig"
minikube start -p codex-round6-evidence --driver=docker --cpus=4 --memory=4096 --kubernetes-version=v1.35.1

for version in v1 v2-good v2-bad; do
  IMAGE_REGISTRY= bash scripts/build-image.sh "$version"
  minikube -p codex-round6-evidence image load "zero-downtime-rollout-app:$version"
done

kubectl create namespace argo-rollouts --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --server-side -n argo-rollouts \
  -f https://github.com/argoproj/argo-rollouts/releases/download/v1.11.0/install.yaml
kubectl rollout status deployment/argo-rollouts -n argo-rollouts --timeout=300s
```

Install the matching v1.11.0 [kubectl Argo Rollouts plugin](https://argoproj.github.io/argo-rollouts/installation/) from the controller release. The initial client-side installation exceeded Kubernetes' CRD annotation size limit, so the successful installation used server-side apply. The initial basic-canary render also exposed a controller validation error because the chart emitted `scaleDownDelaySeconds` without traffic routing. The chart now emits that parameter only with Istio routing enabled.

Deploy the repository chart in basic canary mode. Keep the same isolated kubeconfig in every shell.

```bash
deploy() {
  helm upgrade --install rollout-app helm/rollout-app -n rollout-demo --create-namespace \
    -f helm/rollout-app/values-local-canary.yaml \
    --set "image.tag=$1" --set "app.version=$1" --set "app.errorRate=$2"
}

deploy v1 0
kubectl argo rollouts status rollout-app -n rollout-demo --timeout 180s
kubectl argo rollouts get rollout rollout-app -n rollout-demo --no-color

deploy v2-good 0
# Wait until the controller reports Paused at 50%.
kubectl argo rollouts get rollout rollout-app -n rollout-demo --watch
# After checking the canary and stable endpoints, promote in another terminal.
kubectl argo rollouts promote rollout-app -n rollout-demo
kubectl argo rollouts status rollout-app -n rollout-demo --timeout 180s

deploy v2-bad 1
# Wait until Paused and verify the canary returns HTTP 500 while stable returns HTTP 200.
kubectl argo rollouts get rollout rollout-app -n rollout-demo --no-color
kubectl argo rollouts abort rollout-app -n rollout-demo
kubectl argo rollouts get rollout rollout-app -n rollout-demo --no-color

deploy v2-good 0
kubectl argo rollouts status rollout-app -n rollout-demo --timeout 180s
kubectl argo rollouts get rollout rollout-app -n rollout-demo --no-color
```

For the HTTP probes, forward each Service in a separate terminal and reconnect after each rollout stage so the selected pod matches the current Service selector.

```bash
kubectl port-forward -n rollout-demo svc/rollout-app-stable 18081:8080
kubectl port-forward -n rollout-demo svc/rollout-app-canary 18082:8080
```

```bash
curl -sS -w '\nHTTP %{http_code}\n' http://127.0.0.1:18081/api/status
curl -sS -w '\nHTTP %{http_code}\n' http://127.0.0.1:18082/api/status
kubectl argo rollouts dashboard --address 127.0.0.1 --port 13100 -n rollout-demo
```

The endpoint returns JSON identifying the app version. Open the local dashboard at `http://127.0.0.1:13100/rollouts/` and select the rollout.

![Argo Rollouts UI after the healthy revision was restored](argo-rollout-restored.png)
