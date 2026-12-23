# Failed Release Simulation Walkthrough

## Purpose

Demonstrate how the system detects and automatically recovers from a failed deployment, without manual intervention.

## The v2-Bad Version

A deliberately broken version simulating real production failures:

```java
public class PlatformApplication {
    @Value("${app.error-rate:0.0}")
    private double errorRate;

    @Value("${app.latency-ms:0}")
    private long latencyMs;

    @GetMapping("/")
    public ResponseEntity<Map<String, Object>> index() {
        // Simulate latency
        if (latencyMs > 0) {
            try { Thread.sleep(latencyMs); } catch (Exception e) {}
        }

        // Simulate random errors
        if (Math.random() < errorRate) {
            return ResponseEntity.status(500)
                .body(Map.of("error", "Simulated failure"));
        }

        return ResponseEntity.ok(...)
    }
}
```

### v2-Bad Configuration

```yaml
# Environment variables in deployment
- name: APP_ERROR_RATE
  value: "0.5"              # 50% of requests fail
- name: APP_LATENCY_MS
  value: "500"              # 500ms added latency
- name: FAIL_READINESS
  value: "true"             # Readiness probe returns 503
```

Result: Broken version that mimics production bugs

## Deployment Workflow

### Step 1: Deploy v1 Stable

```bash
make deploy-v1
```

Output:
```
Release "rollout-demo-v1" installed successfully.
Rollout created with v1 stable (2 replicas)
Istio VirtualService: 100% traffic to stable
```

Verify:
```bash
kubectl get pods -n rollout-demo -o wide
NAME                  READY   STATUS    RESTARTS   AGE
platform-app-xyz1     1/1     Running   0          30s
platform-app-xyz2     1/1     Running   0          30s

curl http://localhost:8080/
{"status": "ok", "version": "v1", "timestamp": "..."}
```

### Step 2: Deploy v2-Bad Canary

```bash
make deploy-v2-bad
```

This creates a Rollout with canary configuration:
```yaml
strategy:
  canary:
    steps:
    - setWeight: 5
      pause: { duration: 2m }
      analysis:
        templates: [canary-analysis]
    - setWeight: 20
      pause: { duration: 3m }
      analysis: {...}
```

Output:
```
Release "rollout-demo-v2-bad" installed successfully.
Argo Rollout updated with canary strategy
Istio weight: 95% stable (v1) → 5% canary (v2-bad)
```

Check pod status:
```bash
kubectl get pods -n rollout-demo -o wide
NAME                          READY   STATUS    RESTARTS   AGE
platform-app-xyz1            1/1     Running   0          2m
platform-app-xyz2            1/1     Running   0          2m
platform-app-v2bad-abc123    0/1     Pending   0          5s   # New v2-bad canary
```

### Step 3: Monitor Rollout Progress

```bash
make watch-rollout
```

Output (auto-refreshing):
```
Rollout Summary:
  Name:       rollout-app
  Namespace:  rollout-demo
  Strategy:   Canary
  Status:     Progressing
  Replicas:   2 stable, 1 canary
  Weight:     95% stable → 5% canary

Current Step: 1 (5% traffic)
  setWeight: 5
  pause: 2m (elapsed: 0m30s)
  analysis: waiting...
```

Wait for readiness:
```
T=30s:  Canary pod still initializing
        Readiness probe: FAILING (statusCode=503)

T=60s:  Pod remains not ready after 30s
        Argo Rollouts: progressDeadlineSeconds exceeded?
        OR analysis detects issue...
```

### Step 4: Automatic Analysis Detects Failure

```bash
kubectl get analysisrun -n rollout-demo -w
```

Output:
```
NAME                              PHASE      METRIC          VALUE
rollout-app-001-canary            Running    error-rate      0.501
                                            latency-p95     524
                                            pod-restarts    2
rollout-app-001-canary            Failed     error-rate      FAIL (0.501 > 0.005)
```

Prometheus metrics show:
```promql
# Error rate for v2-bad
sum(rate(istio_requests_total{
  response_code=~"5..",
  destination_service_name="rollout-app-canary"
}[2m])) /
sum(rate(istio_requests_total{
  destination_service_name="rollout-app-canary"
}[2m]))
= 0.501  # 50.1% error rate (FAIL, threshold: < 0.5%)
```

### Step 5: Automatic Rollback Triggered

Argo Rollouts detects analysis failure:
```
Analysis threshold exceeded:
  error_rate = 0.501 (threshold: < 0.005) → FAIL
  latency_p95 = 524ms (threshold: < 1000ms) → PASS
  pod_restart_rate = 2 (threshold: == 0) → FAIL

Consecutive failures: 2/2 → exceeds failureLimit
Decision: ABORT
```

Action taken:
```bash
# Istio VirtualService weight reverted
# OLD: 95% stable, 5% canary
# NEW: 100% stable, 0% canary

# v2-bad pods deleted
# v1 stable pods remain (2 running)
```

Observe in watch-rollout:
```
Status: Aborted
Phase: Aborted
Message: "AnalysisRun failed: error-rate exceeded threshold"

Weight: 100% stable → 0% canary
Replicas: 2 stable, 0 canary

Traffic:
  - v1 (stable): 100% ✓
  - v2-bad (canary): 0% (aborted)
```

### Step 6: Verify v1 Still Healthy

```bash
curl -s http://localhost:8080/ | jq
{
  "status": "ok",
  "version": "v1",
  "timestamp": "2024-05-21T10:45:00Z"
}

# Error rate back to baseline
curl -s http://localhost:8080/actuator/prometheus | grep platform_app_requests_total
# count = 0 errors (or very small percentage)
```

## What Happened from User Perspective

```
Timeline (User's view):

T=0:00    Request to service → v1 (healthy, 95% prob)
T=0:10    Requests routed: ~19 to v1, ~1 to v2-bad
T=0:20    v2-bad occasionally returns 500
T=0:30    User might see error: "Service temporarily unavailable"
          But ~95% of users unaffected (routing to v1)
T=0:45    Error spike detected, rollout aborts
T=1:00    Istio cuts v2-bad traffic to 0%
T=1:15    All requests back to v1
T=1:30    System stabilized

**User Impact:
  - ~95% of users: zero impact
  - ~5% of users: saw some errors for ~60 seconds
  - No complete outage or service down
  - Automatic recovery, no manual intervention**
```

## Monitoring Dashboards During Failure

### Grafana: Error Rate Panel

```
Graph shows:
- T=0-60s: Flat at ~0.1% (v1 only)
- T=60s: Spike to 2.5% (5% of traffic is to v2-bad with 50% errors)
- T=65s: Spike continues (analysis running)
- T=120s: Analysis detects → abort triggered
- T=130s: Error rate drops back to ~0.1% (traffic reverted to v1)
- T=135s: Fully recovered
```

### Grafana: Pod Count Panel

```
- Stable pods: 2 (constant)
- Canary pods: 0 → 1 → 0 (creates, runs, deleted)
```

### Kiali Service Graph

```
Before abort:
  Gateway → Stable (95% thick line)
  Gateway → Canary (5% thin line)

After abort (T=120s):
  Gateway → Stable (100% thick line)
  Gateway → Canary (0% no line)
```

## Logs During Failure

### Argo Rollouts Controller Log

```bash
kubectl logs -n argo-rollouts -f
...
2024-05-21T10:35:00Z INFO controller.rollout: starting analysis for rollout/rollout-app (step: 1)
2024-05-21T10:35:30Z INFO controller.analysis: querying prometheus for metric: error-rate
2024-05-21T10:35:30Z ERROR controller.analysis: metric failed: error-rate = 0.501 > 0.005
2024-05-21T10:35:60Z ERROR controller.analysis: metric failed again: error-rate = 0.498
2024-05-21T10:36:00Z WARNING controller.rollout: analysis failed, aborting rollout
2024-05-21T10:36:05Z INFO controller.rollout: reverting istio weight to stable
2024-05-21T10:36:10Z INFO controller.rollout: scaling down canary replicas
```

### Application Logs (v2-bad)

```bash
kubectl logs -l app=platform-app,version=v2-bad -n rollout-demo
...
2024-05-21T10:35:12Z INFO Starting app v2-bad...
2024-05-21T10:35:15Z WARN ERROR_RATE=0.5 (50% of requests will fail)
2024-05-21T10:35:15Z WARN LATENCY_MS=500 (adding 500ms delay)
2024-05-21T10:35:20Z DEBUG Request from 10.0.1.5: / → 500 (error)
2024-05-21T10:35:21Z DEBUG Request from 10.0.1.6: / → 500 (error)
2024-05-21T10:35:22Z DEBUG Request from 10.0.1.7: / → 200 (ok)
...
```

## Testing with Synthetic Load

To make errors more obvious:

```bash
make generate-load &
# Generates 100 req/s continuously

# Watch errors spike when v2-bad promoted:
watch 'curl http://localhost:8080/actuator/prometheus | grep error'
```

During failure, watch:
```bash
watch -n 1 'curl -s http://localhost:9090/api/v1/query?query=rate(istio_requests_total{response_code=~"5.."}[1m]) | jq .data.result[0].value'
```

Error rate spikes to ~0.025 (2.5% of 5% = about 50% of canary traffic).

## Cleanup

```bash
make cleanup
```

Removes:
- Rollout objects
- Helm releases
- Namespace

---

## Key Takeaway

**Expected outcomes to verify in a live drill**:

- Detection of failing candidate metrics and the controller's analysis result.
- Traffic restoration to the stable Service and recovery time.
- Actual user-facing errors and availability during the exercise.
- Git change history and rollout events.

This walkthrough is a procedure. The runtime drill has not yet been executed as part of the repository's validation.
