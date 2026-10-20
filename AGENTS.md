# AGENTS.md — swift_proto_sql

Typed SQL repositories generated from annotated protobuf messages (a protoc
plugin, `protoc-gen-swift-sql`, and its runtime), with SQLite and PostgreSQL
drivers. Private. Isomer's `//swift_proto_sql` from 0.14 to 0.33 (its
history continues here: `git log` runs through the fold and back out);
its own repository again since 0.34, part of Logan's stack. Its consumer is
the todos application (todos_isomer, out of Isomer's examples since 0.35).

- **SQLite goes through swift_sql** (`@swiftpkg_swift_sql//:SwiftSQL`:
  a Swift package only, public, AttilaTheFun/swift_sql, through this
  module's rules_swift_package_manager graph): `SQLiteDriver` is a thin adapter over its
  `Database`. No C SQLite here; WebAssembly builds of SQLite are swift_sql's
  and tested in Isomer (its WAMR and WasmKit hosts).
- **Foundation is a seam**: `//:foundation`, a label_flag, the toolchain's by
  default; an Isomer app sets `--@swift_proto_sql//:foundation=@isomer//:foundation`
  or Isomer's Foundation links beside the SDK's on wasm and Android.
- **SwiftPM packages** (SwiftProtobuf, PostgresNIO, swift_sql) resolve under this
  module's own extension identity (`extensions.bzl`); a consumer with its own
  SwiftPM graph `override_repo`s them onto it. The generated package
  repositories load rules_apple as `build_bazel_rules_apple`, rules_swift as
  `build_bazel_rules_swift` (MODULE.bazel declares both).
- **Pins**: swift_sql by version in Package.swift (`exact:`, its tag's
  SwiftPM form, "0.35.0"; a prerelease may pin a revision). swift_sql is
  the Visor agent's (it maintains it for visor) since 0.34.
- Checks: `bazel test //...`, `tools/check-compile-failures.sh`, `swift test`;
  `tools/test-postgres.sh` against a disposable PostgreSQL;
  `tools/regenerate.sh` when the generator's output changes.
