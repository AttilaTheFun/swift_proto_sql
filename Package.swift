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
  ],
  targets: [
    .target(
      name: "SwiftProtoSQL",
      dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")]),
    .systemLibrary(
      name: "CSQLite", pkgConfig: "sqlite3",
      providers: [.apt(["libsqlite3-dev"]), .brew(["sqlite3"])]),
    .target(name: "SwiftProtoSQLSQLite", dependencies: ["SwiftProtoSQL", "CSQLite"]),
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
