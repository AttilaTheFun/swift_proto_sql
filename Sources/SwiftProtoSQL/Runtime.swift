import Foundation
import SwiftProtobuf

public enum SQLValue: Sendable, Equatable {
  case null
  case integer(Int64)
  case real(Double)
  case text(String)
  case blob(Data)
  case bool(Bool)
}

public protocol SQLValueConvertible: Sendable {
  var sqlValue: SQLValue { get }
}
extension String: SQLValueConvertible { public var sqlValue: SQLValue { .text(self) } }
extension Int64: SQLValueConvertible { public var sqlValue: SQLValue { .integer(self) } }
extension Int32: SQLValueConvertible { public var sqlValue: SQLValue { .integer(Int64(self)) } }
extension UInt32: SQLValueConvertible { public var sqlValue: SQLValue { .integer(Int64(self)) } }
extension Double: SQLValueConvertible { public var sqlValue: SQLValue { .real(self) } }
extension Float: SQLValueConvertible { public var sqlValue: SQLValue { .real(Double(self)) } }
extension Bool: SQLValueConvertible { public var sqlValue: SQLValue { .bool(self) } }
extension Data: SQLValueConvertible { public var sqlValue: SQLValue { .blob(self) } }
extension Optional: SQLValueConvertible where Wrapped: SQLValueConvertible {
  public var sqlValue: SQLValue { self?.sqlValue ?? .null }
}

public enum SQLDialect: Sendable {
  case sqlite, postgres
  public func placeholder(_ index: Int) -> String { self == .postgres ? "$\(index)" : "?\(index)" }
  public func quote(_ identifier: String) -> String {
    "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }
}

public struct SQLStatement: Sendable {
  public let sql: String
  public let bindings: [SQLValue]
  public init(_ sql: String, bindings: [SQLValue] = []) {
    self.sql = sql
    self.bindings = bindings
  }
}
public typealias SQLRow = [String: SQLValue]

/// Implementations must permit concurrent callers and return owned, Sendable values.
public protocol DatabaseDriver: Sendable {
  var dialect: SQLDialect { get }
  func execute(_ statement: SQLStatement) async throws -> [SQLRow]
}

/// A real blocking implementation, never a semaphore bridge to an async driver.
public protocol SynchronousDatabaseDriver: DatabaseDriver {
  func executeSync(_ statement: SQLStatement) throws -> [SQLRow]
}

public enum SQLError: Error, Sendable, Equatable {
  case invalidLimit
  case invalidRecord(String)
  case corruptRow
  case database(code: Int32, message: String)
  case closed
}

public enum SQLColumnType: Sendable {
  case integer, real, text, blob, bool
  func name(in dialect: SQLDialect) -> String {
    switch self {
    case .integer: "BIGINT"
    case .real: dialect == .postgres ? "DOUBLE PRECISION" : "REAL"
    case .text: "TEXT"
    case .blob: dialect == .postgres ? "BYTEA" : "BLOB"
    case .bool: "BOOLEAN"
    }
  }
}
public struct SQLColumnDefinition: Sendable {
  public let name: String
  public let type: SQLColumnType
  public let nullable: Bool
  public let unique: Bool
  public init(_ name: String, type: SQLColumnType, nullable: Bool = false, unique: Bool = false) {
    self.name = name
    self.type = type
    self.nullable = nullable
    self.unique = unique
  }
}

/// Generated conformance. The payload is authoritative; projected columns are updated atomically with it.
public protocol SQLRecord: SwiftProtobuf.Message {
  associatedtype ID: SQLValueConvertible
  static var sqlTable: String { get }
  static var sqlPrimaryKey: String { get }
  static var sqlColumns: [SQLColumnDefinition] { get }
  var sqlID: ID { get }
  var sqlValues: [SQLValue] { get }
}

public struct SQLColumn<Record: SQLRecord, Value: SQLValueConvertible>: Sendable {
  public let name: String
  public init(_ name: String) { self.name = name }
  public func equals(_ value: Value) -> SQLPredicate<Record> {
    .init(node: .equal(name, value.sqlValue))
  }
  /// Rows whose value is greater; never one that is NULL.
  public func greaterThan(_ value: Value) -> SQLPredicate<Record> {
    .init(node: .compare(name, ">", value.sqlValue))
  }
  /// Rows whose value is less; never one that is NULL.
  public func lessThan(_ value: Value) -> SQLPredicate<Record> {
    .init(node: .compare(name, "<", value.sqlValue))
  }
  public var ascending: SQLOrder<Record> { .init(column: name, descending: false) }
  public var descending: SQLOrder<Record> { .init(column: name, descending: true) }
}

/// One column to order a selection by: `SQLColumns.revision.descending`.
public struct SQLOrder<Record: SQLRecord>: Sendable {
  let column: String
  let descending: Bool
}
public struct SQLPredicate<Record: SQLRecord>: Sendable {
  indirect enum Node: Sendable {
    case equal(String, SQLValue)
    case compare(String, String, SQLValue)
    case and(Node, Node)
    case or(Node, Node)
  }
  let node: Node
  public func and(_ other: Self) -> Self { .init(node: .and(node, other.node)) }
  public func or(_ other: Self) -> Self { .init(node: .or(node, other.node)) }
  func render(_ dialect: SQLDialect, bindings: inout [SQLValue]) -> String {
    func visit(_ node: Node) -> String {
      switch node {
      case .equal(let name, let value):
        if value == .null { return "\(dialect.quote(name)) IS NULL" }
        bindings.append(value)
        return "\(dialect.quote(name)) = \(dialect.placeholder(bindings.count))"
      case .compare(let name, let comparison, let value):
        bindings.append(value)
        return "\(dialect.quote(name)) \(comparison) \(dialect.placeholder(bindings.count))"
      case .and(let a, let b): return "(\(visit(a)) AND \(visit(b)))"
      case .or(let a, let b): return "(\(visit(a)) OR \(visit(b)))"
      }
    }
    return visit(node)
  }
}

/// Shared SQL construction; generated repositories control which API surface is exposed.
public struct SQLRepository<Record: SQLRecord, Driver: DatabaseDriver>: Sendable {
  public let driver: Driver
  public init(driver: Driver) { self.driver = driver }
  private var d: SQLDialect { driver.dialect }
  private var table: String { d.quote(Record.sqlTable) }
  private var key: String { d.quote(Record.sqlPrimaryKey) }
  private var payload: String { d.quote("_proto_payload") }

  public func createTableStatement() -> SQLStatement { createTableStatement(named: Record.sqlTable) }
  func createTableStatement(named name: String) -> SQLStatement {
    var columns = Record.sqlColumns.map { column in
      let constraints =
        column.name == Record.sqlPrimaryKey
        ? " PRIMARY KEY NOT NULL"
        : (column.nullable ? "" : " NOT NULL") + (column.unique ? " UNIQUE" : "")
      return "\(d.quote(column.name)) \(column.type.name(in: d))\(constraints)"
    }
    columns.append("\(payload) \(SQLColumnType.blob.name(in: d)) NOT NULL")
    return SQLStatement("CREATE TABLE IF NOT EXISTS \(d.quote(name)) (\(columns.joined(separator: ", ")))")
  }
  public func insertStatement(_ record: Record) throws -> SQLStatement {
    try insertStatement(record, into: Record.sqlTable)
  }
  func insertStatement(_ record: Record, into name: String) throws -> SQLStatement {
    let values = try values(record)
    let columns = Record.sqlColumns.map { d.quote($0.name) } + [payload]
    let placeholders = values.indices.map { d.placeholder($0 + 1) }
    return SQLStatement(
      "INSERT INTO \(d.quote(name)) (\(columns.joined(separator: ", "))) VALUES (\(placeholders.joined(separator: ", ")))",
      bindings: values)
  }
  public func updateStatement(_ record: Record) throws -> SQLStatement {
    var values = try values(record)
    let columns = Record.sqlColumns.map { d.quote($0.name) } + [payload]
    let assignments = columns.enumerated().map { "\($0.element) = \(d.placeholder($0.offset + 1))" }
    values.append(record.sqlID.sqlValue)
    return SQLStatement(
      "UPDATE \(table) SET \(assignments.joined(separator: ", ")) WHERE \(key) = \(d.placeholder(values.count)) RETURNING \(key)",
      bindings: values)
  }
  public func deleteStatement(id: Record.ID) -> SQLStatement {
    SQLStatement(
      "DELETE FROM \(table) WHERE \(key) = \(d.placeholder(1)) RETURNING \(key)",
      bindings: [id.sqlValue])
  }
  public func findStatement(id: Record.ID) -> SQLStatement {
    SQLStatement(
      "SELECT \(payload) FROM \(table) WHERE \(key) = \(d.placeholder(1))", bindings: [id.sqlValue])
  }
  public func selectStatement(where predicate: SQLPredicate<Record>? = nil, limit: Int = 100) throws
    -> SQLStatement
  {
    try selectStatement(where: predicate, orderBy: [], limit: limit)
  }
  /// Ordered by `order`, first column first; rows equal in all of them by primary key.
  public func selectStatement(
    where predicate: SQLPredicate<Record>? = nil, orderBy order: [SQLOrder<Record>],
    limit: Int = 100
  ) throws -> SQLStatement {
    guard limit > 0 else { throw SQLError.invalidLimit }
    var bindings: [SQLValue] = []
    let clause = predicate.map { " WHERE " + $0.render(d, bindings: &bindings) } ?? ""
    bindings.append(.integer(Int64(limit)))
    let ordering = order.map { d.quote($0.column) + ($0.descending ? " DESC" : "") } + [key]
    return SQLStatement(
      "SELECT \(payload) FROM \(table)\(clause) ORDER BY \(ordering.joined(separator: ", ")) LIMIT \(d.placeholder(bindings.count))",
      bindings: bindings)
  }
  private func values(_ record: Record) throws -> [SQLValue] {
    guard record.sqlValues.count == Record.sqlColumns.count else {
      throw SQLError.invalidRecord("Column/value count mismatch")
    }
    return try record.sqlValues + [.blob(record.serializedData())]
  }
  public func decode(_ rows: [SQLRow]) throws -> [Record] {
    try rows.map {
      guard case .blob(let data)? = $0["_proto_payload"] else { throw SQLError.corruptRow }
      return try Record(serializedBytes: data)
    }
  }
  public func createTable() async throws { _ = try await driver.execute(createTableStatement()) }
  public func insert(_ record: Record) async throws {
    _ = try await driver.execute(insertStatement(record))
  }
  public func find(id: Record.ID) async throws -> Record? {
    try decode(await driver.execute(findStatement(id: id))).first
  }
  public func select(where predicate: SQLPredicate<Record>? = nil, limit: Int = 100) async throws
    -> [Record]
  {
    try decode(await driver.execute(selectStatement(where: predicate, limit: limit)))
  }
  public func select(
    where predicate: SQLPredicate<Record>? = nil, orderBy order: [SQLOrder<Record>],
    limit: Int = 100
  ) async throws -> [Record] {
    try decode(
      await driver.execute(selectStatement(where: predicate, orderBy: order, limit: limit)))
  }
  @discardableResult public func update(_ record: Record) async throws -> Bool {
    try await !driver.execute(updateStatement(record)).isEmpty
  }
  @discardableResult public func delete(id: Record.ID) async throws -> Bool {
    try await !driver.execute(deleteStatement(id: id)).isEmpty
  }
}
extension SQLRepository where Driver: SynchronousDatabaseDriver {
  public func createTableSync() throws { _ = try driver.executeSync(createTableStatement()) }
  public func insertSync(_ record: Record) throws {
    _ = try driver.executeSync(insertStatement(record))
  }
  public func findSync(id: Record.ID) throws -> Record? {
    try decode(driver.executeSync(findStatement(id: id))).first
  }
  public func selectSync(where predicate: SQLPredicate<Record>? = nil, limit: Int = 100) throws
    -> [Record]
  {
    try decode(driver.executeSync(selectStatement(where: predicate, limit: limit)))
  }
  public func selectSync(
    where predicate: SQLPredicate<Record>? = nil, orderBy order: [SQLOrder<Record>],
    limit: Int = 100
  ) throws -> [Record] {
    try decode(driver.executeSync(selectStatement(where: predicate, orderBy: order, limit: limit)))
  }
  @discardableResult public func updateSync(_ record: Record) throws -> Bool {
    try !driver.executeSync(updateStatement(record)).isEmpty
  }
  @discardableResult public func deleteSync(id: Record.ID) throws -> Bool {
    try !driver.executeSync(deleteStatement(id: id)).isEmpty
  }
}
