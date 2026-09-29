"""Give the example's SwiftPM manifest its own module-extension identity."""

load("@rules_swift_package_manager//:extensions.bzl", _swift_deps = "swift_deps")

swift_deps = _swift_deps
