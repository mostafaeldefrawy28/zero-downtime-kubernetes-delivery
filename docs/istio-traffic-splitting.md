# Istio Traffic Splitting for Progressive Delivery

## Why Istio for Argo Rollouts?

Argo Rollouts manages **pods and replicas**.
Istio manages **traffic routing between them**.

Without Istio:
- Argo Rollouts can create 5% canary pods, but can't route 5% traffic to them
- Kubernetes Deployment does rolling updates (no traffic weight control)

With Istio:
- Argo Rollouts: "Create canary pod"
- Istio: "Route 5% of requests to canary"
- **Decoupled:** Pod readiness ≠ receiving traffic (they coordinate)

## Istio Components for Traffic Management

### 1. VirtualService (Routing Rules)

Defines **how traffic is routed** between destinations:

```yaml
apiVersion: networking.istio.io/v1beta1
kind: VirtualService
metadata:
  name: rollout-app
spec:
  hosts:
  - rollout-app.example.com           # Route for this host

  gateways:
  - istio-system/platform-gateway     # Ingress gateway

  http:
  - route:
    - destination:
        host: rollout-app-stable      # Service name
        port:
          number: 8080
      weight: 100                      # Send 100% traffic

    - destination:
        host: rollout-app-canary
        port:
          number: 8080
      weight: 0                        # Send 0% traffic
```

### 2. DestinationRule (Load Balancing Policy)

Defines **how to load balance within a destination**:

```yaml
apiVersion: networking.istio.io/v1beta1
kind: DestinationRule
metadata:
  name: rollout-app
spec:
  host: rollout-app-stable

  trafficPolicy:
    connectionPool:
      tcp:
        maxConnections: 1000           # TCP connections limit
      http:
        http1MaxPendingRequests: 100   # HTTP1 queue size
        maxRequestsPerConnection: 10

    outlierDetection:
      consecutive5xxErrors: 5
      interval: 30s
      baseEjectionTime: 30s
      splitExternalLocalOriginErrors: true
```

### 3. Gateway (Ingress Configuration)

Exposes services outside the mesh:

```yaml
apiVersion: networking.istio.io/v1beta1
kind: Gateway
metadata:
  name: platform-gateway
spec:
  selector:
    istio: ingressgateway              # Matches Istio ingressgateway pods

  servers:
  - port:
      number: 80
      name: http
      protocol: HTTP
    hosts:
    - rollout-app.example.com
```

## Traffic Weight Progression

### Blue-Green (Atomic Switch)

```
Before Promotion:
  VirtualService weights: stable=100, preview=0
  Traffic: 100% → v1 (Blue)

After Promotion:
  VirtualService weights: stable=100, preview=0
  (But stable now points to v2 via selector change)
  Traffic: 100% → v2 (Green)
```

### Canary (Progressive Shift)

Argo Rollouts updates weights automatically at each step:

```yaml
# Step 1: 5% canary
weight:
  stable: 95
  canary: 5

# Step 2: 20% canary
weight:
  stable: 80
  canary: 20

# Step 3: 50% canary
weight:
  stable: 50
  canary: 50

# Step 4: 100% canary
weight:
  stable: 0
  canary: 100
```

## How Istio Routes Traffic

### Request Flow

```
User Request
    ↓
Gateway (Envoy proxy)
    ↓
Match VirtualService host (rollout-app.example.com)
    ↓
Check weight rules:
    stable: 95%  → rollout-app-stable (K8s Service)
    canary: 5%   → rollout-app-canary (K8s Service)
    ↓
Load balancing:
    stable Service → backend pods (v1)
    canary Service → backend pods (v2)
    ↓
Deliver request to pod
```

### Service Discovery

Istio uses Kubernetes Services for endpoint discovery:

```bash
# Kubernetes Service: rollout-app-stable
apiVersion: v1
kind: Service
metadata:
  name: rollout-app-stable
spec:
  selector:
    app: platform-app
    rollout-version: stable        # Argo Rollouts sets this label
  ports:
  - port: 8080
    targetPort: 8080
```

**Argo Rollouts updates pod labels:**
- During deployment, Argo creates pods with `rollout-version: canary`
- Service selector matches, endpoints added
- Istio sees endpoints, routes traffic

**During promotion:**
- Argo relabels: `rollout-version: stable` (blue-green)
- Service selector match changes
- Traffic immediately shifts

## VirtualService Weight Management

### Argo Rollouts Integration

Argo Rollouts directly updates VirtualService weights via controller:

```yaml
# helm/rollout-app/values.yaml
trafficRouting:
  istio:
  - name: rollout-app
    hosts:
    - rollout-app.example.com

# During deployment:
# kubectl patch vs rollout-app --patch='...'
```

### Manual Weight Update

```bash
# Get current VirtualService
kubectl get vs rollout-app -n rollout-demo -o yaml

# Edit weights manually (not recommended during rollout)
kubectl patch vs rollout-app -n rollout-demo \
  -p '{"spec":{"http":[{"route":[{"destination":{"host":"rollout-app-stable"},"weight":80},{"destination":{"host":"rollout-app-canary"},"weight":20}]}]}}'
```

## Advanced Routing

### Header-Based Routing

Route based on HTTP headers:

```yaml
apiVersion: networking.istio.io/v1beta1
kind: VirtualService
metadata:
  name: rollout-app
spec:
  http:
  - match:
    - headers:
        user-type:
          exact: "internal"
    route:
    - destination:
        host: rollout-app-canary  # Internal users get canary first
      weight: 100

  - route:                        # Default route
    - destination:
        host: rollout-app-stable
      weight: 95
    - destination:
        host: rollout-app-canary
      weight: 5
```

### URI-Based Routing

Route specific paths to canary:

```yaml
http:
- match:
  - uri:
      prefix: "/api/experimental"
  route:
  - destination:
      host: rollout-app-canary   # New endpoints to canary only
    weight: 100

- match:
  - uri:
      prefix: "/"
  route:
  - destination:
      host: rollout-app-stable
    weight: 95
  - destination:
      host: rollout-app-canary
    weight: 5
```

### Timeout & Retry Policies

```yaml
apiVersion: networking.istio.io/v1beta1
kind: VirtualService
metadata:
  name: rollout-app
spec:
  http:
  - route:
    - destination:
        host: rollout-app-stable
        port:
          number: 8080
      weight: 100

    timeout: 10s                   # Request timeout
    retries:
      attempts: 3                  # Retry up to 3 times
      perTryTimeout: 2s            # 2s timeout per attempt
```

## Observability

### Traffic Metrics

Istio collects metrics for all traffic:

```promql
# Total requests by destination
rate(istio_requests_total[1m]) by (destination_service_name)

# Error rate by destination
sum(rate(istio_requests_total{response_code=~"5.."}[1m]))
by (destination_service_name)

# Latency percentiles
histogram_quantile(0.95,
  rate(istio_request_duration_milliseconds_bucket[1m])
) by (destination_service_name)

# Traffic split percentage (canary vs stable)
sum(rate(istio_requests_total{destination_service_name="rollout-app-canary"}[1m]))
/
sum(rate(istio_requests_total{destination_service_name=~"rollout-app-.*"}[1m]))
* 100
```

### Kiali Service Graph

Visualize traffic:

```bash
kubectl port-forward svc/kiali 20000:20000 -n istio-system
# Open http://localhost:20000
```

Shows:
- Nodes: Services (stable, canary)
- Edges: Traffic flows between services
- Edge thickness: Traffic volume
- Edge color: Request success/failure

## mTLS & Security

### Enforce mTLS Between Services

```yaml
apiVersion: security.istio.io/v1beta1
kind: PeerAuthentication
metadata:
  name: default
spec:
  mtls:
    mode: PERMISSIVE    # Also accept non-mTLS initially
```

Then gradually enforce:

```yaml
mode: STRICT            # Only mTLS
```

### Authorization Policy

```yaml
apiVersion: security.istio.io/v1beta1
kind: AuthorizationPolicy
metadata:
  name: allow-traffic
spec:
  rules:
  - from:
    - source:
        principals: ["cluster.local/ns/istio-system/sa/ingress"]
    to:
    - operation:
        methods: ["GET", "POST"]
        paths: ["/", "/health"]
```

## Troubleshooting Traffic Weight

### Problem: Traffic Not Split as Expected

Check VirtualService:
```bash
kubectl get vs rollout-app -n rollout-demo -o yaml | grep -A 20 "http:"
```

Check Service endpoints:
```bash
kubectl get ep rollout-app-stable -n rollout-demo
kubectl get ep rollout-app-canary -n rollout-demo
```

Check DestinationRule:
```bash
kubectl get dr rollout-app -n rollout-demo -o yaml
```

### Problem: Canary Pods Not Receiving Traffic

1. Check Service selector labels match pods
   ```bash
   kubectl get pods -n rollout-demo -L rollout-version
   ```

2. Check NetworkPolicy blocking traffic
   ```bash
   kubectl get networkpolicy -n rollout-demo
   ```

3. Check Istio injection enabled
   ```bash
   kubectl get ns rollout-demo -o yaml | grep istio-injection
   ```

### Debug with Istioctl

```bash
# Check VirtualService config
istioctl analyze -n rollout-demo

# View Envoy config
kubectl exec -it <pod> -n rollout-demo -- \
  istioctl proxy-config route

# View cluster config (backend endpoints)
kubectl exec -it <pod> -n rollout-demo -- \
  istioctl proxy-config cluster
```

## Performance Impact

### Latency Overhead

Istio adds Envoy proxy sidecar:
- ~50ms additional latency per hop (typical)
- Highly optimized, negligible impact at scale

### CPU/Memory Usage

- Envoy sidecar: ~50m CPU, ~100Mi memory per pod
- Control plane: Istiod: ~200m CPU, ~500Mi memory

## Best Practices

1. **Use Services for routing** - Don't route directly to pods
2. **Label pods correctly** - Service selectors depend on labels
3. **Use traffic policies** - Set connection pools, retry limits
4. **Monitor metrics** - Dashboard to verify weight distribution
5. **Test weights locally** - Use port-forward before production
6. **Gradual mTLS rollout** - Start PERMISSIVE, move to STRICT
7. **Keep it simple** - Too many routing rules = hard to debug

---

See: https://istio.io/latest/docs/reference/config/networking/virtual-service/
