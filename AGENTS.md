# Repository guidance

This lab contains a self-contained Python HTTP demo with failure-injection controls, a Helm chart for Argo Rollouts blue-green/canary, Istio routing templates, Argo CD Application examples, Prometheus/Grafana configuration, and operational scripts. GitHub Actions performs static validation and local app tests; the basic local canary promotion, abort and restoration were verified on Minikube. The local Istio experiment verified analysis-driven traffic recovery. Production runtime remains unverified.

- Never commit real credentials, registry tokens, kubeconfigs or generated Secret values. The AWS/ECR account and ingress hosts are examples requiring operator configuration.
- Do not deploy, push images, promote, abort, roll back or delete cluster resources unless explicitly authorized for the chosen lab context.
- Preserve blue-green and canary service selectors; Argo Rollouts manages the ReplicaSet hash selector. Render both strategies and check each route/template reference after changes.
- Keep failure injection opt-in at runtime, and distinguish app tests, static rendering, and actual cluster evidence in reports.
- `bash scripts/validate.sh` is the static gate (Helm, Kustomize, Python/PyYAML, ShellCheck, dashboard JSON and local demo tests). Run it before commits. Do not claim a skipped tool passed.
- All demo Docker builds use the repository's `app/` context. Alternate pipelines and raw examples are illustrative and need environment-specific configuration.
