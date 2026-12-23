# Interview Explanation & Q&A

## 60-Second Elevator Pitch

> "I designed a progressive-delivery lab for Kubernetes using Argo Rollouts, Istio, Helm, Argo CD and Prometheus/Grafana. The canary configuration specifies staged traffic weights and analysis gates, while blue-green uses active and preview services. I implemented a portable app with controllable HTTP failures and verified its endpoints, rendering and manifest checks locally. Real controller behavior, rollback time, user impact and zero-downtime outcomes still require cluster testing."

---

> The scenarios and timelines below are illustrative design examples, not observed production results.

## Common Interview Questions

### Q1: What's the difference between blue-green and canary?

**Blue-Green:**
- Deploy v2 in parallel with v1 (both running)
- Test v2 with zero traffic
- Cut traffic instantly: 100% v1 → 100% v2 (atomic)
- Need 2x resources
- Fast rollback (just switch traffic back)

**Canary:**
- Deploy v2 alongside v1
- Gradually shift traffic: 5% → 20% → 50% → 100%
- Detect issues with small percentage of real traffic
- Lower resource overhead (1-2 canary pods)
- Longer promotion time (30+ minutes)

**When to use:**
- Blue-green: Low-risk changes, need instant rollback
- Canary: Major changes, need production traffic testing

### Q2: How does automatic rollback work?

Rollback happens through an **AnalysisTemplate** that Argo Rollouts runs at each step:

```
1. New version deployed
2. At each traffic weight step:
   - Argo Rollouts queries Prometheus
   - Example: "error_rate < 0.5%?"
   - If YES → promote to next step
   - If NO → abort, revert to 100% stable
3. Rollback is automatic, immediate, no manual intervention
```

Metrics analyzed:
- HTTP 5xx error rate (threshold: < 0.5%)
- Request success rate (threshold: > 99.5%)
- p95 latency (threshold: < 1 second)
- Pod restart count (threshold: = 0)
- Pod health status

### Q3: Why use Argo Rollouts instead of native Kubernetes Deployment?

**Native Deployment** only supports:
- Rolling update (serial pod recreation, slow)
- Recreate (immediate downtime)

**Argo Rollouts CRD** provides:
- Blue-green deployments (atomic cutover)
- Canary with traffic weight management (requires Istio/SMI)
- Analysis templates (metric-based promotion/rollback)
- Manual promotion gates (review before shipping)
- Pause steps (let metrics stabilize)

Native Deployment cannot:
- ❌ Shift traffic to new version without readiness probe
- ❌ Abort and rollback based on metrics
- ❌ Manage traffic weights (needs service mesh)
- ❌ Hold at a step for manual review

### Q4: Why use Istio with Argo Rollouts?

**Argo Rollouts** manages pods and replica counts.
**Istio** manages *traffic routing* between them.

Together:
- Argo Rollouts: "Create 5% canary pod"
- Istio: "Route 5% of requests to that pod"
- Decoupled: pod ready ≠ receiving traffic (Argo + Istio coordinate)

**Without Istio:**
- Argo Rollouts can't shift traffic (Deployment uses label selectors only)
- K8s Deployment would do rolling update (old pods → new pods, gradual)
- No way to route 5% to new, 95% to old simultaneously

**Istio enables:**
```yaml
VirtualService:
  http:
  - route:
    - destination: stable
      weight: 95
    - destination: canary
      weight: 5
```

### Q5: What metrics decide promotion or rollback?

**AnalysisTemplate queries Prometheus:**

1. **HTTP 5xx Error Rate**
   ```promql
   sum(rate(istio_requests_total{response_code=~"5.."}[2m]))
   / sum(rate(istio_requests_total[2m]))

   Threshold: < 0.5%
   Reason: Catch crashes, code panics, dependency failures
   ```

2. **Request Success Rate**
   ```promql
   sum(rate(istio_requests_total{response_code!~"5.."}[2m]))
   / sum(rate(istio_requests_total[2m]))

   Threshold: > 99.5%
   Reason: Explicitly check for healthy responses
   ```

3. **Latency (p95)**
   ```promql
   histogram_quantile(0.95, sum(rate(..._duration_bucket[2m])) by (le))

   Threshold: < 1000ms
   Reason: Detect performance regressions
   ```

4. **Pod Restart Count**
   ```promql
   increase(kube_pod_container_status_restarts_total[5m])

   Threshold: == 0
   Reason: Catch crash loops
   ```

### Q6: How do you prevent breaking the app during rollout?

**Multiple layers:**

1. **Readiness Probe**
   - Pod won't receive traffic until passing probe
   - Argo Rollouts waits for readiness

2. **Smoke Tests**
   - Pre-promotion analysis tests v2 health
   - Queries /actuator/health/readiness
   - Tests /actuator/prometheus availability

3. **Resource Limits**
   - CPU/memory requests prevent over-subscription
   - OOMKill terminates broken version

4. **Pod Disruption Budget**
   - Keeps minimum 1 pod running during rollout
   - Users always have a healthy endpoint

5. **Network Policy**
   - Restrict pod communication
   - Prevent cascading failures

6. **Automated Analysis**
   - Prometheus detects errors in seconds
   - Argo Rollouts aborts before user impact spreads

### Q7: What happens if v2 crashes during canary?

```
Timeline:
T=0     Canary: 5% traffic to v2
T=30s   v2 pod gets request → crashes (OOMKill or crash loop)
T=60s   Readiness probe fails on v2 pod
T=90s   Kube scale down v2 pod (after failureThreshold hits)
T=120s  Prometheus sees: 0 pods for v2, all errors route to v1
T=150s  Analysis queries: pod_restart_count > 0 → FAILS
T=180s  Argo Rollouts: Analysis failed → ABORT
Result: Traffic reverted to 100% v1, v2 pods gone

**User impact: Minimal (was only 5% traffic)**
**Recovery time:** to be measured during a live drill.
```

### Q8: How do you test rollback?

I created a **v2-bad** version that:
- Returns ERROR_RATE=0.5 (50% of requests fail)
- Simulates high latency: LATENCY_MS=500
- Triggers broken readiness probe: FAIL_READY=true

Deployment workflow:
```
1. make deploy-v1        # v1 stable, 100% traffic
2. make deploy-v2-bad    # v2-bad canary, 0% traffic
3. make watch-rollout    # Watch automatic progression

   Expected:
   - Shift to 5% canary
   - Prometheus detects errors (error_rate = 50%)
   - Analysis fails (threshold 0.5% < 50%)
   - Argo Rollouts ABORTS
   - Traffic reverts to 100% v1

   No manual intervention needed—completely automatic.
```

### Q9: How does this integrate with existing CI/CD?

Argo CD watches Git repo:
```
Developer → Push code → Build image → Push to ECR
                                            ↓
                                    Update Helm values
                                    (image.tag=new-tag)
                                            ↓
                                    Commit to Git
                                            ↓
                                    Argo CD detects change
                                            ↓
                                    Helm render → kubectl apply
                                            ↓
                                    Argo Rollouts CRD created
                                            ↓
                                    Rollouts controller takes over
                                            ↓
                                    Progressive delivery (canary/blue-green)
```

**No manual kubectl** needed—everything tracked in Git (audit trail).

### Q10: What are the limitations?

1. **Requires Service Mesh (Istio)** - Adds complexity and potential latency overhead, which must be measured
2. **Database migrations** - Must be backwards compatible with both versions
3. **Stateful applications** - Can't easily run v1 and v2 simultaneously
4. **Double resource cost** - Blue-green needs 2x resources
5. **Complex failure analysis** - Must define good metrics upfront
6. **Learning curve** - Argo Rollouts, Istio, Prometheus all new tech

---

## How to Answer Behavioral Questions

### "Tell me about a time you improved deployment safety"

> "I designed a progressive-delivery lab to demonstrate risk reduction through preview and canary services, with health and metric gates. I verified the local app and manifest configurations. My next validation step is measuring availability, failed-analysis behavior and recovery time in a real cluster."

### "Describe a complex system you designed"

> "This project ties together multiple distributed systems:
> 1. **Kubernetes** orchestrates pods and resources
> 2. **Argo Rollouts** manages deployment strategy (blue-green, canary)
> 3. **Istio** controls traffic routing with dynamic weights
> 4. **Prometheus** collects metrics at real-time
> 5. **Argo CD** manages GitOps deployments
> 6. **Grafana/Kiali/Jaeger** provide observability
>
> The complexity: making these systems coordinate seamlessly so a deployment decision (promote to 50% traffic) automatically updates Istio weights and Prometheus queries determine if we can proceed. Each failure mode needs separate validation of the controller response."

### "How do you handle production incidents?"

> "This platform is designed to prevent incidents:
>
> 1. **Prevention:** Every deployment goes through canary gates—errors detected with 5% of traffic, not 100%
> 2. **Quick detection:** Check whether the configured Prometheus intervals detect error spikes during a live drill
> 3. **Automatic mitigation:** Argo Rollouts aborts and reverts to stable version automatically
> 4. **Availability:** Measure traffic disruption and error rates during a deliberately failing release
>
> If an incident does happen, logs, metrics, and traces are available via Prometheus/Grafana/Jaeger for instant RCA."

---

## What This Project Proves

✅ **System design:** Understand how multiple components integrate
✅ **SRE mindset:** Reliability > features (health checks, PDB, limits)
✅ **DevOps tools:** Kubernetes, Helm, Argo CD/Rollouts, Istio
✅ **Observability:** Prometheus, Grafana, Kiali, Jaeger
✅ **Automation:** Eliminate manual deployments, reduce toil
✅ **Security design:** RBAC, mTLS and network-policy considerations
✅ **Communication:** Can explain complex system concisely

Use the validation record to support the claims you make in interviews.
