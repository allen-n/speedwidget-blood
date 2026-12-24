#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
blood pkg fetch
blood check
blood test "$@"
# Real subprocess integration tests intentionally wait on OS time; see blood-lint.json.
blood lint speedwidget
bash scripts/test-native.sh
