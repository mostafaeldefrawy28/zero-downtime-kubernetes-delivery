# Project verification record

This is a progressive-delivery lab and a set of deployment patterns. The source, chart, example manifests and documentation are present. The local validation gate checks the bundled app, Helm, Kustomize, YAML, JSON and shell scripts. Runtime cluster behavior must be recorded separately.

## Verified locally — December 23, 2026

- Two demo application tests passed: health and metrics, HTTP 500 injection and failed readiness. A separate local HTTP smoke run returned 200 for `/`, readiness and metrics.
- `bash scripts/validate.sh` passed six Helm lint/templates, five Kustomize renders, 38 raw/rendered YAML parses, dashboard JSON, Bash syntax and ShellCheck.
- In a separate local schema check, 11 Rollout, Experiment and AnalysisTemplate resources passed the upstream Argo Rollouts release-1.6 CRD schemas.
- Docker Desktop WSL integration and an active kubectl context were unavailable. Live cluster tests remain pending.

## Runtime verification backlog

- Build/load the demo images and install Argo Rollouts, Istio, ingress and the monitoring stack in an isolated cluster.
- Configure a real registry, namespace, ingress host, monitoring address and any required Secrets. The standalone nginx canary/Experiment examples also require an instrumented image and suitable metric queries.
- Measure active and preview availability, then execute a complete blue-green promotion.
- Generate traffic against the canary, verify mesh metrics/AnalysisRuns and exercise a deliberately failing candidate before claiming automated rollback or zero downtime.
- Collect actual, redacted screenshots/logs and measured availability or latency. No production or EKS deployment is claimed.

See [README](README.md) for local checks and architecture.
