# Portable rollout demo application

This self-contained Python standard-library HTTP service supplies the health, status and Prometheus-style endpoints used by the rollout manifests. It is inspired by the companion [EKS DevSecOps platform](https://github.com/mostafaeldefrawy28/production-eks-devsecops-platform) and includes the failure-injection behavior explicitly for this lab.

- `GET /` and `/api/status`: return release metadata; optionally inject HTTP 500 responses and latency.
- `GET /actuator/health`, `/actuator/health/liveness`, `/actuator/health/readiness`: health probes, independently configurable at runtime.
- `GET /actuator/prometheus`: application request and error counters. Istio provides the separate service-mesh traffic and latency metrics in a configured cluster.

Configuration: `APP_VERSION`, `APP_ENVIRONMENT`, `APP_GREETING`, `ERROR_RATE` (0 to 1), `LATENCY_MS`, `FAIL_HEALTHCHECK`, `FAIL_READY`, and `PORT` (8080 by default). The app does not need an external database or cloud credentials.

```bash
cd app
python3 -m unittest -v
python3 app.py
```

`Dockerfile` builds the same service from this folder; `scripts/build-image.sh` tags it for each example release. The service runs as a non-root user. The API and unit tests are local verification; rollout behavior still requires an actual configured cluster.
