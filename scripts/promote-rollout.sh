#!/bin/bash
# promote-rollout.sh - Promote rollout (manual promotion)

set -e

NAMESPACE="${1:-rollout-demo}"
APP_NAME="rollout-app"

echo "=========================================="
echo "Promoting Argo Rollout"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo ""

# Check if rollout exists
if ! kubectl get rollout "$APP_NAME" -n "$NAMESPACE" > /dev/null 2>&1; then
    echo "✗ Rollout not found: $APP_NAME in namespace $NAMESPACE"
    exit 1
fi

# Get current status
CURRENT_STATUS=$(kubectl get rollout "$APP_NAME" -n "$NAMESPACE" -o jsonpath='{.status.phase}')
echo "Current status: $CURRENT_STATUS"
echo ""

# Promote
case "$CURRENT_STATUS" in
    "Progressing")
        echo "Promoting canary to next step..."
        kubectl argo rollouts promote "$APP_NAME" -n "$NAMESPACE"
        ;;
    "Paused")
        echo "Resuming paused rollout..."
        kubectl argo rollouts resume "$APP_NAME" -n "$NAMESPACE"
        ;;
    "Healthy")
        echo "✓ Rollout already complete and healthy!"
        ;;
    *)
        echo "✗ Cannot promote from status: $CURRENT_STATUS"
        exit 1
        ;;
esac

echo ""
echo "✓ Promotion command sent"
echo ""
echo "Watch progress: make watch-rollout"
