"""Swift SQL bindings using rules_swift's pluggable proto compiler pipeline."""

load("@rules_swift//proto:swift_proto_library.bzl", "swift_proto_library")

def swift_proto_sql_library(name, protos, api = "async", **kwargs):
    """Generates SwiftProtobuf messages and SQL bindings in a single Swift module.

    Args:
        name: Target name.
        protos: proto_library targets to compile.
        api: "async" (default), "sync", or "both". Sync modes require a
            SynchronousDatabaseDriver at the generated repository's type boundary.
        **kwargs: Remaining swift_proto_library attributes, including module_name,
            deps, visibility, and copts. Use copts = ["-swift-version", "6"] for
            strict concurrency checking of the generated module.
    """
    if api not in ["async", "sync", "both"]:
        fail("api must be async, sync, or both")
    if "compilers" in kwargs:
        fail("Use swift_proto_library directly to customize the compilers list")
    compilers = {
        "async": Label("//swift_proto_sql/proto/compilers:sql_async"),
        "sync": Label("//swift_proto_sql/proto/compilers:sql_sync"),
        "both": Label("//swift_proto_sql/proto/compilers:sql_both"),
    }
    swift_proto_library(
        name = name,
        protos = protos,
        compilers = [Label("//swift_proto_sql/proto/compilers:swift"), compilers[api]],
        **kwargs
    )
