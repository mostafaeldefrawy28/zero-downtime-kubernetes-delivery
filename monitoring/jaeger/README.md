# Jaeger - Distributed Tracing for Microservices

[Jaeger](https://www.jaegertracing.io/) provides distributed tracing to track requests across services and understand latency and dependencies.

## Installation

### Option 1: Jaeger Operator

```bash
kubectl apply -f https://github.com/jaegertracing/jaeger-kubernetes/raw/main/jaeger-operator-crd.yaml

kubectl create namespace observability

cat <<EOF | kubectl apply -f -
apiVersion: jaegertracing.io/v1
kind: Jaeger
metadata:
  name: jaeger
  namespace: observability
spec:
  strategy: allInOne
  allInOne:
    image: jaegertracing/all-in-one:latest
    options:
      log-level: info
  storage:
    type: memory
  ingress:
    enabled: false
EOF
```

### Option 2: Helm Chart

```bash
helm repo add jaegertracing https://jaegertracing.github.io/helm-charts
helm repo update

helm install jaeger jaegertracing/jaeger \
  -n observability \
  --create-namespace
```

## Access Jaeger

```bash
kubectl port-forward -n observability svc/jaeger 16686:16686
# Open: http://localhost:16686
```

## What to Look For During Rollouts

### 1. **Service Dependencies**
Shows how the application calls external services and dependencies.

### 2. **Request Tracing**
- See the full path of a single request
- Identify slow components (e.g., database calls)
- Find errors at each step

### 3. **Latency Analysis**
- Trace duration broken down by component
- Istio sidecar proxy contribution to latency
- Application processing time

## During Canary Deployment

1. **Service topology**
   - View traffic from Istio Gateway → Stable Service
   - Same topology for Canary Service

2. **Compare latencies**
   - v1 trace: expected latency
   - v2 trace: higher latency if LATENCY_MS > 0

3. **Error traces**
   - v2-bad scenario: traces show 500 errors
   - Error messages indicate failure reason

## Example: Trace a Request

1. Open Jaeger UI
2. Service: select `rollout-app-stable`
3. Operation: select `GET /`
4. Hit Find Traces
5. Click a trace to see spans:
   - `Ingress` (Istio Gateway)
   - `VirtualService` (Istio routing)
   - `ServiceAccount` (RBAC check)
   - Application request
   - Response time

## Persistent Storage (Production)

By default, Jaeger uses in-memory storage (data lost on restart).

For production, use Elasticsearch:

```yaml
apiVersion: jaegertracing.io/v1
kind: Jaeger
metadata:
  name: jaeger-prod
  namespace: observability
spec:
  strategy: production
  storage:
    type: elasticsearch
    elasticsearch:
      nodeCount: 3
      resources:
        requests:
          cpu: 500m
          memory: 2Gi
```

See [Jaeger docs](https://www.jaegertracing.io/docs/latest/deployment/) for details.
