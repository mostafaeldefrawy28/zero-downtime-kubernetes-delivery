#!/usr/bin/env bash
# Build the repository's portable demo app for the chosen release tag.
set -euo pipefail

VERSION="${1:-v1}"
IMAGE_REGISTRY="${IMAGE_REGISTRY-YOUR_AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com}"
IMAGE_REPOSITORY="${IMAGE_REPOSITORY:-zero-downtime-rollout-app}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

case "$VERSION" in
  v1|v2-good|v2-bad) ;;
  *) echo "Use v1, v2-good or v2-bad" >&2; exit 1 ;;
esac

image="${IMAGE_REGISTRY:+$IMAGE_REGISTRY/}$IMAGE_REPOSITORY:$VERSION"
docker build --build-arg "APP_VERSION=$VERSION" -t "$image" "$ROOT_DIR/app"
printf 'Built %s\n' "$image"
