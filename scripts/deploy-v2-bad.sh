#!/bin/bash
# deploy-v2-bad.sh - Deploy v2-bad with high error rate (for testing rollback)

set -e

NAMESPACE="${1:-rollout-demo}"
APP_NAME="rollout-app"
CHART_PATH="./helm/rollout-app"

echo "=========================================="
echo "Deploying v2-Bad (Failed Release Simulation)"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo ""
echo "⚠️  WARNING: This deployment will have high error rate!"
echo "   Argo Rollouts should automatically detect and rollback."
echo ""

# Check if namespace exists
if ! kubectl get namespace "$NAMESPACE" > /dev/null 2>&1; then
    echo "✗ Namespace not found: $NAMESPACE"
    echo "  Deploy v1 first: make deploy-v1"
    exit 1
fi

# Deploy v2-bad with ERROR_RATE set high
echo "Deploying v2-bad via Helm (ERROR_RATE=0.5)..."
helm upgrade --install "$APP_NAME" "$CHART_PATH" \
    -n "$NAMESPACE" \
    -f "$CHART_PATH/values.yaml" \
    -f "$CHART_PATH/values-canary.yaml" \
    --set image.tag=v2-bad \
    --set app.version=v2-bad \
    --set app.errorRate=0.5 \
    --set app.latencyMs=500 \
    --set app.failReady=false \
    --wait

echo ""
echo "✓ v2-bad deployment complete!"
echo ""
echo "What happens next:"
echo "  1. Canary starts with 5% traffic to v2-bad"
echo "  2. Prometheus scrapes metrics and detects errors"
echo "  3. Argo Rollouts analysis fails (error rate > threshold)"
echo "  4. Rollout is ABORTED automatically"
echo "  5. Traffic reverts to v1"
echo "  6. Verify availability during the drill; downtime is a runtime measurement"
echo ""
echo "Watch the rollout:"
echo "  make watch-rollout"
echo ""
echo "Check pod logs for errors:"
echo "  kubectl logs -n $NAMESPACE -l app=platform-app,version=v2-bad"
echo ""
echo "Verify rollback (should see v1 active again):"
echo "  kubectl get rollout -n $NAMESPACE -o wide"
