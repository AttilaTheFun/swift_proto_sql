#!/usr/bin/env bash
set -euo pipefail
cd "${BUILD_WORKSPACE_DIRECTORY:-$(cd "$(dirname "$0")/.." && pwd)}"
: "${TODO_DEVICE:?Set TODO_DEVICE to the physical device UDID from xcrun devicectl list devices}"
: "${TODO_HOST:?Set TODO_HOST to the Mac LAN IP address}"
bazel build //ios:app --ios_multi_cpus=arm64
ipa=$(bazel cquery //ios:app --ios_multi_cpus=arm64 --output=files 2>/dev/null | grep '\.ipa$')
directory=$(mktemp -d)
trap 'rm -rf "$directory"' EXIT
unzip -q "$ipa" -d "$directory"
xcrun devicectl device install app --device "$TODO_DEVICE" "$directory/Payload/app.app"
# JSON serialization avoids treating an address as shell code.
environment=$(python3 -c 'import json,os; print(json.dumps({"TODO_HOST":os.environ["TODO_HOST"]}))')
xcrun devicectl device process launch --device "$TODO_DEVICE" --terminate-existing \
    --environment-variables "$environment" com.LoganShire.ProtoTodos
