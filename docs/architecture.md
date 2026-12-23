# Architecture Overview

## High-Level System Design

```
┌─────────────────────────────────────────────────────────────────────┐
│                        Developer Workflow                           │
│  Commit Code → Build Image → Push to ECR → Update Helm Values       │
└──────────────────────┬──────────────────────────────────────────────┘
                       │
                       ▼
┌─────────────────────────────────────────────────────────────────────┐
│                       Git Repository                                │
│  Helm charts, Argo Rollout manifests, Argo CD Applications          │
└──────────────────────┬──────────────────────────────────────────────┘
                       │
                       ▼
┌─────────────────────────────────────────────────────────────────────┐
│                       Argo CD (GitOps)                              │
│  - Watches Git repo for changes                                     │
│  - Syncs declarative desired state to Kubernetes                    │
│  - Manages multi-environment deployments                            │
└──────────────────────┬──────────────────────────────────────────────┘
                       │
                       ▼
┌─────────────────────────────────────────────────────────────────────┐
│                    Kubernetes Cluster (EKS)                         │
│                                                                      │
│  ┌────────────────────────────────────────────────────────────┐    │
│  │              Argo Rollouts Controller                       │    │
│  │  - Manages Rollout CRD (blue-green, canary)                │    │
│  │  - Orchestrates pod replicas and traffic weight changes    │    │
│  │  - Triggers analysis template evaluations                  │    │
│  │  - Handles automated rollback on failures                  │    │
│  └────────────┬─────────────────────────────────────────────┘    │
│               │                                                     │
│  ┌────────────▼─────────────────────────────────────────────────┐  │
│  │                    Istio Service Mesh                         │  │
│  │  - VirtualService: Weight traffic between versions            │  │
│  │  - DestinationRule: Load balancing, circuit breaker           │  │
│  │  - PeerAuthentication: mTLS encryption                        │  │
│  │  - Gateway: External ingress point                            │  │
│  │  - Telemetry: Trace sampling to Jaeger                        │  │
│  └────────────┬─────────────────────────────────────────────────┘  │
│               │                                                     │
│  ┌────────────▼─────────────────────────────────────────────────┐  │
│  │                 Application Pods                             │  │
│  │  ┌──────────────┐  ┌──────────────┐  ┌──────────────┐       │  │
│  │  │ Stable (v1)  │  │ Canary (v2)  │  │Preview (v2)  │       │  │
│  │  │              │  │              │  │              │       │  │
│  │  │ 100% traffic │  │  5%→20%→...  │  │  0% traffic  │       │  │
│  │  │              │  │              │  │  (blue-green)│       │  │
│  │  ├──────────────┤  ├──────────────┤  ├──────────────┤       │  │
│  │  │ /actuator/*  │  │ /actuator/*  │  │ /actuator/*  │       │  │
│  │  │ /metrics     │  │ /metrics     │  │ /metrics     │       │  │
│  │  │ /health      │  │ /health      │  │ /health      │       │  │
│  │  └──────────────┘  └──────────────┘  └──────────────┘       │  │
│  └────────────────────────────────────────────────────────────┘  │
│                                                                      │
│  ┌────────────────────────────────────────────────────────────┐    │
│  │        Prometheus + Grafana (Observability Stack)           │    │
│  │  - ServiceMonitor: Scrapes /actuator/prometheus             │    │
│  │  - PrometheusRule: Alert rules for rollout failures          │    │
│  │  - Grafana: Dashboards for v1 vs v2 comparison              │    │
│  └────────────┬─────────────────────────────────────────────────┘  │
│               │                                                     │
│  ┌────────────▼─────────────────────────────────────────────────┐  │
│  │      Kiali + Jaeger (Service Mesh Visualization)             │  │
│  │  - Kiali: Real-time traffic flow and mesh topology           │  │
│  │  - Jaeger: Distributed tracing across service calls          │  │
│  └────────────────────────────────────────────────────────────┘  │
│                                                                      │
└─────────────────────────────────────────────────────────────────────┘
                       │
                       ▼
┌─────────────────────────────────────────────────────────────────────┐
│             External Users (Availability Goal)                │
│  - Requests routed by Istio Gateway                                 │
│  - Always receive responses from healthy version (v1 or v2)         │
│  - Transparent traffic shifting - no 503 errors                     │
└─────────────────────────────────────────────────────────────────────┘
```

## Component Responsibilities

### Argo Rollouts Controller
- **Watches:** Rollout CRD in Kubernetes
- **Manages:** Pod replicas, replica set creation/destruction
- **Controls:** Istio traffic weight changes
- **Executes:** Analysis templates at each promotion step
- **Decides:** Promote to next step, abort, or rollback

### Istio Service Mesh
- **Ingress:** Gateway receives external traffic
- **Routing:** VirtualService distributes traffic by weight
- **Load Balancing:** DestinationRule round-robin to pods
- **Resilience:** Circuit breaker, retry, timeout policies
- **Security:** mTLS encryption between pods

### Prometheus + Grafana
- **Metrics Source:** Application exports /actuator/prometheus
- **Time-Series DB:** Prometheus stores metrics with 30-day retention
- **Analysis:** Argo Rollouts queries for error rate, latency, pod health
- **Visualization:** Grafana dashboard shows v1 vs v2 comparison

### Kiali + Jaeger
- **Traffic Graph:** Visualize requests between services
- **Tracing:** End-to-end request flows across components
- **Error Investigation:** Identify bottlenecks and failures

## Traffic Flow During Canary Deployment

### Step 1: Initial State (v1 Only)
```
User Request → Gateway → VirtualService (100% → v1) → Pod v1 → Response
```

### Step 2: Canary Start (5% to v2)
```
User Request → Gateway → VirtualService (95% → v1, 5% → v2) → Pod v1 or v2
Prometheus analyzes: error_rate < 0.5%, latency_p95 < 1000ms, restarts == 0
```

### Step 3: Canary Progresses (20%, 50%, 100%)
```
Step 2: 5% → v2, analyze
Step 3: 20% → v2, analyze
Step 4: 50% → v2, analyze
Step 5: 100% → v2, analyze
```

If any analysis FAILS:
```
Argo Rollouts aborts → Revert to 100% → v1 (all traffic)
```

### Final State (v2 Now Stable)
```
User Request → Gateway → VirtualService (100% → v2) → Pod v2 → Response
Old v1 pods scaled down after 5-10 min soak time
```

## Failure Scenarios Handled Automatically

### 1. Bad Application Metrics
```
Error rate > 0.5% → Argo Rollouts aborts → v1 active → No user impact
```

### 2. Pod Restarts
```
Pod crash loop → Analysis detects restarts > 0 → Abort → v1 active
```

### 3. Latency Spike
```
p95 latency > 1s → Analysis fails → Abort → v1 active
```

### 4. Pod Won't Become Ready
```
Readiness probe fails → Argo Rollouts waits → Timeout → Abort
```

### 5. DNS or Network Issues
```
Service unreachable → Kube probe fails → Pod marked unhealthy → Abort
```

## Data Flow for Metric-Based Promotion

```
1. Application Pod
   └→ Exports metrics: platform_app_requests_total, latency buckets
   └→ Updated every 30 seconds

2. Prometheus ServiceMonitor
   └→ Scrapes /actuator/prometheus every 30 seconds
   └→ Stores time-series in local storage

3. Argo Rollouts (every 30 sec at each step)
   └→ Queries Prometheus: PromQL queries
   └→ Example: success_rate = 1 - (5xx_errors / total_requests)
   └→ Compares against thresholds (>99.5%, <0.5% errors, <1s latency)
   └→ Decides: continue (promote) or abort

4. Decision
   └→ If threshold passed: promote to next weight step
   └→ If threshold failed: ABORT and revert to 100% stable
```

## Network Policy & Security

### Namespace Isolation
- `rollout-demo`: Application namespace
- `istio-system`: Istio control plane and gateway
- `monitoring`: Prometheus, Grafana, Alertmanager

### mTLS Communication
- All pod-to-pod traffic encrypted with Istio mTLS
- Sidecar proxies intercept traffic
- Certificates rotated automatically

### Pod Security
- Non-root user (`app:app`)
- Read-only root filesystem
- No privilege escalation
- Resource limits enforced

## Disaster Recovery

### Automatic Rollback Triggers
1. Analysis template failure (metrics exceed thresholds)
2. Pod restart count increases
3. Liveness probe fails
4. Readiness probe fails

### Manual Recovery Options
```bash
# Abort current rollout and revert to stable
kubectl argo rollouts abort rollout-app -n rollout-demo

# Rollback to previous revision
kubectl rollout undo rollout/rollout-app -n rollout-demo

# Scale down problematic version
kubectl scale rollout rollout-app --replicas=0 -n rollout-demo
```

### GitOps Recovery
If manual changes made, Argo CD automatically syncs back to Git state:
```bash
argocd app sync rollout-app-canary-prod
```

## Scaling Considerations

### Horizontal Pod Autoscaling (HPA)
- Min replicas: 2 (availability)
- Max replicas: 20 (cost control)
- Target CPU: 70%
- Target Memory: 80%

### Canary with HPA
- Stable pods scale up under load
- Canary pods scale in parallel
- Analysis runs on aggregate metrics

### Pod Disruption Budget (PDB)
- Min available: 1 pod during rollout
- Ensures at least 1 pod always running for user requests

## Conclusion

This architecture is designed to support (runtime validation pending):
- ✅ **Progressive traffic shifting** with an availability objective
- ✅ **Automated rollback** via Prometheus-based analysis
- ✅ **Observability** via Prometheus/Grafana/Kiali/Jaeger
- ✅ **GitOps management** via Argo CD
- ✅ **SRE practices** with health checks, PDB, HPA, RBAC
