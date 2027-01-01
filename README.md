# Zero-Downtime Kubernetes Delivery

[![CI](https://github.com/mostafaeldefrawy28/zero-downtime-kubernetes-delivery/actions/workflows/ci.yml/badge.svg)](https://github.com/mostafaeldefrawy28/zero-downtime-kubernetes-delivery/actions/workflows/ci.yml)

A progressive-delivery portfolio lab for Kubernetes. It models blue-green releases, weighted canary releases, metric-based promotion and rollback with Argo Rollouts, Istio, Argo CD and Prometheus/Grafana. It includes a portable demo service with controlled failure injection.

## Architecture

```mermaid
flowchart TD
    Git[GitHub repository] --> CI[Static validation + app tests]
    Git --> CD[Argo CD - configured cluster]
    CD --> Helm[Helm release]
    Helm --> Rollouts[Argo Rollouts controller]
    Rollouts --> Blue[Blue-green: active / preview]
    Rollouts --> Canary[Canary: stable / candidate]
    Gateway[Istio gateway] --> Routing[VirtualService]
    Routing --> Blue
    Routing --> Canary
    Blue --> Metrics[Health and metrics]
    Canary --> Metrics
    Metrics --> Prometheus[Prometheus]
    Prometheus --> Analysis[AnalysisTemplate]
    Analysis --> Rollouts
    Prometheus --> Grafana[Grafana comparison dashboard]
```

## Repository layout

- [`app/`](app/) — self-contained Python HTTP demo, Dockerfile and local tests. Based on the companion [EKS project](https://github.com/mostafaeldefrawy28/production-eks-devsecops-platform), with explicit failure controls for this lab.
- [`helm/rollout-app/`](helm/rollout-app/) — blue-green and canary strategies, service links, health probes, Istio routing, AnalysisTemplates and optional ServiceMonitor.
- [`rollouts/`](rollouts/) — standalone illustrative examples. Canary and experiment examples require compatible metrics providers; use the Helm chart for the bundled demo.
- [`gitops/argocd/`](gitops/argocd/) — Argo CD Application examples. Configure controller, Istio control plane, ingress, registry access and monitoring before synchronization.
- [`monitoring/`](monitoring/) — Prometheus rules, Grafana dashboard, optional Kiali and Jaeger notes.
- [`scripts/`](scripts/) — validation and operational helpers.

## Run and verify locally

Requirements: Python 3.12, Helm, kubectl, ShellCheck and PyYAML. The validation command does not contact a cluster or create cloud resources.

```bash
git clone https://github.com/mostafaeldefrawy28/zero-downtime-kubernetes-delivery.git
cd zero-downtime-kubernetes-delivery
python3 -m venv .venv
source .venv/bin/activate
python -m pip install PyYAML==6.0.3
bash scripts/validate.sh
```

Run just the demo application locally (no Docker or Kubernetes needed):

```bash
cd app
python3 -m unittest -v
python3 app.py
```

In a second terminal:

```bash
curl -fsS http://localhost:8080/
curl -fsS http://localhost:8080/actuator/health/readiness
curl -fsS http://localhost:8080/actuator/prometheus
```

The `ERROR_RATE`, `LATENCY_MS`, `FAIL_HEALTHCHECK` and `FAIL_READY` variables simulate a bad release. Read the [app guide](app/README.md) for details. Local tests check successful health/metrics responses, an injected HTTP 500 and a failed readiness probe.

## Progressive delivery configuration

The default Helm canary weights are 5%, 20%, 50% and 100%, with metric checks between steps. Blue-green uses an active and preview Service and smoke-test analysis. The controller is expected to manage Service selectors and canary weights. Prometheus and Istio metrics must be available for the analysis queries to evaluate; empty or failing measurements should prevent successful promotion.

Preview the rendered configuration without a cluster:

```bash
helm lint helm/rollout-app -f helm/rollout-app/values-bluegreen.yaml
helm template rollout-app helm/rollout-app -f helm/rollout-app/values-bluegreen.yaml --namespace rollout-demo
helm template rollout-app helm/rollout-app -f helm/rollout-app/values-canary.yaml --namespace rollout-demo
kubectl kustomize rollouts/canary
```

## Mesh-backed runtime deployment prerequisites

To run a real rollout, configure an isolated kind/minikube or other authorized Kubernetes cluster with Argo Rollouts, Istio (including its ingress gateway), Argo CD if using GitOps, and Prometheus with the required mesh metrics and CRDs. Configure the actual image registry/namespace, ingress hostname, Prometheus address and any registry pull Secrets. Provide a `grafana-admin` Secret externally when using the Grafana example. The default AWS account and example domain are placeholders.

The bundled app can be built with `IMAGE_REGISTRY= bash scripts/build-image.sh v1` and similarly for `v2-good` and `v2-bad`. For a local cluster, load the tagged images and override `image.registry` with an empty string, or use a registry reachable from the cluster. Choose a strategy and keep it consistent during an experiment. The ECR push and deployment helpers are examples to run only after approval and configuration. The historical Jenkins and GitLab pipeline designs in `ci/` target the previous companion Spring Boot app and require adaptation to the bundled service. Do not treat an example `latest` or `v1` tag as release evidence.

## Status and evidence

GitHub Actions runs local application tests, Helm lint/template across eight configurations (including the basic local canary), Kustomize builds, ShellCheck, raw/rendered YAML and dashboard JSON checks. See [verification status](PROJECT-CHECKLIST.md) for the validation record.

### Verified local canary — December 23, 2026

A dedicated Minikube v1.38.1 cluster (Kubernetes v1.35.1) ran Argo Rollouts v1.11.0 and the bundled app using the [local canary values](helm/rollout-app/values-local-canary.yaml). We promoted a healthy candidate at a 50% replica-weight pause, observed an intentionally failing candidate return HTTP 500 while its stable Service returned HTTP 200, manually aborted the failing revision, and restored the previous healthy version.

| Check | Observed result |
|---|---|
| v1 → v2-good | Paused at 50%, canary and stable HTTP 200, manual promotion to Healthy |
| v2-good → v2-bad | Bad canary HTTP 500, stable v2-good HTTP 200 |
| Abort and restore | RolloutAborted, stable HTTP 200, then Healthy with two stable replicas |

![Actual Argo Rollouts dashboard after restoring v2-good](docs/evidence/argo-rollout-restored.png)

See the [reproduction guide](docs/evidence/README.md) and [captured CLI output](docs/evidence/manual-canary-rollout.txt) for the actual commands and states. This demonstrates manual basic-canary promotion and recovery. The separate [Istio experiment](docs/evidence/istio/README.md) verified automated traffic recovery on a local cluster. Continuous availability and EKS deployment require separate evidence.

### Istio analysis-driven rollback — December 26, 2026

In the [local mesh experiment](docs/evidence/istio/README.md), the ingress gateway routed requests to both versions at a configured 50/50 split. The injected bad candidate returned HTTP 500. Three failed error-rate measurements triggered an Argo Rollouts abort, and the VirtualService returned to 100% stable traffic without an operator abort command. All 20 follow-up probes returned HTTP 200 from v1. The controller marked the failed rollout Degraded while serving the original stable ReplicaSet.

### Recovery under continuous load

In a separate manual abort, 28 of 53 requests started between the observed 100/0 route and spec restoration returned HTTP 500 from the bad revision. The last failure started 9.161 seconds after the route observation. The [recovery case study](docs/evidence/k6/README.md#recovery-timeline) includes all 751 requests.

The [December 29 repeat runs](docs/evidence/k6/repeat/README.md) recorded 46 errors at 50% canary weight and 15 at 10%, with 751 requests per run. All 436 requests started after the respective 100/0 observations reached the stable upstream and returned HTTP 200. The original gap remains unexplained.

### Candidate checks before traffic

The [guarded canary lab](docs/evidence/k6/guarded/README.md) checks the candidate at 0% ingress weight and again at 10%. In the initial experiment all 751 gateway requests returned HTTP 200. A follow-up with a candidate that failed on its eleventh request prompted a longer preflight. With the updated checks, Argo aborted before sending traffic to that candidate and all 301 gateway requests succeeded.

## Design decisions & trade-offs

- One self-contained Python HTTP demo supports repeatable version and failure experiments. Its small surface makes rollouts easy to reason about, but it omits the state and migration problems of larger services.
- The Helm chart supports blue-green and canary strategies, allowing the choice between preview validation and gradual exposure. Blue-green needs capacity for a preview revision; canary needs traffic routing and reliable step analysis.
- Istio weighted routing and Argo Rollouts analysis use Prometheus measurements to inform promotion. The extra controllers and metric dependencies increase cluster setup, troubleshooting and policy complexity.
- Failure injection is opt-in, so an operator can intentionally exercise an unhealthy release. Demonstrating rollback requires controlling the experiment and capturing live controller and service behavior.
- Helm renders, Kustomize builds and local tests run in CI without a cluster. They catch configuration and app regressions early, while actual downtime and metrics-based rollback remain runtime questions.

## What I would do next

- Exercise the full staged Istio rollout with a healthy candidate and repeat the failed-candidate analysis under sustained load.
- Repeat the abort comparison with more trials and correlate route updates with Envoy access logs if the gap recurs.
- Adapt the example delivery pipelines to the bundled app and test an immutable image promotion through Argo CD.

## Guides

- [Continuous k6 load during an Istio canary promotion and abort](docs/evidence/k6/README.md)

- [Architecture](docs/architecture.md)
- [Blue-green](docs/blue-green.md) and [canary](docs/canary.md) strategies
- [Argo Rollouts](docs/argo-rollouts.md) and [Istio](docs/istio-traffic-splitting.md)
- [Automated rollback](docs/automated-rollback.md) and [failed-release simulation](docs/failed-release-simulation.md)
- [Troubleshooting](docs/troubleshooting.md)
- [CV draft](CV-BULLETS.md)
