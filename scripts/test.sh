#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/test-install.py
PYTHONDONTWRITEBYTECODE=1 python3 scripts/test-release.py
blood pkg fetch
blood check
blood test "$@"
# Real subprocess integration tests intentionally wait on OS time; see blood-lint.json.
blood lint speedwidget
bash scripts/test-native.sh
