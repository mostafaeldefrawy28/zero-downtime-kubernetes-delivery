#!/bin/bash
# generate-load.sh - Generate load for canary analysis

set -e

NAMESPACE="${1:-rollout-demo}"
SERVICE_NAME="${2:-rollout-app-stable}"
DURATION="${3:-300}"
RPS="${4:-10}"

echo "=========================================="
echo "Generating Load for Canary Analysis"
echo "=========================================="
echo "Namespace: $NAMESPACE"
echo "Service: $SERVICE_NAME"
echo "Duration: ${DURATION}s"
echo "Requests/sec: $RPS"
echo ""

SERVICE_URL="http://$SERVICE_NAME.$NAMESPACE.svc.cluster.local:8080"

# Check if service exists
if ! kubectl get svc "$SERVICE_NAME" -n "$NAMESPACE" > /dev/null 2>&1; then
    echo "✗ Service not found: $SERVICE_NAME in namespace $NAMESPACE"
    exit 1
fi

echo "Load test endpoint: $SERVICE_URL"
echo "Starting load generation..."
echo ""

# Use Apache Bench or hey for load generation
LOAD_TOOL=""
LOAD_CMD=""

if command -v hey > /dev/null; then
    LOAD_TOOL="hey"
    LOAD_CMD="hey -c 10 -z ${DURATION}s -q $RPS $SERVICE_URL/"
elif command -v ab > /dev/null; then
    # Apache Bench (ab) is simpler but less flexible
    TOTAL_REQUESTS=$((DURATION * RPS))
    LOAD_TOOL="ab"
    LOAD_CMD="ab -n $TOTAL_REQUESTS -c 10 $SERVICE_URL/"
else
    # Fallback to curl loop
    LOAD_TOOL="curl"
    echo "Using curl for load generation (slower than hey or ab)"
    echo "Consider installing 'hey': brew install hey"
    echo ""

    END=$((SECONDS + DURATION))
    REQ_COUNT=0

    while [ $SECONDS -lt $END ]; do
        for ((i = 0; i < RPS; i++)); do
            curl -s "$SERVICE_URL/" > /dev/null &
            ((REQ_COUNT++))
        done
        sleep 1
    done

    wait
    echo ""
    echo "✓ Load generation complete"
    echo "  Total requests: $REQ_COUNT"
    exit 0
fi

# Use hey or ab if available
echo "Load tool: $LOAD_TOOL"
eval "$LOAD_CMD"

echo ""
echo "✓ Load generation complete"
echo ""
echo "During this time, Argo Rollouts should:"
echo "  1. Scrape metrics from Prometheus"
echo "  2. Evaluate analysis templates"
echo "  3. Decide to promote or rollback"
echo ""
echo "Watch progress: make watch-rollout"
