#!/usr/bin/env bash
# Regenerate the bootstrap custom options and SwiftPM test fixtures using Bazel's pinned tools.
set -euo pipefail
cd "$(dirname "$0")/.."
bazel build //:protoc-gen-swift-sql @swiftpkg_swift_protobuf//:protoc-gen-swift @protobuf//:protoc
# Full paths: the bazel-out link in the workspace may be turned off.
root=$(bazel info execution_root 2>/dev/null)
protoc=$root/$(bazel cquery @protobuf//:protoc --output=files 2>/dev/null | head -1)
swift_plugin=$root/$(bazel cquery @swiftpkg_swift_protobuf//:protoc-gen-swift --output=files 2>/dev/null | head -1)
sql_plugin=$root/$(bazel cquery //:protoc-gen-swift-sql --output=files 2>/dev/null | head -1)
# descriptor.proto's source location comes from the pinned protobuf repository.
output_base=$(bazel info output_base 2>/dev/null)
descriptor=$(bazel cquery @protobuf//src/google/protobuf:descriptor.proto --output=files 2>/dev/null | head -1)
include="$output_base/${descriptor%/google/protobuf/descriptor.proto}"
"$protoc" -I proto -I "$include" --plugin="protoc-gen-swift=$swift_plugin" \
    --swift_out=Sources/SwiftProtoSQLGenerator --swift_opt=Visibility=Public,FileNaming=DropPath \
    proto/swift_proto_sql/options.proto
for fixture in account account_v2 async_account sync_account naming; do
    case "$fixture" in async_account) mode=async ;; sync_account) mode=sync ;; *) mode=both ;; esac
    "$protoc" -I . -I proto -I "$include" \
        --plugin="protoc-gen-swift=$swift_plugin" --plugin="protoc-gen-swift-sql=$sql_plugin" \
        --swift_out=Tests/SwiftProtoSQLTests --swift_opt=Visibility=Public,FileNaming=DropPath \
        --swift-sql_out=Tests/SwiftProtoSQLTests --swift-sql_opt="API=$mode,FileNaming=DropPath" \
        "Tests/Fixtures/$fixture.proto"
done
