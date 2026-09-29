#!/usr/bin/env bash
set -euo pipefail
cd "${BUILD_WORKSPACE_DIRECTORY:-$(cd "$(dirname "$0")/.." && pwd)}"
./tools/build-images.sh
bazel test //tests:e2e --test_env=PATH --test_env=HOME --cache_test_results=no
