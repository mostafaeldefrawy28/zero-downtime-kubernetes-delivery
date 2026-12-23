# Canary Deployment Strategy

## What is Canary?

Canary deployment gradually shifts traffic to a new version while monitoring metrics:

1. Start with 0% traffic to v2 (canary)
2. Shift 5% traffic to v2, monitor metrics
3. If metrics healthy: shift 20%, monitor
4. Progress: 5% → 20% → 50% → 100%
5. If metrics fail at any step: ABORT and revert to 100% v1

## Advantages
- ✅ Detect issues with real production traffic (small percentage)
- ✅ Gradual risk reduction (5% impact vs 100% instant)
- ✅ Less resource overhead (only 1-2 canary pods)
- ✅ Natural traffic load testing during promotion
- ✅ Automatic rollback on bad metrics

## Disadvantages
- ❌ Longer promotion time (30+ minutes)
- ❌ "Mixed version" state (some users get v1, some v2)
- ❌ Requires robust metric analysis pipeline
- ❌ Database compatibility still required

## How It Works

### Argo Rollout CRD (Canary)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: rollout-app
spec:
  replicas: 2
  strategy:
    canary:
      stableService: rollout-app-stable
      canaryService: rollout-app-canary
      steps:
      - setWeight: 5
        pause: { duration: 2m }
        analysis:
          interval: 30s
          threshold: 1
          templates:
          - name: canary-analysis
      - setWeight: 20
        pause: { duration: 3m }
        analysis: { ... }
      - setWeight: 50
        pause: { duration: 3m }
        analysis: { ... }
      - setWeight: 100
        analysis: { ... }
```

### Services

**Stable Service** - Receives remaining traffic (100% - canary%)
```yaml
apiVersion: v1
kind: Service
metadata:
  name: rollout-app-stable
spec:
  selector:
    app: platform-app
    rollout-version: stable
```

**Canary Service** - Receives progressive traffic
```yaml
apiVersion: v1
kind: Service
metadata:
  name: rollout-app-canary
spec:
  selector:
    app: platform-app
    rollout-version: canary
```

### Istio VirtualService (Dynamic Weight)

```yaml
apiVersion: networking.istio.io/v1beta1
kind: VirtualService
metadata:
  name: rollout-app
spec:
  hosts:
  - rollout-app.example.com
  http:
  - route:
    - destination:
        host: rollout-app-stable
        port: { number: 8080 }
      weight: 95              # ← Argo Rollouts updates this
    - destination:
        host: rollout-app-canary
        port: { number: 8080 }
      weight: 5               # ← Starts at 0%, increases: 5→20→50→100
```

## Traffic Progression

```
Time    Step    Stable    Canary    Result
────────────────────────────────────────────
T=0     Init    100%      0%        v1 only
        +2m     100%      0%        Analyze...
────────────────────────────────────────────
T=2m    Step 1  95%       5%        Traffic split
        +3m     95%       5%        Analyze...
────────────────────────────────────────────
T=5m    Step 2  80%       20%       More traffic to v2
        +3m     80%       20%       Analyze...
────────────────────────────────────────────
T=8m    Step 3  50%       50%       Equal split
        +3m     50%       50%       Analyze...
────────────────────────────────────────────
T=11m   Step 4  0%        100%      Full cutover
        +2m     0%        100%      Final analysis...
────────────────────────────────────────────
T=13m   Done    -         100%      v2 now stable
```

## Analysis Template (Metric-Based Gates)

Each step runs analysis queries:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AnalysisTemplate
metadata:
  name: canary-analysis
spec:
  metrics:
  - name: error-rate
    interval: 30s
    failureLimit: 2
    successCriteria: "result[0] < 0.005"  # < 0.5%
    provider:
      prometheus:
        query: |
          sum(rate(istio_requests_total{response_code=~"5.."}[2m]))
          /
          sum(rate(istio_requests_total[2m]))

  - name: latency-p95
    interval: 30s
    failureLimit: 2
    successCriteria: "result[0] <= 1000"  # <= 1000ms
    provider:
      prometheus:
        query: |
          histogram_quantile(0.95,
            sum(rate(istio_request_duration_milliseconds_bucket[2m])) by (le)
          )

  - name: pod-restart-rate
    interval: 60s
    failureLimit: 1
    successCriteria: "result[0] == 0"     # No restarts
    provider:
      prometheus:
        query: |
          increase(kube_pod_container_status_restarts_total[5m])
```

## Deployment Workflow

### 1. Deploy v1 Stable
```bash
make deploy-v1
```

### 2. Deploy v2 Canary
```bash
make deploy-v2-good
```

Creates:
- 1 canary pod (v2)
- Istio: 0% traffic to canary (100% stable)
- Analysis template ready

### 3. Wait for Pause Steps to Complete
```bash
make watch-rollout
```

Argo Rollouts automatically:
- Waits 2-3 minutes
- Queries Prometheus every 30 seconds
- Checks if `error_rate < 0.5%`, `latency_p95 < 1s`, `restarts == 0`
- If all pass: promote to next step automatically

### 4. Monitor Progress
```bash
kubectl get analysisrun -n rollout-demo
```

Output:
```
NAME                          PHASE      STATUS
rollout-app-abcd1-1-canary    Successful ✓
rollout-app-abcd1-2-canary    Successful ✓
rollout-app-abcd1-3-canary    Successful ✓
rollout-app-abcd1-4-canary    Successful ✓
```

### 5. Complete (v2 Now Stable)
- v2 receives 100% traffic
- v1 pods scale down
- v2 becomes new stable version

## Failure Scenario (Abort)

If analysis fails at any step:

```
Step 2: Shift to 20%, monitor metrics
Prometheus detects: error_rate = 0.08 (8% - FAIL)
Analysis fails: threshold 0.5% exceeded
Argo Rollouts: ABORT
Immediate action: Revert to 100% v1 traffic
Expected result: stable traffic restored; measure actual user impact and downtime in a live drill.
```

### Output
```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: rollout-app
status:
  phase: Aborted
  abortedAt: 2024-05-21T10:35:00Z
  message: "Analysis step failed: error-rate too high"
```

## Commands

```bash
# Deploy both versions
make deploy-v1
make deploy-v2-good

# Watch automatic progression
make watch-rollout

# Generate traffic for analysis to detect
make generate-load &

# Manually skip step (advance to next weight)
make promote

# Abort if something looks wrong
make abort

# Rollback if issues persist
make rollback
```

## Monitoring Canary

### Grafana Dashboard
- Error rate by version (watch for spike during shift)
- Latency percentiles (p50, p95, p99)
- Pod count (stable decreasing, canary increasing)
- Request distribution by version

### Kiali Service Graph
- See traffic flowing from Gateway → Stable (decreasing)
- See traffic flowing from Gateway → Canary (increasing)
- Mouse over flows to see request rates and latency

### Prometheus Queries

```promql
# Traffic percentage to canary
sum(rate(istio_requests_total{destination_service_name="rollout-app-canary"}[1m]))
/
sum(rate(istio_requests_total{destination_service_name=~"rollout-app-.*"}[1m]))
* 100

# Error rate trend
sum(rate(istio_requests_total{response_code=~"5.."}[5m])) by (destination_service_name)

# Latency comparison
histogram_quantile(0.95, ...) by (destination_service_name)
```

## Best Practices

1. **Start small (5%)** - Catch issues early with low blast radius
2. **Pause between steps** - Give metrics time to stabilize (2-3 min)
3. **Monitor dashboards** - Watch Grafana in real-time
4. **Set realistic thresholds** - Don't make success criteria impossible
5. **Generate load** - Natural traffic during canary (or synthetic)
6. **Have rollback ready** - Practice `make rollback` procedure
7. **Post-deployment monitoring** - Watch after 100% cutover for issues
8. **Gradual threshold reduction** - Increase strictness over time

## When to Use Canary

✅ Good for:
- Large changes (API updates, major features)
- Production traffic testing before full rollout
- Performance regressions detection
- Gradual risk reduction
- Applications with good metric collection

❌ Not good for:
- Simple, low-risk changes (use blue-green)
- Situations requiring instant rollback
- When database must be migrated all at once

## See Also

- [Blue-Green](blue-green.md) - For instant switchover
- [Automated Rollback](automated-rollback.md) - How failure detection works
- [Argo Rollouts](argo-rollouts.md) - CRD details
