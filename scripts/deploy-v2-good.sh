#!/bin/bash
# deploy-v2-good.sh - Deploy v2-good (canary/preview)

set -e

NAMESPACE="${1:-rollout-demo}"
APP_NAME="rollout-app"
CHART_PATH="./helm/rollout-app"

echo "=========================================="
echo "Deploying v2-Good (Preview/Canary)"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo ""

# Check if namespace exists
if ! kubectl get namespace "$NAMESPACE" > /dev/null 2>&1; then
    echo "✗ Namespace not found: $NAMESPACE"
    echo "  Deploy v1 first: make deploy-v1"
    exit 1
fi

# Deploy v2-good
echo "Deploying v2-good via Helm..."
helm upgrade --install "$APP_NAME" "$CHART_PATH" \
    -n "$NAMESPACE" \
    -f "$CHART_PATH/values.yaml" \
    -f "$CHART_PATH/values-bluegreen.yaml" \
    --set image.tag=v2-good \
    --set app.version=v2-good \
    --set app.errorRate=0.0 \
    --set app.latencyMs=0 \
    --wait

echo ""
echo "✓ v2-good deployment complete!"
echo ""
echo "Current status:"
echo "  - v1 (active): Receiving 100% traffic"
echo "  - v2-good (preview): 0% traffic, ready for testing"
echo ""
echo "Next steps:"
echo "  1. Run smoke tests: make smoke-test"
echo "  2. Promote to active: make promote"
echo "  3. Watch rollout: make watch-rollout"
