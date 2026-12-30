#!/usr/bin/env bash
# Credential-free static checks; does not access a cluster or registry.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
render_dir="$(mktemp -d)"
trap 'rm -rf "$render_dir"' EXIT

chart=helm/rollout-app
for config in base bluegreen canary dev staging prod local-canary istio-lab guarded-canary; do
    flags=()
    if [[ "$config" == guarded-canary ]]; then flags=(-f "$chart/values-local-canary.yaml"); fi
    if [[ "$config" != base ]]; then flags+=(-f "$chart/values-$config.yaml"); fi
    helm lint "$chart" "${flags[@]}"
    helm template rollout-app "$chart" "${flags[@]}" --namespace rollout-demo > "$render_dir/helm-$config.yaml"
done
for path in rollouts/blue-green rollouts/canary rollouts/canary-experiment gitops/argocd monitoring/prometheus; do
    kubectl kustomize "$path" > "$render_dir/$(basename "$path").yaml"
    printf 'Kustomize %s OK\n' "$path"
done
for script in scripts/*.sh; do bash -n "$script"; done
shellcheck scripts/*.sh
python3 - "$render_dir" <<'PY'
import json
import sys
from pathlib import Path

import yaml

root = Path('.')
files = [p for p in [*root.rglob('*.yaml'), *root.rglob('*.yml')] if 'templates' not in p.parts and '.git' not in p.parts and '.venv' not in p.parts]
files += list(Path(sys.argv[1]).glob('*.yaml'))
for path in files:
    for doc in yaml.safe_load_all(path.read_text()):
        if isinstance(doc, dict) and doc.get('kind') == 'Application':
            values = doc.get('spec', {}).get('source', {}).get('helm', {}).get('values')
            if values:
                yaml.safe_load(values)
print(f'{len(files)} raw/rendered YAML files parsed')
json.loads(Path('monitoring/grafana/dashboards/rollout-v1-v2-comparison.json').read_text())
for name in ('helm-bluegreen.yaml', 'helm-canary.yaml', 'helm-istio-lab.yaml', 'helm-guarded-canary.yaml'):
    docs = [doc for doc in yaml.safe_load_all((Path(sys.argv[1]) / name).read_text()) if doc]
    rollout = next(doc for doc in docs if doc['kind'] == 'Rollout')
    services = {doc['metadata']['name']: doc for doc in docs if doc['kind'] == 'Service'}
    strategy = rollout['spec']['strategy']
    labels = rollout['spec']['template']['metadata']['labels']
    for service in services.values():
        assert all(labels.get(key) == value for key, value in service['spec']['selector'].items()), service['metadata']['name']
    if 'canary' in strategy:
        canary = strategy['canary']
        assert all(len(step) == 1 for step in canary['steps'])
        routing = canary['trafficRouting']['istio']['virtualService']
        vs = next(doc for doc in docs if doc['kind'] == 'VirtualService' and doc['metadata']['name'] == routing['name'])
        route = next(route for route in vs['spec']['http'] if route['name'] == routing['routes'][0])
        assert {d['destination']['host'] for d in route['route']} == {canary['stableService'], canary['canaryService']}
        assert sum(d['weight'] for d in route['route']) == 100
        templates = {d['metadata']['name']: d for d in docs if d['kind'] == 'AnalysisTemplate'}
        for step in canary['steps']:
            for ref in step.get('analysis', {}).get('templates', []):
                assert ref['templateName'] in templates
        if name == 'helm-guarded-canary.yaml':
            steps = canary['steps']
            assert steps[:7] == [
                {'setWeight': 0}, {'setCanaryScale': {'replicas': 1}},
                {'analysis': {'templates': [{'templateName': 'canary-preflight'}]}},
                {'setWeight': 10}, {'setCanaryScale': {'matchTrafficWeight': True}},
                {'analysis': {'templates': [{'templateName': 'canary-preflight'}],
                              'args': [{'name': 'probe-stage', 'value': 'live'}]}},
                {'pause': {'duration': '10m'}},
            ]
            preflight = templates['canary-preflight']['spec']
            assert preflight['args'] == [{'name': 'probe-stage', 'value': 'preflight'}]
            job = preflight['metrics'][0]['provider']['job']['spec']
            args = job['template']['spec']['containers'][0]['args']
            service = services[canary['canaryService']]
            assert args[1:] == [canary['canaryService'], str(service['spec']['ports'][0]['port']),
                                labels['version'], '{{args.probe-stage}}']
            compile(args[0], 'canary-preflight', 'exec')
            assert job['backoffLimit'] == 0
        if name == 'helm-istio-lab.yaml':
            metrics = templates['canary-analysis']['spec']['metrics']
            for metric in metrics:
                query = metric['provider']['prometheus']['query']
                if 'istio_' in query:
                    assert f'destination_canonical_revision="{labels["version"]}"' in query
            assert services[canary['canaryService']]['metadata']['annotations']['prometheus.io/path'] == '/actuator/prometheus'

    else:
        assert all(strategy['blueGreen'][key] in services for key in ('activeService', 'previewService'))
    print(f'{name}: strategy, selectors and routing references valid')
local_docs = [doc for doc in yaml.safe_load_all((Path(sys.argv[1]) / 'helm-local-canary.yaml').read_text()) if doc]
local_rollout = next(doc for doc in local_docs if doc['kind'] == 'Rollout')
local_canary = local_rollout['spec']['strategy']['canary']
assert 'trafficRouting' not in local_canary
assert 'scaleDownDelaySeconds' not in local_canary
assert all('analysis' not in step for step in local_canary['steps'])
assert local_rollout['spec']['template']['spec']['containers'][0]['image'] == 'zero-downtime-rollout-app:v1'
print('helm-local-canary.yaml: basic canary is compatible with a cluster without mesh traffic routing')

PY
(cd app && python3 -m unittest -v)
(cd docs/evidence/k6 && python3 -m unittest -v test_recovery)
