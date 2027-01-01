#!/bin/bash
# rollback-rollout.sh - Rollback to the previous version

set -e

NAMESPACE="${1:-rollout-demo}"
APP_NAME="rollout-app"

echo "=========================================="
echo "Rolling Back Argo Rollout"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo ""

# Check if rollout exists
if ! kubectl get rollout "$APP_NAME" -n "$NAMESPACE" > /dev/null 2>&1; then
    echo "✗ Rollout not found: $APP_NAME in namespace $NAMESPACE"
    exit 1
fi

# Argo Rollouts tracks revision history separately from Kubernetes generations.
kubectl argo rollouts undo "$APP_NAME" -n "$NAMESPACE"

echo ""
echo "✓ Rollback initiated"
echo ""
echo "What happens next:"
echo "  1. Previous version pods are scaled back up"
echo "  2. Current version pods are scaled down"
echo "  3. Traffic reverts to previous version"
echo ""
echo "Watch progress: kubectl get rollout -n $NAMESPACE -w"
