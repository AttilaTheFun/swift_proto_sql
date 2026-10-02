"""swift_proto_sql's SwiftPM graph under an extension identity of Isomer's own.

rules_swift_package_manager's `swift_deps` extension accepts a manifest from
one module only, and that module should be the application. This re-export is
a different extension as far as Bazel is concerned, so Isomer can resolve
SwiftProtobuf and PostgresNIO for //swift_proto_sql without taking the
upstream one, and an application with a SwiftPM graph of its own can point
these repositories at it (`override_repo`): one SwiftProtobuf, one NIO.
"""

load("@rules_swift_package_manager//:extensions.bzl", _swift_deps = "swift_deps")

swift_deps = _swift_deps
