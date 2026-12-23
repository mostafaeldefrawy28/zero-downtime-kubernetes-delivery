# Istio configuration

The Gateway, VirtualService, DestinationRule, PeerAuthentication and optional tracing templates are rendered by [the Helm chart](../helm/rollout-app/templates/). They select the appropriate service destinations for blue-green or canary mode. Install Istio and its ingress gateway separately in an authorized cluster before applying the chart. The optional Jaeger provider must be configured before enabling tracing.
