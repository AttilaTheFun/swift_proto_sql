# Build-only environment. Production images are assembled by rules_oci.
FROM docker.io/library/swift:6.2.3-noble@sha256:baa1f2bea5e42529305a243ca200c44d6df5fac4575d1658f4ff624b92f13f25
RUN apt-get update && apt-get install -y --no-install-recommends clang curl ca-certificates git python3 libsqlite3-dev unzip zip && rm -rf /var/lib/apt/lists/*
RUN arch="$(uname -m)"; case "$arch" in aarch64) arch=arm64;; x86_64) arch=x86_64;; *) exit 1;; esac; \
    curl -fsSL "https://releases.bazel.build/9.1.1/release/bazel-9.1.1-linux-$arch" -o /usr/local/bin/bazel && chmod +x /usr/local/bin/bazel
ENV CC=clang CXX=clang++
WORKDIR /workspace/examples
