#!/usr/bin/env bash
# Locate the self-contained demo application, regardless of working directory.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test -f "$ROOT_DIR/app/app.py"
test -f "$ROOT_DIR/app/Dockerfile"
printf 'Demo app found in %s/app\n' "$ROOT_DIR"
printf 'See app/README.md for endpoints and failure-injection settings.\n'
