# Automated Rollback Triggers & Procedures

## How Automatic Rollback Works

Argo Rollouts continuously monitors a deployment through **AnalysisRun** objects. If analysis fails at any step, rollback is triggered automatically—no manual intervention needed.

## Rollback Triggers

### 1. Failed Prometheus Metric Analysis

```
Canary Progress: 5% traffic to v2
Analysis runs every 30 seconds:

Query: error_rate = 5xx_errors / total_requests
Result: 0.08 (8%)
Threshold: < 0.005 (0.5%)
Decision: FAIL (0.08 > 0.005)

Action: Argo Rollouts ABORTS
  - Istio reverts: 100% → stable (v1)
  - Canary pods: scaled down
  - Stable pods: continue serving requests
```

### 2. Pod Readiness Probe Fails

```
New v2 pod deployed
Readiness probe: /actuator/health/readiness
Result: Returns 503 (Service Unavailable)

Argo Rollouts:
  - Detects pod not ready after initialDelaySeconds + failureThreshold
  - Waits up to progressDeadlineSeconds (default 600s / 10min)
  - If still not ready: ABORT

Action: v2 pods killed, v1 stable remains
```

### 3. Pod CrashLoopBackOff

```
v2 pod starts, runs for 2 seconds, crashes
Kubelet sees crash, waits (exponential backoff: 1s, 2s, 4s...)
After several retries, pod enters CrashLoopBackOff

Argo Rollouts:
  - Detects pod not running
  - Waits progressDeadlineSeconds
  - ABORT if still not recovered
```

### 4. Pod OOMKilled (Out of Memory)

```
v2 pod requests 512Mi
Application uses > 512Mi
Kernel: OOMKill process
Pod restarts

Argo Rollouts checks:
  - Restart count increased
  - Analysis template: pod_restart_rate > 0
  - Decision: FAIL
```

### 5. Liveness Probe Fails

```
Liveness probe: /actuator/health/liveness
v2 pod hangs, probe returns timeout

Kubelet:
  - Detects liveness failure
  - Kills pod after failureThreshold
  - Pod restarts

Argo Rollouts:
  - Sees restart count increase
  - Analysis detects restarts > 0
  - Decision: FAIL, ABORT
```

## Timeline of Automatic Rollback

```
T=0:00    Deploy canary v2 (v1 stable)
T=0:30    Shift 5% traffic to v2
T=0:60    Prometheus analysis query 1 - PASS (error_rate = 0.002)
T=1:30    Prometheus analysis query 2 - PASS
T=1:45    Error spike in v2 pods, requests start failing
T=2:00    Prometheus analysis query 3 - FAIL (error_rate = 0.15)
          Failure threshold: failureLimit=2
T=2:30    Prometheus analysis query 4 - FAIL (error_rate = 0.18)
          Consecutive failures: 2/2
          Decision: ABORT
T=2:45    Argo Rollouts executes abort:
          - Set weight: 100% stable (v1), 0% canary (v2)
          - Istio updates VirtualService immediately
          - Traffic stopped flowing to v2
T=3:00    Argo Rollouts scales down v2 pods
T=3:30    v2 pods terminated
          Result: Rollback complete, v1 stable 100% traffic

User Impact:
  - Some users (5%) experienced elevated error rate for ~30-45 seconds
  - After abort, all traffic reverted to v1 (healthy)
  - No complete service outage (v1 was always available)
  - Recovery time: ~1 minute from error detection to full resolution
```

## Manual Rollback Procedures

### Option 1: Abort Current Rollout

```bash
kubectl argo rollouts abort rollout-app -n rollout-demo
```

This:
1. Sets weight: 100% stable, 0% canary
2. Scales down canary pods
3. Marks rollout as `Aborted`

Use when: Canary is progressing but you want to stop it manually.

### Option 2: Rollback to Previous Revision

```bash
kubectl rollout undo rollout/rollout-app -n rollout-demo --to-revision=1
```

This:
1. Terminates current ReplicaSet
2. Revives previous ReplicaSet (v1)
3. Scales up to original replica count
4. Argo Rollouts controller takes over

Use when: Rollout already completed but you need to revert to an earlier version.

### Option 3: Extreme: kubectl delete

```bash
kubectl delete rollout rollout-app -n rollout-demo
```

This deletes the entire Rollout object. Kubernetes cascade deletes related pods. Use only as last resort.

## Preventing False Positives

### Problem: Analysis Fails on Temporary Spike

```
Normal error rate: 0.1%
Temporary spike: 2% for 60 seconds (might be GC pause)
Analysis threshold: < 0.5%
Result: FAIL, abort triggered

User impact: Unnecessary rollback disrupts legitimate deployment
```

### Solution: Configure Failure Limits

```yaml
metrics:
- name: error-rate
  failureLimit: 2              # Allow 2 consecutive failures
  interval: 30s                # Query every 30s
  successCriteria: "result[0] < 0.005"
```

This requires 2 consecutive failures before aborting.

### Better Solution: Use Request Rate Thresholds

```yaml
- name: error-rate
  successCriteria: "result[0] < 0.005 or result[1] < 100"
  # Fail only if: error_rate > 0.5% AND traffic > 100 req/s
```

Ignores false positives when traffic is very low.

## Recovery After Abort

### Check Rollout Status

```bash
kubectl describe rollout rollout-app -n rollout-demo
```

Output:
```
Status:
  Phase:           Aborted
  AbortedAt:       2024-05-21T10:35:00Z
  Message:         Analysis step failed: error-rate too high (0.18 > 0.005)
```

### Investigate Why It Failed

1. **Check pod logs**
   ```bash
   kubectl logs -l app=platform-app,version=v2 -n rollout-demo -f
   ```
   Look for: exceptions, panics, out-of-memory

2. **Check metrics in Prometheus**
   ```promql
   rate(platform_app_requests_total{version="v2"}[5m])
   sum(rate(istio_requests_total{response_code=~"5.."}[5m])) by (destination_service_name)
   ```

3. **Check Grafana dashboard**
   - v2 error rate spike
   - v2 latency spike
   - Pod restarts on v2

### Fix & Retry

1. Fix the bug in source code
2. Build new image
3. Push to registry
4. Update Helm values (image tag)
5. Commit to Git
6. Argo CD syncs → new Rollout created
7. Restart deployment process

## Preventing Need for Rollback

### 1. Pre-Promotion Smoke Tests

```yaml
prePromotionAnalysis:
  templates:
  - name: smoke-tests
```

Tests run before traffic shift:
- Service availability
- Health probes
- Metrics endpoint
- Response correctness

### 2. Synthetic Traffic in Canary

```bash
# Generate requests to canary version before promoting traffic
while true; do
  curl http://rollout-app-canary:8080/ &
  sleep 0.1
done
```

### 3. Progressive Thresholds

Start with strict thresholds, loosen over time:

```yaml
# Step 1: 5% traffic - strict thresholds
- setWeight: 5
  analysis:
    threshold: 1
    queries: [error_rate, latency, restarts]

# Step 2: 20% - can tolerate more errors (more data)
- setWeight: 20
  analysis:
    threshold: 2

# Step 3: 50% - definitely working if we got here
- setWeight: 50
  analysis:
    threshold: 2
```

## Monitoring Rollback Events

```bash
# Watch for abort events
kubectl get events -n rollout-demo --sort-by='.lastTimestamp'

# Check AnalysisRun objects (created per step)
kubectl get analysisrun -n rollout-demo -w

# View analysis results
kubectl describe analysisrun rollout-app-001 -n rollout-demo
```

## Alerting on Rollback

```yaml
# Prometheus alert rule
- alert: RolloutAborted
  expr: increase(argo_rollout_phase_total{phase="Aborted"}[5m]) > 0
  for: 1m
  annotations:
    summary: "Rollout {{ $labels.rollout }} was aborted"
    description: "Possible failed deployment at {{ $value }}"
```

This alerts oncall when automatic rollback happens.

## Conclusion

**Automatic rollback = instant safety net**

- Catch issues at 5% traffic instead of 100%
- Revert within seconds (user perceives as ~1 min latency spike, not outage)
- GitOps enables instant re-deployment of fix
- No manual heroics or emergency calls
- Increases confidence in deploying frequently

This is how you "deploy with confidence."
