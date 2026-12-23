# Kiali - Istio Service Mesh Visualization

[Kiali](https://kiali.io/) provides visual representation of the Istio service mesh, showing traffic patterns, metrics, and tracing data.

## Installation

```bash
helm repo add kiali https://kiali.org/helm-charts
helm repo update

helm install kiali kiali/kiali-server \
  -n istio-system \
  --set auth.strategy="anonymous" \
  --set external_services.prometheus.url="http://prometheus:9090" \
  --set external_services.grafana.url="http://grafana:3000"
```

## Access Kiali

```bash
kubectl port-forward -n istio-system svc/kiali 20000:20000
# Open: http://localhost:20000
```

## What to Look For During Rollouts

### 1. **Traffic Flow Graph**
- See requests flowing between stable and canary services
- Watch the percentage split change during canary progression
- Identifies bottlenecks and latency

### 2. **Metrics**
- Request rate by version
- Error rate comparison (should see high errors in v2-bad scenario)
- Latency distribution

### 3. **Health Status**
- Green = healthy pods
- Yellow = degraded
- Red = errors

### 4. **Service Mesh Configuration**
- VirtualService weights
- DestinationRule subsets
- PeerAuthentication (mTLS) status

## During Canary with v2-good

Expected behavior:
1. Graph shows 100% traffic to stable (v1)
2. Click on the canary version, see 0% traffic
3. After step 1: canary gets 5% traffic
4. Error rate graph stays flat (good metrics)
5. Traffic gradually increases: 5% → 20% → 50% → 100%

## During Canary with v2-bad

Expected behavior:
1. Start: 100% to v1
2. Shift to v2-bad: 5% traffic
3. Kiali shows error rate spike
4. Argo Rollouts aborts (red icon appears)
5. Traffic reverts to v1 (100%)

## Optional: Enable Distributed Tracing

See [../../docs/troubleshooting.md](../../docs/troubleshooting.md) for Jaeger integration.
