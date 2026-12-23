#!/bin/bash
# watch-rollout.sh - Watch Argo Rollout status

set -e

NAMESPACE="${1:-rollout-demo}"
APP_NAME="rollout-app"

echo "=========================================="
echo "Watching Argo Rollout: $APP_NAME"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo ""
echo "Press Ctrl+C to stop watching"
echo ""

# Check if rollout exists
if ! kubectl get rollout "$APP_NAME" -n "$NAMESPACE" > /dev/null 2>&1; then
    echo "✗ Rollout not found: $APP_NAME in namespace $NAMESPACE"
    exit 1
fi

# Watch rollout status
kubectl rollout status rollout/"$APP_NAME" -n "$NAMESPACE" --timeout=0 &

# Also display real-time status updates
while true; do
    clear
    echo "=========================================="
    echo "Argo Rollout Status"
    echo "=========================================="
    kubectl get rollout "$APP_NAME" -n "$NAMESPACE" -o wide
    echo ""
    echo "Analysis Status:"
    kubectl get analysisrun -n "$NAMESPACE" 2>/dev/null | head -20 || echo "No analysis runs"
    echo ""
    echo "Pod Status:"
    kubectl get pods -n "$NAMESPACE" -l app=platform-app --sort-by=.status.startTime
    echo ""
    echo "Updated: $(date)"
    sleep 5
done
