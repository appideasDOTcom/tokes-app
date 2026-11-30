#!/bin/bash
# Runs the test suite.
#
# Serial on purpose: the keychain test service and the runner's standard
# defaults are machine-global, so `swift test --parallel` fails spuriously
# (see CLAUDE.md). There is one build configuration; this wrapper stays so CI
# and the docs have one entry point if that ever changes again.
set -euo pipefail
cd "$(dirname "$0")/.."

swift test "$@"
