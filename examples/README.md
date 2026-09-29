# Synced todo example

An independent Bazel module using the parent `swift_proto_sql` module through a
local override. It includes a gRPC Swift **2** server, PostgreSQL storage, a CLI,
and a native SwiftUI iOS app sharing a durable SQLite sync engine.

```
SwiftUI iOS / CLI → SQLite + outbox → gRPC Swift 2 → Swift server → PostgreSQL
                        ↑                   ↓
                        └──── pull updates ─┘
```

## Start the backend on your Mac

Requirements: Xcode with Swift 6.2+, Bazelisk, Podman, podman-compose, and Python 3.
On macOS, `brew install bazelisk podman podman-compose` provides the tools. Start
one Podman machine before building. A fresh machine can be created with:

```sh
podman machine init --cpus 6 --memory 8192 --disk-size 60 swift-proto-sql
podman machine start swift-proto-sql
cd examples
bazel run //:build_images
bazel run //:compose -- up -d
```

`build_images` compiles the actual `//server:server` **Swift binary with Bazel in
Linux**, then uses `rules_oci` to assemble its runtime image. It also imports the
pinned PostgreSQL image through `rules_oci`. Both OCI archives are loaded into
Podman. A Containerfile is used only for the reusable Linux **build environment**;
the server image itself is assembled by `oci_image`, not a Dockerfile.

The Linux build runs in a container on macOS, so no Linux cross-compilation SDK is
required. Its Bazel and SwiftPM caches live in named Podman volumes. Images are
pinned by digest; generated archives are ignored under `artifacts/`.

The server listens on **0.0.0.0:50051**, accessible via `127.0.0.1:50051` on the Mac
and `<Mac LAN IP>:50051` from the phone. Both devices must be on a network that
allows peer connections. A phone's loopback address refers to the phone, not the
Mac. Change the host in the app's Connection sheet if the Mac's address changes.

This is a trusted-LAN development example: plaintext gRPC, no user authentication,
and a local example database password. PostgreSQL is not published to the host.
Bind only to loopback when LAN access is not needed:

```sh
TODO_BIND_ADDRESS=127.0.0.1 bazel run //:compose -- up -d
```

Database contents persist in the Compose volume across `down`/`up` and server
rebuilds. `down --volumes` deliberately erases that project's data.

```sh
bazel run //:compose -- logs -f
bazel run //:compose -- down
```

## CLI

```sh
bazel run //cli:todo -- --db /tmp/alice.sqlite add 'Buy groceries'
bazel run //cli:todo -- --db /tmp/bob.sqlite list
bazel run //cli:todo -- --db /tmp/bob.sqlite --offline done <todo-id>
bazel run //cli:todo -- --db /tmp/bob.sqlite sync
bazel run //cli:todo -- --db /tmp/alice.sqlite list
```

Flags precede the command: `--host HOST`, `--port PORT`, `--db PATH`, `--offline`,
and `--json`. Commands: `add TITLE`, `edit ID TITLE`, `done ID`, `reopen ID`,
`delete ID`, `list`, `sync`. Quote titles containing spaces. Each invocation opens
the same persistent database; default is `~/.swift-proto-sql/todos.sqlite`.
Without `--offline`, commands sync automatically. A failed sync reports an error
and leaves local changes queued. `--offline list` never needs a running server.

## iPhone app

The native SwiftUI app supports add, edit (leading swipe), complete/reopen,
delete (trailing swipe), pull-to-refresh, sync status, and connection settings.
Automatic sync runs while the app is active; you can disable it to test offline
edits, then press Sync. State and queued edits survive app termination.

The device target uses the existing paid-team wildcard development profile
(`B86E5YKCTK`, `iOS Team Provisioning Profile: *`) and bundle ID
`com.LoganShire.ProtoTodos`. No signing secrets or provisioning profiles are stored
in the repository. The profile must include the chosen device and match a signing
identity in the local keychain. The signing setup was coordinated with the
universal UI agent.

```sh
xcrun devicectl list devices
TODO_DEVICE='<phone UDID>' TODO_HOST='<Mac LAN IP>' ./tools/install-ios.sh
```

Allow local-network access when iOS asks. The installer passes the Mac address at
launch, and the app saves it in its own settings. It explicitly selects the phone
by UDID; it does not install on other paired devices.

For a simulator build without provisioning:

```sh
bazel build //ios:simulator --ios_multi_cpus=sim_arm64
```

## Sync semantics

- Annotated `Todo` messages use generated async SQL repositories in PostgreSQL.
  A distinct annotated `LocalTodo` contains the visible todo, base revision, and
  pending mutation ID; generated synchronous APIs write it atomically in SQLite.
- Edits are local first. An outbox entry survives crashes and failed RPCs. The
  shared client actor serializes SQLite access and protects edits made during RPCs.
- Each accepted mutation increments a per-todo server revision. A durable mutation
  ID makes an immediately retried request idempotent even after server restart.
- Stale base revisions cause a conflict response. **Server state wins** that edit,
  and the CLI/app reports the conflict. A newer edit made locally while that RPC
  was in flight stays queued against the acknowledged revision.
- Deletions persist as tombstones, so offline clients learn about them later.
- Clients pull all records in pages of 200 and merge by revision. A change during
  pagination may arrive on the next sync. No rows are physically deleted.
- This example runs **one server instance**, serializing pushes across async
  suspension points. It is not a multi-replica synchronization service. Production
  use needs authentication/TLS, migrations, transactional multi-replica writes,
  incremental change feeds, and a tombstone retention policy.

## Tests

```sh
bazel test //tests:sync_tests
bazel run //:e2e
```

`//:e2e` builds/loads images, then runs the Bazel `//tests:e2e` test. The test starts
an isolated Compose project on an available loopback port and uses **two real CLI
process clients and SQLite files**. It verifies offline persistence, gRPC push/pull,
completion, conflicting edits, deletion, PostgreSQL payload storage, and server +
PostgreSQL recreation against a persistent volume. Only that test project's volume
is removed afterward; the normal demo backend is untouched.

To rerun against already built images:

```sh
bazel test //tests:e2e --test_env=PATH --test_env=HOME --cache_test_results=no
```

Unit tests also cover an accepted mutation whose response is lost, editing during
an in-flight sync, pagination past 200 todos, and concurrent server requests.
The container e2e is manual/local because it requires a running Podman engine.
Container targets require a Linux target platform; iOS application targets are
manual to keep ordinary host tests independent of device signing.

The parent module's original generation fixtures now live in `../Tests/Fixtures`.
Its tests and generation scripts remain separate from this examples module.
