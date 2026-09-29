#!/usr/bin/env bash
set -euo pipefail
cd "${BUILD_WORKSPACE_DIRECTORY:-$(cd "$(dirname "$0")/.." && pwd)}"
repo=$(cd .. && pwd)
mkdir -p artifacts
podman build --file containers/Containerfile.builder --tag localhost/swift-proto-sql-builder:dev .
podman run --rm \
    --volume "$repo:/workspace:rw" \
    --volume swift-proto-sql-bazel:/root/.cache/bazel \
    --volume swift-proto-sql-spm:/root/.cache/org.swift.swiftpm \
    --volume swift-proto-sql-build:/build \
    localhost/swift-proto-sql-builder:dev \
    bash -euc '
      bazel --output_base=/build/bazel build //containers:server_tar //containers:postgres_tar --output_groups=tarball --jobs=4 --symlink_prefix=/build/links/
      for image in server postgres; do
        output=$(bazel --output_base=/build/bazel cquery "//containers:${image}_tar" --output=files --output_groups=tarball 2>/dev/null)
        cp --remove-destination "/build/bazel/execroot/_main/$output" "/workspace/examples/artifacts/$image.tar"
        chmod 0644 "/workspace/examples/artifacts/$image.tar"
      done
    '
podman load --input artifacts/server.tar
podman load --input artifacts/postgres.tar
