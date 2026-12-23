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

## Runtime deployment prerequisites — not yet exercised

To run a real rollout, configure an isolated kind/minikube or other authorized Kubernetes cluster with Argo Rollouts, Istio (including its ingress gateway), Argo CD if using GitOps, and Prometheus with the required mesh metrics and CRDs. Configure the actual image registry/namespace, ingress hostname, Prometheus address and any registry pull Secrets. Provide a `grafana-admin` Secret externally when using the Grafana example. The default AWS account and example domain are placeholders.

The bundled app can be built with `IMAGE_REGISTRY= bash scripts/build-image.sh v1` and similarly for `v2-good` and `v2-bad`. For a local cluster, load the tagged images and override `image.registry` with an empty string, or use a registry reachable from the cluster. Choose a strategy and keep it consistent during an experiment. The ECR push and deployment helpers are examples to run only after approval and configuration. The historical Jenkins and GitLab pipeline designs in `ci/` target the previous companion Spring Boot app and require adaptation to the bundled service. Do not treat an example `latest` or `v1` tag as release evidence.

## Status and evidence

GitHub Actions runs local application tests, Helm lint/template across six configurations, Kustomize builds, ShellCheck, raw/rendered YAML and dashboard JSON checks. See [verification status](PROJECT-CHECKLIST.md) for local evidence. No end-to-end rollout, live metrics-based rollback, zero-downtime outcome, EKS deployment or measured reliability improvement has been demonstrated in this validation. The title expresses the lab's design goal.

## Guides

- [Architecture](docs/architecture.md)
- [Blue-green](docs/blue-green.md) and [canary](docs/canary.md) strategies
- [Argo Rollouts](docs/argo-rollouts.md) and [Istio](docs/istio-traffic-splitting.md)
- [Automated rollback](docs/automated-rollback.md) and [failed-release simulation](docs/failed-release-simulation.md)
- [Troubleshooting](docs/troubleshooting.md)
- [CV draft](CV-BULLETS.md)
