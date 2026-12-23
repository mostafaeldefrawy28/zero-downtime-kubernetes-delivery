#!/bin/bash
# cleanup.sh - Clean up Kubernetes resources

set -e

NAMESPACE="${1:-rollout-demo}"

echo "=========================================="
echo "Cleaning Up Kubernetes Resources"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo ""

read -r -p "Are you sure? This will delete all resources in $NAMESPACE (yes/no): " confirmation
if [ "$confirmation" != "yes" ]; then
    echo "Cleanup cancelled"
    exit 0
fi

echo ""
echo "Deleting resources..."

# Delete Helm release
if helm list -n "$NAMESPACE" 2>/dev/null | grep -q rollout-app; then
    echo "  - Deleting Helm release..."
    helm uninstall rollout-app -n "$NAMESPACE" --wait
fi

# Wait for pods to terminate
echo "  - Waiting for pods to terminate..."
kubectl wait --for=delete pod -l app=platform-app -n "$NAMESPACE" --timeout=60s 2>/dev/null || true

# Delete namespace
if kubectl get namespace "$NAMESPACE" > /dev/null 2>&1; then
    echo "  - Deleting namespace..."
    kubectl delete namespace "$NAMESPACE" --wait=true
fi

echo ""
echo "✓ Cleanup complete"
echo ""
echo "To redeploy:"
echo "  make deploy-bluegreen"
echo "  or"
echo "  make deploy-canary"
