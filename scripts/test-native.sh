#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
clang -fobjc-arc -Werror=nonnull tests/native-counters.m \
    -framework AppKit -framework CoreWLAN -framework Network \
    -framework ServiceManagement -framework SystemConfiguration \
    -o build/native-counters-test
build/native-counters-test
printf 'Native adapter regression tests passed.\n'
