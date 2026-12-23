# Troubleshooting Guide

## Quick Diagnosis

```bash
# 1. Check Argo Rollouts is installed
kubectl get deployment -n argo-rollouts

# 2. Check application namespace exists
kubectl get ns rollout-demo

# 3. Check Rollout status
kubectl get rollout -n rollout-demo -o wide

# 4. Check pods are running
kubectl get pods -n rollout-demo -o wide

# 5. Check services exist
kubectl get svc -n rollout-demo
```

---

## Problem: Rollout Stuck in "Progressing"

### Symptoms
```bash
kubectl get rollout -n rollout-demo
NAME          STRATEGY    STATUS      STEP  DESIRED  CURRENT
rollout-app   BlueGreen   Progressing  -     2        1
```

Pod not reaching ready state.

### Diagnosis

**Check pod status:**
```bash
kubectl get pods -n rollout-demo -o wide
kubectl describe pod <pod-name> -n rollout-demo
```

Look for:
- `ImagePullBackOff` - Image not found in registry
- `CrashLoopBackOff` - Application crashes on startup
- `Pending` - Insufficient resources or PVC not bound
- `0/1 Ready` - Readiness probe failing

**Check readiness probe:**
```bash
# Manually test readiness probe
kubectl port-forward <pod> 8080:8080 -n rollout-demo
curl -v http://localhost:8080/actuator/health/readiness
```

Expected response: HTTP 200

**Check logs:**
```bash
kubectl logs <pod> -n rollout-demo -f
```

Look for:
- Application startup errors
- Database connection failures
- OutOfMemory exceptions
- Port already in use

### Solutions

**Issue: ImagePullBackOff**
```bash
# Verify image exists
aws ecr describe-images --repository-name <repo>

# Check image pull secret
kubectl get secret -n rollout-demo
kubectl get imagepullsecrets -n rollout-demo

# Re-create if needed
kubectl create secret docker-registry ecr-secret \
  --docker-server=<account>.dkr.ecr.<region>.amazonaws.com \
  --docker-username=AWS \
  --docker-password=$(aws ecr get-login-password) \
  -n rollout-demo
```

**Issue: CrashLoopBackOff**
```bash
# Check exit code and logs
kubectl logs <pod> -n rollout-demo --previous

# Try running pod locally
docker run <image> # Test locally first
```

**Issue: Readiness probe failing**
```bash
# Test probe endpoint directly
kubectl exec <pod> -n rollout-demo -- \
  curl -v http://localhost:8080/actuator/health/readiness

# Add debug logging
kubectl set env deployment/<name> DEBUG=true -n rollout-demo
```

**Issue: Resource exhaustion**
```bash
# Check node resources
kubectl top nodes

# Check pod resource usage
kubectl top pods -n rollout-demo

# Increase resource requests
kubectl set resources deployment <name> \
  --limits=cpu=500m,memory=512Mi \
  -n rollout-demo
```

---

## Problem: Canary Not Receiving Traffic

### Symptoms
```bash
kubectl get vs rollout-app -n rollout-demo -o yaml | grep weight
# Shows: weight: 0 (canary not receiving traffic despite progressing)
```

### Diagnosis

**Check VirtualService weights:**
```bash
kubectl get vs rollout-app -n rollout-demo -o yaml | grep -A 10 "route:"
```

Expected: Weights should show canary % at current step

**Check Services have endpoints:**
```bash
kubectl get endpoints rollout-app-stable -n rollout-demo
kubectl get endpoints rollout-app-canary -n rollout-demo
```

Expected: Should list pod IPs like `10.0.1.5:8080`

**Check pod labels:**
```bash
kubectl get pods -n rollout-demo -L rollout-version
# Canary pods should have label: rollout-version: canary
```

**Check Istio sidecar injection:**
```bash
kubectl get pods -n rollout-demo -o jsonpath='{.items[].spec.containers[].name}'
# Output should include "istio-proxy"
```

### Solutions

**Issue: No endpoints in Service**
```bash
# Check pod labels match service selector
kubectl get pods -n rollout-demo --show-labels

# Service selector should match:
# kubectl get svc rollout-app-canary -n rollout-demo -o yaml | grep selector

# If labels don't match, manually add:
kubectl label pods <pod> rollout-version=canary --overwrite -n rollout-demo
```

**Issue: Istio sidecar not injected**
```bash
# Enable Istio injection for namespace
kubectl label ns rollout-demo istio-injection=enabled --overwrite

# Delete pod to force sidecar injection
kubectl delete pod <pod> -n rollout-demo
```

**Issue: VirtualService weights not updating**
```bash
# Check Argo Rollouts controller logs
kubectl logs -n argo-rollouts -l app=argo-rollouts -f

# Manual VirtualService update (debugging only)
kubectl patch vs rollout-app -n rollout-demo \
  -p '{"spec":{"http":[{"route":[{"destination":{"host":"rollout-app-stable"},"weight":80},{"destination":{"host":"rollout-app-canary"},"weight":20}]}]}}'
```

---

## Problem: Analysis Failing Unexpectedly

### Symptoms
```bash
kubectl describe analysisrun -n rollout-demo
Metric:   error-rate
Status:   Failed
Message:  "Query returned no values"
```

### Diagnosis

**Check analysis template:**
```bash
kubectl get analysistemplate -n rollout-demo
kubectl describe analysistemplate canary-analysis -n rollout-demo
```

**Verify Prometheus is queryable:**
```bash
kubectl port-forward svc/prometheus 9090:9090 -n monitoring
# Open http://localhost:9090/graph
# Test query from analysis template
```

**Check if metrics exist:**
```promql
# In Prometheus UI, test query:
up{job="kubernetes-pods"}
# Should return results if scraping is working
```

**Check ServiceMonitor:**
```bash
kubectl get servicemonitor -n rollout-demo
kubectl describe servicemonitor -n rollout-demo
```

### Solutions

**Issue: Prometheus query returns empty**
```bash
# Check application is exposing metrics
kubectl port-forward <pod> 8080:8080 -n rollout-demo
curl http://localhost:8080/actuator/prometheus

# Check metric names and labels match query
# Example: platform_app_requests_total{...}
```

**Issue: ServiceMonitor not working**
```bash
# Check if Prometheus operator is installed
kubectl get deployment prometheus-operator -n monitoring

# Check ServiceMonitor labels match Prometheus selector
kubectl describe prometheus -n monitoring | grep serviceMonitorSelector
```

**Issue: Query syntax error**
```bash
# Test query in Prometheus UI first
kubectl port-forward svc/prometheus 9090:9090 -n monitoring
# Try query at http://localhost:9090/graph
```

**Tip: Enable query debugging**
```bash
kubectl logs -n argo-rollouts -l app=argo-rollouts | grep analysistemplate
```

---

## Problem: Pod Restarts During Deployment

### Symptoms
```bash
kubectl get pods -n rollout-demo
NAME                     RESTARTS   AGE
platform-app-xyz1        3          5m
platform-app-xyz2        0          2m
```

### Diagnosis

**Check restart reason:**
```bash
kubectl describe pod <pod> -n rollout-demo | grep -A 5 "Last State"
```

Look for:
- `OOMKilled` - Out of memory
- `Error` - Non-zero exit code
- `Completed` - Process exited normally (shouldn't happen)

**Check logs from previous run:**
```bash
kubectl logs <pod> -n rollout-demo --previous
```

### Solutions

**Issue: OOMKilled**
```bash
# Check memory usage
kubectl top pod <pod> -n rollout-demo

# Increase memory limit
kubectl set resources pod <pod> --limits=memory=512Mi -n rollout-demo

# Or edit Helm values
helm upgrade rollout-app ./helm/rollout-app \
  --set resources.limits.memory=512Mi \
  -n rollout-demo
```

**Issue: Liveness probe failing**
```bash
# Test liveness probe endpoint
kubectl exec <pod> -n rollout-demo -- \
  curl http://localhost:8080/actuator/health/liveness

# If returning 503, check application logs
kubectl logs <pod> -n rollout-demo
```

**Issue: Application deadlock**
```bash
# Check if process is responsive
kubectl exec <pod> -n rollout-demo -- ps aux

# Force kill if stuck
kubectl delete pod <pod> -n rollout-demo --force
```

---

## Problem: Rollback Not Working

### Symptoms
```bash
kubectl argo rollouts rollback rollout-app -n rollout-demo
# Returns: "no revisions to rollback to"
```

### Diagnosis

**Check rollout history:**
```bash
kubectl rollout history rollout/rollout-app -n rollout-demo
```

**Check ReplicaSet status:**
```bash
kubectl get rs -n rollout-demo -o wide
```

### Solutions

**Issue: Old ReplicaSet deleted**
```bash
# Cannot rollback if old RS deleted
# Manual recovery: re-deploy old version
make deploy-v1
```

**Issue: Only one revision exists**
```bash
# First deployment has no "previous"
# Deploy again, then rollback will work
```

---

## Problem: Argo CD Not Syncing

### Symptoms
```bash
kubectl get application -n argocd
NAME        SYNC STATUS  HEALTH
app-rollout OutOfSync    Unknown
```

### Diagnosis

**Check Argo CD logs:**
```bash
kubectl logs -n argocd deployment/argocd-server -f
```

**Check Application status:**
```bash
kubectl describe application app-rollout -n argocd
```

### Solutions

**Issue: Git repository not accessible**
```bash
# Verify SSH/HTTPS credentials
kubectl get secret repo-creds -n argocd -o yaml

# Or re-add repository
argocd repo add https://github.com/user/repo --username user --password token
```

**Issue: Helm rendering failed**
```bash
# Test Helm locally
helm template rollout-app ./helm/rollout-app -n rollout-demo

# Check values files exist
ls helm/rollout-app/values*.yaml
```

**Issue: Manual sync failed**
```bash
# Argo CD can't apply manifests, likely RBAC issue
kubectl auth can-i create deployments --as=system:serviceaccount:argocd:argocd-application-controller

# Check ServiceAccount RBAC
kubectl get clusterrole argocd-application-controller -o yaml
```

---

## Problem: High Latency or Timeout

### Symptoms
```
curl http://service:8080/
# Hangs for 30+ seconds
```

### Diagnosis

**Check network policies:**
```bash
kubectl get networkpolicy -n rollout-demo
kubectl describe networkpolicy <name> -n rollout-demo
```

**Check service mesh latency:**
```bash
# Bypass Istio
kubectl exec <pod> -n rollout-demo -- curl http://localhost:8080

# vs with Istio
kubectl exec <pod> -n rollout-demo -- curl http://rollout-app-stable:8080
```

**Check Envoy proxy:**
```bash
kubectl exec <pod> -c istio-proxy -n rollout-demo -- \
  curl http://localhost:15000/stats | grep latency
```

### Solutions

**Issue: Network policy too restrictive**
```bash
# Temporarily remove
kubectl delete networkpolicy -n rollout-demo --all

# Verify connectivity improves
# Then refine policy
```

**Issue: Istio sidecar slow**
```bash
# Check Envoy logs
kubectl logs <pod> -c istio-proxy -n rollout-demo

# Consider reducing Prometheus scrape frequency
```

---

## Problem: Metrics Not Appearing in Prometheus

### Symptoms
```bash
# In Prometheus UI: No data points for metric
rate(platform_app_requests_total[5m])
# No data
```

### Diagnosis

**Check application metrics endpoint:**
```bash
kubectl port-forward <pod> 8080:8080 -n rollout-demo
curl http://localhost:8080/actuator/prometheus | head -20
```

**Check ServiceMonitor configuration:**
```bash
kubectl get servicemonitor -n rollout-demo -o yaml
```

**Check Prometheus targets:**
```bash
kubectl port-forward svc/prometheus 9090:9090 -n monitoring
# Navigate to http://localhost:9090/targets
# Look for "Down" status
```

### Solutions

**Issue: Application not exposing metrics**
```bash
# Check demo health and metrics endpoints
# In application.yaml:
# management.endpoints.web.exposure.include=health,prometheus

# Restart pod to pick up config change
kubectl delete pod <pod> -n rollout-demo
```

**Issue: ServiceMonitor label selector wrong**
```bash
# Check Prometheus serviceMonitorSelector
kubectl get prometheus -n monitoring -o yaml | grep serviceMonitor

# Update ServiceMonitor labels to match
kubectl label servicemonitor <name> <key>=<value> -n rollout-demo
```

---

## Problem: Git Repo Out of Sync with Cluster

### Symptoms
```bash
kubectl get all -n rollout-demo
# Shows resources not defined in Git
```

### Diagnosis

**Check Argo CD sync**
```bash
argocd app get app-rollout
# Shows OutOfSync
```

### Solutions

**Force sync:**
```bash
argocd app sync app-rollout
# or
kubectl annotate application app-rollout -n argocd argocd.argoproj.io/compare-result="..." --overwrite
```

**Manual cleanup:**
```bash
kubectl delete -n rollout-demo --all
# Will trigger Argo CD to re-sync from Git
```

---

## Useful Debug Commands

```bash
# Watch rollout in real-time
kubectl get rollout -n rollout-demo -w

# Get detailed rollout status
kubectl argo rollouts get rollout-app -n rollout-demo

# Check events in namespace
kubectl get events -n rollout-demo --sort-by='.lastTimestamp'

# Check for stuck processes
kubectl exec <pod> -n rollout-demo -- ps aux

# Monitor pod resource usage
kubectl top pods -n rollout-demo

# Check disk usage
kubectl exec <pod> -n rollout-demo -- df -h

# Monitor network traffic
kubectl exec <pod> -n rollout-demo -- netstat -tlnp

# Check DNS resolution
kubectl exec <pod> -n rollout-demo -- nslookup rollout-app-stable

# Trace a request (Jaeger)
kubectl port-forward svc/jaeger 16686:16686 -n monitoring
# Visit http://localhost:16686
```

---

## When All Else Fails

```bash
# 1. Restart namespace
kubectl delete ns rollout-demo
kubectl create ns rollout-demo
kubectl label ns rollout-demo istio-injection=enabled

# 2. Re-deploy from scratch
make cleanup
make deploy-v1

# 3. Check controller logs
kubectl logs -n argo-rollouts -l app=argo-rollouts -f
kubectl logs -n istio-system -l app=istiod -f

# 4. Check API server
kubectl get events -n default --sort-by='.lastTimestamp'

# 5. Contact support with:
kubectl cluster-info
kubectl get nodes -o wide
kubectl get pods -A | grep -E 'argo|istio'
```

---

## Getting Help

1. **Argo Rollouts Docs:** https://argo-rollouts.readthedocs.io/
2. **Istio Docs:** https://istio.io/latest/docs/
3. **Kubernetes Docs:** https://kubernetes.io/docs/
4. **Community Slack:** Argo Project, Istio, CNCF communities
