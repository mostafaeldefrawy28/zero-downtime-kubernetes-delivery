# Blue-Green Deployment Strategy

## What is Blue-Green?

Blue-Green deployment is a strategy where you:
1. Keep the **Blue version** (current, stable, v1) running and receiving traffic
2. Deploy the **Green version** (new, v2) in parallel with zero traffic
3. Run health checks and smoke tests on Green
4. Cut traffic from Blue → Green **instantly** (one atomic switch)
5. Keep Blue pods alive for fast rollback if needed

## Advantages
- ✅ Instant switchover (no gradual traffic shift)
- ✅ Easy rollback (just revert traffic to Blue)
- ✅ Full testing before promotion
- ✅ No "mixed version" state during deployment

## Disadvantages
- ❌ Need double the resources (both versions running)
- ❌ Not suitable for gradual canary testing
- ❌ Database migrations must be backwards compatible
- ❌ Not ideal for testing with real production traffic percentage

## How It Works in This Project

### Argo Rollout CRD

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: rollout-app
spec:
  replicas: 2
  strategy:
    blueGreen:
      activeService: rollout-app-stable      # Blue - receives traffic
      previewService: rollout-app-preview    # Green - no traffic
      autoPromotionEnabled: false            # Manual review required
      prePromotionAnalysis:                  # Smoke tests before promotion
        templates:
        - name: smoke-tests
      postPromotionAnalysis:                 # Verification after promotion
        templates:
        - name: smoke-tests
```

### Services

**Stable Service (Blue)** - Always points to active version
```yaml
apiVersion: v1
kind: Service
metadata:
  name: rollout-app-stable
spec:
  selector:
    app: platform-app
    rollout-version: stable    # Points to active pods
  ports:
  - port: 8080
```

**Preview Service (Green)** - Points to preview version
```yaml
apiVersion: v1
kind: Service
metadata:
  name: rollout-app-preview
spec:
  selector:
    app: platform-app
    rollout-version: preview   # Points to new version (no traffic yet)
  ports:
  - port: 8080
```

### Istio VirtualService

Routes all ingress traffic to the active service:
```yaml
apiVersion: networking.istio.io/v1beta1
kind: VirtualService
metadata:
  name: rollout-app
spec:
  hosts:
  - rollout-app.example.com
  gateways:
  - istio-system/platform-gateway
  http:
  - route:
    - destination:
        host: rollout-app-stable.rollout-demo.svc.cluster.local
        port:
          number: 8080
      weight: 100                 # All traffic to stable
```

## Deployment Workflow

### 1. **Deploy v1 (Initial State)**

```bash
make deploy-v1
```

What happens:
- Argo Rollout created with 2 stable replicas (v1)
- Stable service selector: `rollout-version: stable`
- All traffic routed to stable service
- Preview service exists but has no pods

### 2. **Deploy v2 to Preview**

```bash
make deploy-v2-good
```

Helm updates the Rollout:
- **Step 1:** Create 1 preview pod (v2)
- Preview service selector: `rollout-version: preview`
- Stable pods remain (still 100% traffic)
- Green pod is **completely isolated**, zero traffic

### 3. **Run Smoke Tests**

```bash
make smoke-test
```

Tests run against the preview service:
```bash
curl http://rollout-app-preview:8080/actuator/health/readiness
curl http://rollout-app-preview:8080/
```

If tests pass: ready to promote
If tests fail: can abort and stay on v1

### 4. **Promote Preview → Stable (Cut Traffic)**

```bash
make promote
```

Argo Rollouts performs:
```
1. Pre-promotion Analysis: Run smoke-tests again
2. Switch: Update stable service selector
   OLD: selector: {rollout-version: stable}    → points to v1 pods
   NEW: selector: {rollout-version: stable}    → points to v2 pods
3. Terminate old v1 pods
4. Post-promotion Analysis: Run smoke-tests on new stable
```

**Traffic immediately switches:**
```
Before: 100% v1 → After: 100% v2 (atomic, no gradual shift)
```

### 5. **Verify & Cleanup**

```bash
make watch-rollout
kubectl get rollout -n rollout-demo -o wide
```

After verification:
- Old v1 pods are scaled down
- v2 is now the new "stable"
- Next update will use v2 as baseline, v3 as preview

## Database Migration Compatibility

Blue-Green requires database schema compatibility:

### ✅ Safe Migrations
```sql
-- v1 to v2: ADD column with default
ALTER TABLE users ADD COLUMN email VARCHAR(255) DEFAULT '';

-- v2 to v3: REMOVE old column
ALTER TABLE users DROP COLUMN legacy_field;
```

### ❌ Unsafe Migrations
```sql
-- RENAME not safe if v1 still needs old column name
ALTER TABLE users RENAME COLUMN old_name TO new_name;

-- CONSTRAINT change might break v1
ALTER TABLE users ADD CONSTRAINT unique_email UNIQUE(email);
```

## Rollback Procedure

### Automatic Rollback (Analysis Fails)

If post-promotion analysis fails:
```
Argo Rollouts detects errors → aborts promotion
Reverts: v2 pods deleted, v1 pods stay active
Result: 100% v1 traffic immediately restored
```

### Manual Rollback (if already promoted)

```bash
kubectl rollout undo rollout/rollout-app -n rollout-demo --to-revision=1
```

Argo Rollouts:
1. Recreates old v1 replica set
2. Scales up v1 pods (2 replicas)
3. Updates stable service selector back to v1
4. Scales down v2 pods

**Time:** ~30 seconds from command to full rollback

## Monitoring Blue-Green Deployment

### Kubectl Status

```bash
kubectl get rollout -n rollout-demo -o wide
```

Output:
```
NAME          STRATEGY      STEP  DESIRED  CURRENT  UP-TO-DATE  AVAILABLE
rollout-app   BlueGreen     -     2        2        2           2
```

### Argo Rollouts Dashboard

```bash
kubectl argo rollouts dashboard
```

Shows:
- Current version (Blue)
- Preview version (Green) and pod count
- Analysis run status
- Promotion history

### Grafana Metrics

Dashboard shows:
- Traffic: 100% to v1 (stable)
- Error rate: baseline
- Latency: baseline
- Pod count: stable (2) + preview (1)

## Prometheus Queries for Blue-Green

```promql
# Traffic by version
sum(rate(platform_app_requests_total[5m])) by (version)

# Error rate by version
sum(rate(istio_requests_total{response_code=~"5.."}[5m])) by (destination_service_name)

# Pod count by version
count(kube_pod_status_phase{phase="Running"}) by (label_version)
```

## Best Practices

1. **Always use pre/post promotion analysis** - Run smoke tests before and after
2. **Keep blue version alive** - Quick rollback if needed (5-10 min soak)
3. **Test against preview** - Full validation before cutting traffic
4. **Monitor immediately after** - Watch Grafana/Kiali for issues
5. **Plan for double resources** - Need both versions running
6. **Schema changes carefully** - Ensure backwards compatibility
7. **Document rollback procedure** - Practice manual rollback beforehand

## When to Use Blue-Green

✅ Good for:
- Stateless applications
- Quick, confident deployments
- High-availability systems requiring instant rollback
- Applications with backwards-compatible database
- Testing complete version before production traffic

❌ Not good for:
- Applications with tight resource constraints (need 2x resources)
- Gradual canary testing with real traffic percentages
- Database schema changes requiring migration steps
- When you need to test with 5%, 20%, 50% real traffic first

## See Also

- [Canary Deployment](canary.md) - For gradual traffic shifting
- [Argo Rollouts Docs](argo-rollouts.md) - CRD specifications
- [Automated Rollback](automated-rollback.md) - How rollback works
