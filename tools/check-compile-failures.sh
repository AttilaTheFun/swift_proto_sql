#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
log=$(mktemp)
trap 'rm -f "$log"' EXIT
for target in BothRejectsPostgres SyncRejectsPostgres AsyncHasNoSync SyncHasNoAsync TypedPredicates; do
    if bazel build "//swift_proto_sql/Tests/CompileFailures:$target" >"$log" 2>&1; then
        echo "ERROR: $target unexpectedly compiled" >&2
        exit 1
    fi
    case "$target" in
        BothRejectsPostgres|SyncRejectsPostgres) expected="requires that 'PostgresDriver' conform to 'SynchronousDatabaseDriver'" ;;
        AsyncHasNoSync) expected="has no member 'createTableSync'" ;;
        SyncHasNoAsync) expected="has no member 'createTable'" ;;
        TypedPredicates) expected="cannot convert value of type 'String' to expected argument type 'Int64'" ;;
    esac
    if ! grep -Fq "$expected" "$log"; then
        cat "$log" >&2
        echo "ERROR: $target failed for an unexpected reason" >&2
        exit 1
    fi
    echo "PASS: $target"
done
