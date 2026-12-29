#!/bin/bash
# abort-rollout.sh - Abort the current rollout

set -e

NAMESPACE="${1:-rollout-demo}"
APP_NAME="rollout-app"

echo "=========================================="
echo "Aborting Argo Rollout"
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

# Confirm abort
read -r -p "Are you sure you want to abort the rollout? (yes/no): " confirmation
if [ "$confirmation" != "yes" ]; then
    echo "Abort cancelled"
    exit 0
fi

# Abort
kubectl argo rollouts abort "$APP_NAME" -n "$NAMESPACE"

echo ""
echo "Abort requested. Confirm recovery through the client endpoint."
echo ""
echo "What happens next:"
echo "  1. Current canary/preview pods will be scaled down"
echo "  2. Traffic reverts to stable version"
echo "  3. Previous version remains active"
echo ""
echo "Watch progress: kubectl get rollout -n $NAMESPACE -w"
