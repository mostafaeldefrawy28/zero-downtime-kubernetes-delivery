#!/bin/bash
# run-smoke-tests.sh - Run smoke tests against the deployed service

set -e

NAMESPACE="${1:-rollout-demo}"
SERVICE_NAME="${2:-rollout-app-stable}"

echo "=========================================="
echo "Running Smoke Tests"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo "Service: $SERVICE_NAME"
echo ""

# Check if service exists
if ! kubectl get svc "$SERVICE_NAME" -n "$NAMESPACE" > /dev/null 2>&1; then
    echo "✗ Service not found: $SERVICE_NAME in namespace $NAMESPACE"
    exit 1
fi

SERVICE_URL="http://$SERVICE_NAME.$NAMESPACE.svc.cluster.local:8080"

echo "Testing endpoint: $SERVICE_URL"
echo ""

# Run tests
echo "[1/5] Testing service availability..."
if kubectl run -it --rm --image=curlimages/curl:8.12.1 --restart=Never \
    -- curl -f "$SERVICE_URL/" > /dev/null 2>&1; then
    echo "✓ Service is available"
else
    echo "✗ Service is NOT available"
    exit 1
fi

echo "[2/5] Testing readiness probe..."
if kubectl run -it --rm --image=curlimages/curl:8.12.1 --restart=Never \
    -- curl -f "$SERVICE_URL/actuator/health/readiness" 2>&1 | grep -q "UP"; then
    echo "✓ Readiness probe is passing"
else
    echo "✗ Readiness probe is failing"
    exit 1
fi

echo "[3/5] Testing liveness probe..."
if kubectl run -it --rm --image=curlimages/curl:8.12.1 --restart=Never \
    -- curl -f "$SERVICE_URL/actuator/health/liveness" 2>&1 | grep -q "UP"; then
    echo "✓ Liveness probe is passing"
else
    echo "✗ Liveness probe is failing"
    exit 1
fi

echo "[4/5] Testing Prometheus metrics..."
if kubectl run -it --rm --image=curlimages/curl:8.12.1 --restart=Never \
    -- curl -f "$SERVICE_URL/actuator/prometheus" 2>&1 | grep -q "platform_app_requests_total"; then
    echo "✓ Prometheus metrics are available"
else
    echo "✗ Prometheus metrics are NOT available"
    exit 1
fi

echo "[5/5] Testing version endpoint..."
VERSION=$(kubectl run -it --rm --image=curlimages/curl:8.12.1 --restart=Never \
    -- curl -s "$SERVICE_URL/" 2>&1 | grep -o '"version":[[:space:]]*"[^"]*"' | cut -d'"' -f4 || echo "")
if [ -n "$VERSION" ]; then
    echo "✓ Version endpoint responding: $VERSION"
else
    echo "✗ Version endpoint not responding"
    exit 1
fi

echo ""
echo "=========================================="
echo "✓ All smoke tests passed!"
echo "=========================================="
