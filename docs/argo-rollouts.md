# Argo Rollouts CRD Reference

## Rollout CRD Anatomy

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: rollout-app
  namespace: rollout-demo
spec:
  replicas: 2  # Desired replica count for stable version

  # Pod selector
  selector:
    matchLabels:
      app: platform-app

  # Pod template (identical to Deployment)
  template:
    metadata:
      labels:
        app: platform-app
        version: v1
    spec:
      containers:
      - name: app
        image: registry/app:v1
        ports:
        - containerPort: 8080
        readinessProbe:
          httpGet:
            path: /actuator/health/readiness
            port: 8080
          initialDelaySeconds: 30
          periodSeconds: 10

  # Deployment strategy
  strategy:
    blueGreen: {...}  # OR
    canary: {...}

status:
  # Current status fields
  phase: Healthy  # Progressing, Paused, Healthy, Degraded, Aborted
  replicas: 2
  updatedReplicas: 2
  readyReplicas: 2
  availableReplicas: 2
  observedGeneration: 5
```

## Blue-Green Strategy

```yaml
strategy:
  blueGreen:
    # Service that receives traffic (active version)
    activeService: rollout-app-stable

    # Service for preview (not receiving traffic)
    previewService: rollout-app-preview

    # Auto-promote preview to active after this time
    # If false, requires manual 'kubectl argo rollouts promote'
    autoPromotionEnabled: false
    autoPromotionSeconds: 600  # 10 minutes

    # Keep old version running for this long after promotion
    # Useful for quick rollback
    scaleDownDelaySeconds: 300  # 5 minutes

    # Analysis to run before traffic switch
    prePromotionAnalysis:
      templates:
      - name: smoke-tests

    # Analysis to run after traffic switch
    postPromotionAnalysis:
      templates:
      - name: smoke-tests
```

## Canary Strategy

```yaml
strategy:
  canary:
    # Service for stable version (receives remaining traffic)
    stableService: rollout-app-stable

    # Service for canary version (receives progressive traffic)
    canaryService: rollout-app-canary

    # Istio integration for traffic management
    trafficRouting:
      istio:
      - name: rollout-app  # VirtualService name
        hosts:
        - rollout-app.example.com

    # Progressive traffic steps
    steps:
    - setWeight: 5
      pause:
        duration: 2m  # Hold at this weight for 2 minutes
      analysis:
        interval: 30s
        threshold: 1  # Number of successful analyses to pass
        templates:
        - name: canary-analysis

    - setWeight: 20
      pause:
        duration: 3m
      analysis:
        interval: 30s
        threshold: 1
        templates:
        - name: canary-analysis

    - setWeight: 50
      pause:
        duration: 3m
      analysis: {...}

    - setWeight: 100
      analysis: {...}

    # Scale down delay after promotion complete
    scaleDownDelaySeconds: 300
```

## Analysis Template CRD

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AnalysisTemplate
metadata:
  name: canary-analysis
spec:
  metrics:
  - name: error-rate
    interval: 30s              # Query every 30s
    initialDelay: 30s          # Wait 30s before first query
    failureLimit: 2            # Fail if result exceeds threshold 2 times
    successCriteria: "result[0] < 0.005"  # < 0.5% errors
    provider:
      prometheus:
        address: http://prometheus:9090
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
          histogram_quantile(0.95, ...)

  - name: smoke-test-job
    provider:
      job:
        spec:
          template:
            spec:
              containers:
              - name: test
                image: curl:latest
                command: ["/bin/sh"]
                args:
                - -c
                - curl -f http://service:8080/health
```

## AnalysisRun CRD (Created per step)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: AnalysisRun
metadata:
  name: rollout-app-001-canary
  namespace: rollout-demo
spec:
  metricsTemplateRef:
    name: canary-analysis
  args:
  - name: service-name
    value: rollout-app-canary

status:
  phase: Successful  # Running, Successful, Failed
  metricResults:
  - name: error-rate
    phase: Successful
    successCriteria: result[0] < 0.005
    lastValue: "0.0021"  # 0.21% error rate (PASS)
    valueType: Gauge

  - name: latency-p95
    phase: Successful
    lastValue: "850"  # 850ms (PASS < 1000ms)

  - name: pod-restart-rate
    phase: Successful
    lastValue: "0"  # No restarts (PASS)
```

## Experiment CRD (A/B Testing)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Experiment
metadata:
  name: rollout-app-exp
spec:
  # Duration of experiment
  duration: 5m

  # Templates for different versions
  templates:
  - name: stable
    replicas: 2
    spec:
      template:
        spec:
          containers:
          - name: app
            image: app:v1

  - name: canary
    replicas: 2
    spec:
      template:
        spec:
          containers:
          - name: app
            image: app:v2

  # Analyses to run
  analyses:
  - name: experiment-analysis
    interval: 30s
    templates:
    - name: canary-analysis
```

## Common kubectl Commands

```bash
# Get rollout status
kubectl get rollout -n rollout-demo
kubectl describe rollout rollout-app -n rollout-demo

# Watch rollout progress
kubectl get rollout -n rollout-demo -w
kubectl argo rollouts get rollout-app -n rollout-demo -w

# Promote (blue-green)
kubectl argo rollouts promote rollout-app -n rollout-demo

# Resume from pause (canary)
kubectl argo rollouts resume rollout-app -n rollout-demo

# Abort deployment
kubectl argo rollouts abort rollout-app -n rollout-demo

# Rollback to previous revision
kubectl rollout undo rollout/rollout-app -n rollout-demo

# View analysis runs
kubectl get analysisrun -n rollout-demo
kubectl describe analysisrun <name> -n rollout-demo

# Check rollout history
kubectl rollout history rollout/rollout-app -n rollout-demo

# Edit rollout
kubectl edit rollout rollout-app -n rollout-demo
```

## Status Phases Explained

| Phase | Meaning | Action |
|-------|---------|--------|
| `Progressing` | Deployment in progress | Monitor, can promote/resume |
| `Paused` | Waiting for manual approval or pause duration | `kubectl argo rollouts resume` |
| `Healthy` | Deployment complete, stable | None (complete) |
| `Degraded` | Health checks failing | Investigate, may auto-rollback |
| `Aborted` | Deployment aborted by analysis | Manual rollback to previous |
| `Unknown` | Unable to determine state | Check Argo Rollouts logs |

## Useful Labels/Selectors

```yaml
# Pods created by Argo Rollouts have labels:
app: platform-app          # Application name
version: v1                # Version
rollout-version: stable    # or: canary, preview
rollouts-pod-hash: xyz123  # Hash for replica set tracking

# Select by strategy
selector:
  matchLabels:
    app: platform-app
    rollout-version: canary  # Only canary pods
```

## Gotchas & Best Practices

1. **Readiness probe is critical** - Must be defined, Argo Rollouts waits for it
2. **Service selectors** - Must use correct labels (rollout-version)
3. **VirtualService must exist** - For Istio integration, create before Rollout
4. **Analysis templates** - Queries must be correct, test with Prometheus UI first
5. **Pod disruption budget** - Recommended to keep minimum 1 pod available
6. **Image pull secrets** - Must exist in namespace before Rollout
7. **Network policies** - May block traffic between services

---

See: https://argo-rollouts.readthedocs.io/
