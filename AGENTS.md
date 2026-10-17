# AGENTS.md — swift_proto_sql

Typed SQL repositories generated from annotated protobuf messages (a protoc
plugin, `protoc-gen-swift-sql`, and its runtime), with SQLite and PostgreSQL
drivers. Private. Isomer's `//swift_proto_sql` from 0.14 to 0.33 (its
history continues here: `git log` runs through the fold and back out);
its own repository again since 0.34, part of Logan's stack. Its consumer is
Isomer's examples (the todos app).

- **SQLite goes through swift_sqlite** (`@swift_sqlite//:SwiftSQLite`,
  public, AttilaTheFun/swift_sqlite): `SQLiteDriver` is a thin adapter over its
  `Database`. No C SQLite here; WebAssembly builds of SQLite are swift_sqlite's
  and tested in Isomer (its WAMR and WasmKit hosts).
- **Foundation is a seam**: `//:foundation`, a label_flag, the toolchain's by
  default; an Isomer app sets `--@swift_proto_sql//:foundation=@isomer//:foundation`
  or Isomer's Foundation links beside the SDK's on wasm and Android.
- **SwiftPM packages** (SwiftProtobuf, PostgresNIO) resolve under this
  module's own extension identity (`extensions.bzl`); a consumer with its own
  SwiftPM graph `override_repo`s them onto it. The generated package
  repositories load rules_apple as `build_bazel_rules_apple`, rules_swift as
  `build_bazel_rules_swift` (MODULE.bazel declares both).
- **Pins**: swift_sqlite by commit while 0.34 is a prerelease, by tag v0.34
  after (MODULE.bazel and Package.swift both).
- Checks: `bazel test //...`, `tools/check-compile-failures.sh`, `swift test`;
  `tools/test-postgres.sh` against a disposable PostgreSQL;
  `tools/regenerate.sh` when the generator's output changes.
