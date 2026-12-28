# Project verification record

This is a progressive-delivery lab and a set of deployment patterns. The source, chart, example manifests and documentation are present. The local validation gate checks the bundled app, Helm, Kustomize, YAML, JSON and shell scripts. Runtime cluster behavior must be recorded separately.

## Verified locally — December 23, 2026

- Two demo application tests passed: health and metrics, HTTP 500 injection and failed readiness. A separate local HTTP smoke run returned 200 for `/`, readiness and metrics.
- `bash scripts/validate.sh` passed seven Helm lint/templates, five Kustomize renders, 40 raw/rendered YAML parses, dashboard JSON, Bash syntax and ShellCheck.
- In a separate local schema check, 11 Rollout, Experiment and AnalysisTemplate resources passed the upstream Argo Rollouts release-1.6 CRD schemas.
- Docker Desktop WSL integration became available and the dedicated Minikube profile ran Argo Rollouts v1.11.0. The bundled images, v2-good manual promotion, v2-bad manual abort and healthy restoration were verified with Service HTTP probes and actual controller output. See [the runtime evidence](docs/evidence/README.md).

## Local mesh verification — December 26, 2026

- `bash scripts/validate.sh` passed eight Helm configurations, five Kustomize renders, 42 raw/rendered YAML files, ShellCheck, dashboard JSON and two demo tests.
- The [Istio evidence](docs/evidence/istio/README.md) records the failed AnalysisRun, automatic traffic restoration and stable response probes.

## Runtime verification backlog

- Repeat the experiment with the full staged strategy and validate a healthy candidate through every analysis step.
- Configure a real registry, namespace, ingress host, monitoring address and any required Secrets. The standalone nginx canary/Experiment examples also require an instrumented image and suitable metric queries.
- Measure active and preview availability, then execute a complete blue-green promotion.
- Measure continuous availability and latency during healthy promotion and failing-candidate recovery before claiming a zero-downtime outcome.
- Collect continuous traffic and measured availability or latency evidence for a complete mesh-backed experiment. No production or EKS deployment is claimed.

See [README](README.md) for local checks and architecture.
