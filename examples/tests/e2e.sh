#!/usr/bin/env bash
set -euo pipefail
root="$TEST_SRCDIR/$TEST_WORKSPACE"
exec python3 "$root/tests/e2e.py" "$root/cli/todo" "$root/containers/compose.yaml"
