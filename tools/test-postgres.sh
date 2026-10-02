#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Point PG_BIN to the directory containing initdb and pg_ctl, or put them on PATH.
pg_bin=${PG_BIN:-$(dirname "$(command -v initdb)")}
cluster=$(mktemp -d)
port=${SWIFT_PROTO_SQL_POSTGRES_PORT:-55432}
cleanup() {
    "$pg_bin/pg_ctl" -D "$cluster/data" -m immediate stop >/dev/null 2>&1 || true
    rm -rf "$cluster"
}
trap cleanup EXIT
"$pg_bin/initdb" -D "$cluster/data" -A trust -U postgres >/dev/null
"$pg_bin/pg_ctl" -D "$cluster/data" -l "$cluster/server.log" \
    -o "-h 127.0.0.1 -p $port -k $cluster" start >/dev/null
export SWIFT_PROTO_SQL_POSTGRES_PORT="$port"
export SWIFT_PROTO_SQL_POSTGRES_USER=postgres
unset SWIFT_PROTO_SQL_POSTGRES_PASSWORD
swift test
bazel test //swift_proto_sql/... --test_env=SWIFT_PROTO_SQL_POSTGRES_PORT --test_env=SWIFT_PROTO_SQL_POSTGRES_USER
