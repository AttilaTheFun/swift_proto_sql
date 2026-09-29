import SwiftProtoSQLGenerator
import SwiftProtobuf
import SwiftProtobufPluginLibrary
import XCTest

final class GeneratorTests: XCTestCase {
  private struct Parameters: CodeGeneratorParameter {
    let parameter: String
    var parsedPairs: [(key: String, value: String)] {
      parameter.isEmpty
        ? []
        : parameter.split(separator: ",").map {
          let parts = $0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
          return (String(parts[0]), parts.count == 2 ? String(parts[1]) : "")
        }
    }
  }
  private struct Context: ProtoCompilerContext {
    let version: Google_Protobuf_Compiler_Version? = nil
  }
  private final class Output: GeneratorOutputs {
    var files: [String: String] = [:]
    func add(fileName: String, contents: String) throws { files[fileName] = contents }
  }
  private func proto() -> Google_Protobuf_FileDescriptorProto {
    var file = Google_Protobuf_FileDescriptorProto()
    file.name = "nested/model.proto"
    file.package = "test"
    file.syntax = "proto3"
    file.options.swiftPrefix = "Custom"
    var message = Google_Protobuf_DescriptorProto()
    message.name = "Item"
    message.options.SwiftProtoSql_table.name = "items"
    var key = Google_Protobuf_FieldDescriptorProto()
    key.name = "id"
    key.jsonName = "id"
    key.number = 1
    key.type = .string
    key.label = .optional
    key.options.SwiftProtoSql_column.primaryKey = true
    message.field = [key]
    file.messageType = [message]
    return file
  }
  private func generate(_ file: Google_Protobuf_FileDescriptorProto, options: String = "") throws
    -> [String: String]
  {
    let descriptors = DescriptorSet(protos: [file])
    let output = Output()
    try SQLGenerator().generate(
      files: descriptors.files, parameter: Parameters(parameter: options),
      protoCompilerContext: Context(), generatorOutputs: output)
    return output.files
  }
  func testAPIModesAndNaming() throws {
    for mode in ["sync", "async", "both"] {
      let output = try generate(proto(), options: "API=\(mode),FileNaming=DropPath")
      let source = try XCTUnwrap(output["model.sql.swift"])
      XCTAssertTrue(source.contains("extension CustomItem:"))
      XCTAssertEqual(source.contains("func insertSync("), mode != "async")
      XCTAssertEqual(source.contains("func insert("), mode != "sync")
      XCTAssertTrue(
        source.contains(
          "Repository<Driver: SwiftProtoSQL.\(mode == "async" ? "DatabaseDriver" : "SynchronousDatabaseDriver")>"
        ))
    }
    XCTAssertNotNil(try generate(proto())["nested/model.sql.swift"])
    XCTAssertNotNil(
      try generate(proto(), options: "FileNaming=PathToUnderscores")["nested_model.sql.swift"])
    XCTAssertThrowsError(try generate(proto(), options: "API=blocking"))
    XCTAssertThrowsError(try generate(proto(), options: "API=sync,API=async"))
    XCTAssertThrowsError(try generate(proto(), options: "Unknown=yes"))
  }
  func testInvalidAnnotationsAreRejected() throws {
    var file = proto()
    file.messageType[0].field[0].options.SwiftProtoSql_column.primaryKey = false
    XCTAssertThrowsError(try generate(file))
    file = proto()
    file.messageType[0].field.append(file.messageType[0].field[0])
    file.messageType[0].field[1].name = "other_id"
    file.messageType[0].field[1].number = 2
    XCTAssertThrowsError(try generate(file))
    file = proto()
    file.messageType[0].options.SwiftProtoSql_table.name = "bad; DROP TABLE accounts"
    XCTAssertThrowsError(try generate(file))
    file = proto()
    file.messageType[0].field[0].options.SwiftProtoSql_column.name = "_proto_payload"
    XCTAssertThrowsError(try generate(file))
    file = proto()
    file.messageType[0].field[0].type = .uint64
    XCTAssertThrowsError(try generate(file))
    file = proto()
    file.messageType[0].field[0].label = .repeated
    XCTAssertThrowsError(try generate(file))
    file = proto()
    file.messageType[0].options.clearSwiftProtoSql_table()
    XCTAssertThrowsError(try generate(file))
  }
  func testOptionalKeyIsRejected() throws {
    var file = proto()
    var oneof = Google_Protobuf_OneofDescriptorProto()
    oneof.name = "_id"
    file.messageType[0].oneofDecl = [oneof]
    file.messageType[0].field[0].oneofIndex = 0
    file.messageType[0].field[0].proto3Optional = true
    XCTAssertThrowsError(try generate(file))
  }
  func testNestedMessagesAndKeywordProperties() throws {
    var file = proto()
    var outer = Google_Protobuf_DescriptorProto()
    outer.name = "Outer"
    var inner = file.messageType[0]
    inner.field[0].name = "class"
    outer.nestedType = [inner]
    file.messageType = [outer]
    let source = try XCTUnwrap(try generate(file).values.first)
    XCTAssertTrue(source.contains("extension CustomOuter.Item:"))
    XCTAssertTrue(source.contains("`class`"))
  }
}
