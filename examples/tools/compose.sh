#!/usr/bin/env bash
set -euo pipefail
cd "${BUILD_WORKSPACE_DIRECTORY:-$(cd "$(dirname "$0")/.." && pwd)}"
exec podman compose --project-name swift-proto-sql-todo --file containers/compose.yaml "$@"
