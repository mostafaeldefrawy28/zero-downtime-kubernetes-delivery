.PHONY: help find-app build-v1 build-v2-good build-v2-bad build-images push-v1 push-v2-good push-v2-bad push-images validate helm-lint template deploy-bluegreen deploy-canary watch-rollout promote abort rollback smoke-test generate-load cleanup gitops-sync

# Configuration
NAMESPACE ?= rollout-demo
APP_NAME ?= rollout-app
IMAGE_REGISTRY ?= $(shell grep -E 'IMAGE_REGISTRY' .env 2>/dev/null | cut -d '=' -f2 || echo "YOUR_AWS_ACCOUNT_ID.dkr.ecr.us-east-1.amazonaws.com")
IMAGE_REPOSITORY ?= $(shell grep -E 'IMAGE_REPOSITORY' .env 2>/dev/null | cut -d '=' -f2 || echo "zero-downtime-rollout-app")
CHART_PATH ?= ./helm/rollout-app
VALUES_BASE ?= $(CHART_PATH)/values.yaml
VALUES_BG ?= $(CHART_PATH)/values-bluegreen.yaml
VALUES_CANARY ?= $(CHART_PATH)/values-canary.yaml

help: ## Show this help message
	@echo "Usage: make [target]"
	@echo ""
	@echo "App Discovery:"
	@echo "  find-app                  Find and display source app path"
	@echo ""
	@echo "Image Build:"
	@echo "  build-v1                  Build v1 (stable) Docker image"
	@echo "  build-v2-good             Build v2-good Docker image"
	@echo "  build-v2-bad              Build v2-bad Docker image"
	@echo "  build-images              Build all three images"
	@echo ""
	@echo "Image Push:"
	@echo "  push-v1                   Push v1 image to registry"
	@echo "  push-v2-good              Push v2-good image to registry"
	@echo "  push-v2-bad               Push v2-bad image to registry"
	@echo "  push-images               Push all images to registry"
	@echo ""
	@echo "Validation:"
	@echo "  validate                  Run all validation checks"
	@echo "  helm-lint                 Lint Helm chart"
	@echo "  template                  Dry-run Helm template"
	@echo ""
	@echo "Deployment:"
	@echo "  deploy-bluegreen          Deploy blue-green strategy"
	@echo "  deploy-canary             Deploy canary strategy"
	@echo "  deploy-v1                 Deploy v1 stable"
	@echo "  deploy-v2-good            Deploy v2-good (canary/preview)"
	@echo "  deploy-v2-bad             Deploy v2-bad (for testing rollback)"
	@echo ""
	@echo "Rollout Management:"
	@echo "  watch-rollout             Watch Argo Rollout status"
	@echo "  promote                   Promote preview→stable or canary→next step"
	@echo "  abort                     Abort current rollout"
	@echo "  rollback                  Rollback to previous version"
	@echo ""
	@echo "Testing:"
	@echo "  smoke-test                Run smoke tests"
	@echo "  generate-load             Generate traffic for analysis"
	@echo ""
	@echo "GitOps:"
	@echo "  gitops-sync               Sync Argo CD application"
	@echo ""
	@echo "Cleanup:"
	@echo "  cleanup                   Delete all resources"
	@echo ""

find-app: ## Find source app path
	@echo "Searching for source app..."
	@bash scripts/find-source-app.sh

build-v1: ## Build v1 (stable) Docker image
	@echo "Building v1 image..."
	@bash scripts/build-image.sh v1

build-v2-good: ## Build v2-good Docker image
	@echo "Building v2-good image..."
	@bash scripts/build-image.sh v2-good

build-v2-bad: ## Build v2-bad Docker image
	@echo "Building v2-bad image..."
	@bash scripts/build-image.sh v2-bad

build-images: build-v1 build-v2-good build-v2-bad ## Build all three images

push-v1: ## Push v1 image to registry
	@echo "Pushing v1 image..."
	@bash scripts/push-image.sh v1

push-v2-good: ## Push v2-good image to registry
	@echo "Pushing v2-good image..."
	@bash scripts/push-image.sh v2-good

push-v2-bad: ## Push v2-bad image to registry
	@echo "Pushing v2-bad image..."
	@bash scripts/push-image.sh v2-bad

push-images: push-v1 push-v2-good push-v2-bad ## Push all images to registry

validate: helm-lint template ## Run all validation checks
	@echo "Running yamllint on Kubernetes manifests..."
	@which yamllint > /dev/null && yamllint -c .yamllint helm/ gitops/ istio/ rollouts/ || echo "yamllint not installed (optional)"
	@echo "Validation complete!"

helm-lint: ## Lint Helm chart
	@echo "Linting Helm chart..."
	@helm lint $(CHART_PATH)

template: ## Dry-run Helm template
	@echo "Rendering Helm templates (blue-green)..."
	@helm template $(APP_NAME) $(CHART_PATH) -f $(VALUES_BASE) -f $(VALUES_BG) > /dev/null && echo "✓ Blue-green templates OK"
	@echo "Rendering Helm templates (canary)..."
	@helm template $(APP_NAME) $(CHART_PATH) -f $(VALUES_BASE) -f $(VALUES_CANARY) > /dev/null && echo "✓ Canary templates OK"

deploy-bluegreen: ## Deploy blue-green strategy
	@echo "Creating namespace..."
	@kubectl create namespace $(NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	@kubectl label namespace $(NAMESPACE) istio-injection=enabled --overwrite
	@echo "Deploying blue-green strategy via Helm..."
	@helm upgrade --install $(APP_NAME) $(CHART_PATH) \
		-n $(NAMESPACE) \
		-f $(VALUES_BASE) \
		-f $(VALUES_BG)
	@echo "Deployment complete! Run 'make watch-rollout' to monitor."

deploy-canary: ## Deploy canary strategy
	@echo "Creating namespace..."
	@kubectl create namespace $(NAMESPACE) --dry-run=client -o yaml | kubectl apply -f -
	@kubectl label namespace $(NAMESPACE) istio-injection=enabled --overwrite
	@echo "Deploying canary strategy via Helm..."
	@helm upgrade --install $(APP_NAME) $(CHART_PATH) \
		-n $(NAMESPACE) \
		-f $(VALUES_BASE) \
		-f $(VALUES_CANARY)
	@echo "Deployment complete! Run 'make watch-rollout' to monitor."

deploy-v1: ## Deploy v1 stable
	@echo "Deploying v1 stable..."
	@bash scripts/deploy-v1.sh $(NAMESPACE)

deploy-v2-good: ## Deploy v2-good (canary/preview)
	@echo "Deploying v2-good..."
	@bash scripts/deploy-v2-good.sh $(NAMESPACE)

deploy-v2-bad: ## Deploy v2-bad (for testing rollback)
	@echo "Deploying v2-bad..."
	@bash scripts/deploy-v2-bad.sh $(NAMESPACE)

watch-rollout: ## Watch Argo Rollout status
	@echo "Watching Argo Rollout..."
	@bash scripts/watch-rollout.sh $(NAMESPACE)

promote: ## Promote preview→stable or canary→next step
	@echo "Promoting rollout..."
	@bash scripts/promote-rollout.sh $(NAMESPACE)

abort: ## Abort current rollout
	@echo "Aborting rollout..."
	@bash scripts/abort-rollout.sh $(NAMESPACE)

rollback: ## Rollback to previous version
	@echo "Rolling back..."
	@bash scripts/rollback-rollout.sh $(NAMESPACE)

smoke-test: ## Run smoke tests
	@echo "Running smoke tests..."
	@bash scripts/run-smoke-tests.sh $(NAMESPACE)

generate-load: ## Generate traffic for analysis
	@echo "Generating load..."
	@bash scripts/generate-load.sh $(NAMESPACE)

gitops-sync: ## Sync Argo CD application
	@echo "Syncing Argo CD application..."
	@argocd app sync $(APP_NAME) --async || echo "Argo CD not configured (use kubectl apply for direct deployment)"

cleanup: ## Delete all resources
	@echo "Cleaning up resources..."
	@bash scripts/cleanup.sh $(NAMESPACE)
	@echo "Cleanup complete!"

.PHONY: $(MAKECMDGOALS)
