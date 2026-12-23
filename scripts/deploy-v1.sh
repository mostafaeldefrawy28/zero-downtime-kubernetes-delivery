#!/bin/bash
# deploy-v1.sh - Deploy v1 (stable) version

set -e

NAMESPACE="${1:-rollout-demo}"
APP_NAME="rollout-app"
CHART_PATH="./helm/rollout-app"

echo "=========================================="
echo "Deploying v1 (Stable Version)"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo ""

# Create namespace if it doesn't exist
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

# Label namespace for Istio injection
kubectl label namespace "$NAMESPACE" istio-injection=enabled --overwrite 2>/dev/null || true

# Deploy using Helm
echo "Deploying via Helm (blue-green strategy)..."
helm upgrade --install "$APP_NAME" "$CHART_PATH" \
    -n "$NAMESPACE" \
    -f "$CHART_PATH/values.yaml" \
    -f "$CHART_PATH/values-bluegreen.yaml" \
    --set image.tag=v1 \
    --set app.version=v1 \
    --wait

echo ""
echo "✓ v1 deployment complete!"
echo ""
echo "Next steps:"
echo "  1. Watch rollout: kubectl get rollout -n $NAMESPACE -w"
echo "  2. Check pods: kubectl get pods -n $NAMESPACE"
echo "  3. Test service: kubectl port-forward -n $NAMESPACE svc/rollout-app-stable 8080:8080"
echo ""
echo "Deploy v2: make deploy-v2-good"
