#!/bin/bash
# push-image.sh - Push Docker image to ECR

set -e

VERSION="${1:-v1}"
IMAGE_REGISTRY="${IMAGE_REGISTRY:-YOUR_AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com}"
IMAGE_REPOSITORY="${IMAGE_REPOSITORY:-zero-downtime-rollout-app}"
AWS_REGION="${AWS_REGION:-us-east-1}"

echo "=========================================="
echo "Pushing Docker Image: $VERSION"
echo "=========================================="

# Check if image exists locally
if ! docker image inspect "$IMAGE_REGISTRY/$IMAGE_REPOSITORY:$VERSION" > /dev/null 2>&1; then
    echo "✗ Image not found locally: $IMAGE_REGISTRY/$IMAGE_REPOSITORY:$VERSION"
    echo "  Build it first: make build-$VERSION"
    exit 1
fi

# Login to ECR
echo "Logging in to ECR..."
aws ecr get-login-password --region "$AWS_REGION" | \
    docker login --username AWS --password-stdin "$IMAGE_REGISTRY"

# Create ECR repository if it doesn't exist
echo "Ensuring ECR repository exists..."
aws ecr create-repository \
    --repository-name "$IMAGE_REPOSITORY" \
    --region "$AWS_REGION" 2>/dev/null || true

# Push image
echo "Pushing image to ECR..."
docker push "$IMAGE_REGISTRY/$IMAGE_REPOSITORY:$VERSION"

echo ""
echo "✓ Image pushed successfully!"
echo "  URI: $IMAGE_REGISTRY/$IMAGE_REPOSITORY:$VERSION"
echo ""
echo "Next step: Deploy with 'make deploy-$VERSION' or update Helm values"
