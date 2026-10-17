// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "swift_proto_sql",
  platforms: [.macOS(.v13), .iOS(.v16)],
  products: [
    .library(name: "SwiftProtoSQL", targets: ["SwiftProtoSQL"]),
    .library(name: "SwiftProtoSQLSQLite", targets: ["SwiftProtoSQLSQLite"]),
    .library(name: "SwiftProtoSQLPostgres", targets: ["SwiftProtoSQLPostgres"]),
    .executable(name: "protoc-gen-swift-sql", targets: ["protoc-gen-swift-sql"]),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.38.1"),
    .package(url: "https://github.com/vapor/postgres-nio.git", exact: "1.27.0"),
    // SQLite and its Swift layer; `from: "0.34.0"` once that is tagged.
    .package(url: "https://github.com/AttilaTheFun/swift_sqlite.git", revision: "b4c9b4c96d92c31a9d489bd19db6ace0164396d5"),
  ],
  targets: [
    .target(
      name: "SwiftProtoSQL",
      dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")]),
    .target(
      name: "SwiftProtoSQLSQLite",
      dependencies: ["SwiftProtoSQL", .product(name: "SwiftSQLite", package: "swift_sqlite")]),
    .target(
      name: "SwiftProtoSQLPostgres",
      dependencies: ["SwiftProtoSQL", .product(name: "PostgresNIO", package: "postgres-nio")]),
    .target(
      name: "SwiftProtoSQLGenerator",
      dependencies: [.product(name: "SwiftProtobufPluginLibrary", package: "swift-protobuf")]),
    .executableTarget(name: "protoc-gen-swift-sql", dependencies: ["SwiftProtoSQLGenerator"]),
    .testTarget(
      name: "SwiftProtoSQLTests",
      dependencies: [
        "SwiftProtoSQL", "SwiftProtoSQLSQLite", "SwiftProtoSQLPostgres", "SwiftProtoSQLGenerator",
        .product(name: "SwiftProtobufPluginLibrary", package: "swift-protobuf"),
        .product(name: "PostgresNIO", package: "postgres-nio"),
      ]),
  ],
  swiftLanguageModes: [.v6]
)
