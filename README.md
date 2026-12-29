# swift_proto_sql

A repository of its own again since 0.34 (it was Isomer's `//swift_proto_sql`
from 0.14 to 0.33, whose history is here). Private.

Typed SQL CRUD repositories generated from annotated protobuf messages for Swift 6.
It uses `rules_swift`, `rules_swift_package_manager`, and
**SwiftProtobufPluginLibrary**. SQLite supports synchronous and asynchronous APIs;
PostgreSQL supports asynchronous APIs through PostgresNIO.

This is an initial implementation: protobuf payload storage, projected scalar
columns, typed predicates and ordering, and CRUD; with SQLite, also transactions,
migrations and number sequences. It does not yet implement relations, joins or
composite keys.

## Annotate a message

```proto
syntax = "proto3";
package example;
import "swift_proto_sql/options.proto";

message Account {
  option (swift_proto_sql.table) = { name: "accounts" };
  string id = 1 [(swift_proto_sql.column) = { primary_key: true }];
  string email = 2 [(swift_proto_sql.column) = { unique: true }];
  optional string display_name = 3 [(swift_proto_sql.column) = {}];
  repeated string tags = 4;
}
```

Exactly one projected, non-optional string or signed-integer primary key is
required. Supply IDs yourself. `column.name` overrides the SQL column name.
Unannotated messages do not get repositories; unannotated fields remain in the
serialized payload. SQL identifiers are validated at generation time.

## Bazel

Requires Bazel 9.1.1 (see `.bazelversion`) and Swift 6.2 or newer. SQLite comes from
[swift_sql](https://github.com/AttilaTheFun/swift_sql) (`SwiftSQL`): the
system's on Apple platforms and built from the amalgamation everywhere else (Linux,
Android, Windows, WebAssembly), so nothing needs installing. On macOS, use Xcode; on
Linux, install a Swift toolchain and invoke Bazel with `CC=clang` (rules_swift requires a Clang
C/C++ toolchain). The development build was verified with Swift 6.4 on macOS.
Dependencies are pinned in the repository's `MODULE.bazel` and in `Package.resolved`.

This module is not in the Bazel Central Registry: add it with an override
(root-only: an application repeats it). swift_sql is a Swift package,
which comes through rules_swift_package_manager with the others below:

```starlark
bazel_dep(name = "swift_proto_sql", version = "0.34")
git_override(
    module_name = "swift_proto_sql",
    remote = "https://github.com/AttilaTheFun/swift_proto_sql.git",
    commit = "<pinned commit>",
)
```

SwiftProtobuf, PostgresNIO and swift_sql come from SwiftPM through
rules_swift_package_manager, under an extension of this module's own
(`@swift_proto_sql//:extensions.bzl`). An application with a SwiftPM
graph of its own points those package repositories at its graph, so there is
one SwiftProtobuf in the build:

```starlark
proto_sql_deps = use_extension("@swift_proto_sql//:extensions.bzl", "swift_deps")
override_repo(
    proto_sql_deps,
    swiftpkg_postgres_nio = "swiftpkg_postgres_nio",
    swiftpkg_swift_protobuf = "swiftpkg_swift_protobuf",
    swiftpkg_swift_sql = "swiftpkg_swift_sql",
)
```

The libraries import Foundation: the toolchain's by default. An application
whose Foundation is a library of its own (Isomer's, on wasm and Android) says
so, so that one Foundation is linked:

```
build --@swift_proto_sql//:foundation=@isomer//:foundation
```

```starlark
load("@protobuf//bazel:proto_library.bzl", "proto_library")
load("@swift_proto_sql//:defs.bzl", "swift_proto_sql_library")

proto_library(
    name = "account_proto",
    srcs = ["account.proto"],
    deps = ["@swift_proto_sql//proto/swift_proto_sql:options_proto"],
)
swift_proto_sql_library(
    name = "account",
    protos = [":account_proto"],
    module_name = "AccountProto",
    api = "both",
    copts = ["-swift-version", "6"],
)
```

Set `build --incompatible_enable_proto_toolchain_resolution` in `.bazelrc`.
Add `@swift_proto_sql//:SwiftProtoSQLSQLite` or
`@swift_proto_sql//:SwiftProtoSQLPostgres` to the application's dependencies.

The macro is a small wrapper around `swift_proto_library`. To compose compilers
directly, use these public targets in its `compilers` attribute:

- `@swift_proto_sql//proto/compilers:swift`: standard SwiftProtobuf messages.
- `@swift_proto_sql//proto/compilers:sql_async`, `sql_sync`, or `sql_both`: SQL bindings.

The Swift compiler target intentionally shares the SwiftProtobuf package/runtime
used by this module. Using rules_swift's default legacy SwiftProtobuf compiler
alongside it would introduce a second, older SwiftProtobuf module.

## Use the generated repository

For `api = "both"` with SQLite:

```swift
import AccountProto
import SwiftProtoSQLSQLite

let driver = try SQLiteDriver(path: "accounts.sqlite")
let accounts = Example_Account.Repository(driver: driver)
try accounts.createTableSync()

var account = Example_Account()
account.id = "alice"
account.email = "alice@example.com"
try accounts.insertSync(account)

let loaded = try await accounts.find(id: "alice")
let matches = try await accounts.select(
    where: Example_Account.SQLColumns.email.equals("alice@example.com"),
    limit: 50
)
account.displayName = "Alice"
let existed = try await accounts.update(account)
try accounts.deleteSync(id: "alice")
try driver.close()
```

`select` defaults to 100 records and orders by the primary key. Predicates compose
with `.and(...)` and `.or(...)`; optional columns accept `.equals(nil)` for `IS NULL`.
`find` returns an optional; `update` and `delete` return whether a row existed.
`update` matches the record's current ID, so it does not rename primary keys.
`insert` reports duplicate-key and unique-constraint errors rather than upserting.

| Generator `API` / macro `api` | Generated methods | Required driver |
| --- | --- | --- |
| `async` (default) | `createTable`, `insert`, `find`, `select`, `update`, `delete`, all async | `DatabaseDriver` |
| `sync` | The six methods with a `Sync` suffix, all synchronous | `SynchronousDatabaseDriver` |
| `both` | Both sets | `SynchronousDatabaseDriver` |

`SynchronousDatabaseDriver` **inherits from `DatabaseDriver`**. A `both` repository
requires that conformance even if a caller only uses its async methods. There is
no blocking adapter for PostgreSQL; selecting it for a sync-capable repository
fails at compile time. Generate the same schema in separate Swift modules if you
need a `both` SQLite repository and an async-only PostgreSQL repository.

## PostgreSQL

Generate with `api = "async"`. The application owns the PostgresClient lifetime
and connection-pool configuration:

```swift
import PostgresNIO
import SwiftProtoSQLPostgres

let client = PostgresClient(configuration: .init(
    host: "127.0.0.1", port: 5432,
    username: "postgres", password: nil, database: "postgres",
    tls: .disable // Local development; configure TLS for your deployment.
))
try await withThrowingTaskGroup(of: Void.self) { group in
    group.addTask { await client.run() }
    defer { group.cancelAll() }
    let accounts = Example_Account.Repository(driver: PostgresDriver(client: client))
    try await accounts.createTable()
    let account = try await accounts.find(id: "alice")
    print(account as Any)
}
```

Use a running `PostgresClient`; queries cannot make progress without its `run()`
task. The driver never owns or shuts down an application-provided pool.

## Transactions, numbers and migrations (SQLite)

`SQLiteDriver` is a `TransactionalDatabaseDriver`. Every `Sync` operation made with
the driver inside `transactionSync` belongs to the transaction: committed together
when the closure returns, undone together when it throws. The database is locked for
writing from the start, so what the closure reads can't change before it writes.
`transaction` is the same off the caller's executor. A transaction inside another is
undone by itself. Let errors leave the closure rather than going on after one.

```swift
let numbers = SQLSequence("tickets", driver: driver)
try driver.transactionSync {
    ticket.id = try numbers.nextSync()     // 1, 2, 3…; never given twice
    try tickets.insertSync(ticket)
    try history.insertSync(event)
}
let changed = try tickets.selectSync(
    where: Example_Ticket.SQLColumns.revision.greaterThan(seen),
    orderBy: [Example_Ticket.SQLColumns.revision.ascending])
```

A number taken in a transaction that is rolled back is given again. After importing
records with their numbers, `reserveSync(through:)` keeps those from being given.

`migrateSync` brings a database to the application's current tables. Each migration
runs once in a database; all that are due run in one transaction, so a failed upgrade
leaves the database as it was. Never rename, reorder or remove a released one. A
database a newer version made is refused with `SQLMigrationError.unexpectedHistory`.

```swift
try driver.migrateSync([
    SQLMigration("tickets") { try Example_Ticket.Repository(driver: $0).createTableSync() },
    // `revision` got a column:
    SQLMigration("tickets have a revision") {
        try Example_Ticket.Repository(driver: $0).rebuildTableSync()
    },
])
```

`rebuildTableSync` makes a table again as its message is now annotated and writes
every column from the payloads. Indexes and triggers made by hand go with the old
table; make them again after it. Tables whose names start with `_swift_proto_sql_`
are this library's.

## Storage and concurrency

Each row has a `_proto_payload` BLOB (SQLite) or BYTEA (PostgreSQL), plus the
explicitly annotated SQL columns. The protobuf payload is authoritative on reads.
This preserves unknown fields, maps, nested messages, oneofs, enum values, full-width
unsigned integers, and field presence. Each insert or update writes projections
and payload in **one SQL statement**. External SQL writers must update both;
changing only a projected column does not change the returned protobuf message.

Projected column types are `string`, signed integers, `uint32`/`fixed32`, `float`,
`double`, `bool`, and `bytes`. Optional scalars map absent values to SQL NULL.
Repeated, map, oneof, message, enum, and `uint64`/`fixed64` fields are payload-only
in this version; explicitly projecting them is a generation error. This avoids
silently truncating unsigned values or inventing relational semantics.

Values always use bound parameters. Identifiers are quoted independently.
`createTable` only creates missing tables; it does not alter existing schemas:
use migrations (below) when changing projections or constraints.

Drivers, statements, rows, predicates, and generated repositories are `Sendable`.
SwiftProtobuf supplies Sendable messages. The SQLite driver is a SwiftSQL
`Database`: one connection behind its lock, each statement run with it to itself.
Sync calls block the calling thread for the statement; async calls run off the
caller's executor, and cancelling the task stops the statement under way. PostgreSQL
uses PostgresNIO's async connection pool. Neither driver bridges async work with
semaphores.

The driver protocols are small enough to implement custom backends:

```swift
public protocol DatabaseDriver: Sendable {
    var dialect: SQLDialect { get }
    func execute(_ statement: SQLStatement) async throws -> [SQLRow]
}
public protocol SynchronousDatabaseDriver: DatabaseDriver {
    func executeSync(_ statement: SQLStatement) throws -> [SQLRow]
}
```

## Plugin implementation and development

`Sources/SwiftProtoSQLGenerator/Generator.swift` implements
`SwiftProtobufPluginLibrary.CodeGenerator`. It registers the generated custom
options and uses the library's descriptors, `SwiftProtobufNamer`, and
`ProtoFileToModuleMappings`. The executable only invokes `SQLGenerator().main(nil)`.
There is no hand-written protobuf wire decoder or separate proto parser.

Direct protoc options are `API=async|sync|both`, `Visibility=Public|Internal`,
`FileNaming=FullPath|PathToUnderscores|DropPath`, and `ProtoPathModuleMappings=path`.
By default, API is async, visibility is public, and filenames retain their paths.
Proto2 and proto3 are supported; editions are not yet advertised.

```sh
bazel test //...
./tools/check-compile-failures.sh
./tools/regenerate.sh
swift test
```

SwiftPM is also supported for developing the runtime and generator. Its test
fixtures and the generator's custom-option types are checked in. `regenerate.sh`
rebuilds them with the pinned Bazel toolchain; CI checks that they stay current.
The Bazel integration test separately compiles and exercises freshly generated
bindings in all three API modes.

To test PostgreSQL locally against a **disposable** temporary cluster:

```sh
PG_BIN="$(brew --prefix postgresql@17)/bin" ./tools/test-postgres.sh
```

Or set `SWIFT_PROTO_SQL_POSTGRES_PORT`, optionally `SWIFT_PROTO_SQL_POSTGRES_USER`
and `SWIFT_PROTO_SQL_POSTGRES_PASSWORD`, then run `swift test`. For Bazel, pass them
with `--test_env=NAME`. The integration test recreates `async_accounts` in database
`postgres`; only point it at a disposable test database. Without a port, it skips
that test. SQLite, generator, naming, optional-presence, unknown-field, concurrent
access, and compile-failure checks do not require a server.

## Synced todo application

Isomer's [`examples/todos`](https://github.com/AttilaTheFun/isomer/tree/main/examples/todos)
is a working app on these repositories: a gRPC Swift 2 server over PostgreSQL (Podman Compose,
built with `rules_oci`), a CLI, and one SwiftUI client on iOS, macOS, the web,
Android, Linux and Windows, all sharing a durable SQLite outbox and a
revision-based sync engine. See its README.
