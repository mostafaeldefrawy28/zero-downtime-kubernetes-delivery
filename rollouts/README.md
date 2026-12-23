# Blue-Green Rollout Example

This directory contains standalone Argo Rollouts examples demonstrating different deployment strategies.

## Quick Start

```bash
# Deploy blue-green example
kubectl apply -f blue-green/

# Watch progression
kubectl argo rollouts get rollout-bluegreen-demo -n rollout-demo -w

# Promote when ready
kubectl argo rollouts promote rollout-bluegreen-demo -n rollout-demo
```

## Files

- **blue-green/**: Blue-green deployment strategy
- **canary/**: Canary deployment strategy (progressive traffic shift)
- **canary-experiment/**: A/B testing with experiments

## See Documentation

For detailed explanations:
- [Blue-Green Strategy](../docs/blue-green.md)
- [Canary Strategy](../docs/canary.md)
- [Argo Rollouts Reference](../docs/argo-rollouts.md)
