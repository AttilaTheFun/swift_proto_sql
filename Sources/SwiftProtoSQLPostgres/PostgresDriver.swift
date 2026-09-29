import Foundation
import PostgresNIO
import SwiftProtoSQL

/// Async-only PostgreSQL driver. The caller owns the client's run()/shutdown scope.
public struct PostgresDriver: DatabaseDriver {
  public let dialect = SQLDialect.postgres
  public let client: PostgresClient
  public init(client: PostgresClient) { self.client = client }

  public func execute(_ statement: SQLStatement) async throws -> [SQLRow] {
    try Task.checkCancellation()
    var bindings = PostgresBindings()
    for value in statement.bindings {
      switch value {
      case .null: bindings.appendNull()
      case .integer(let value): bindings.append(value)
      case .real(let value): bindings.append(value)
      case .text(let value): bindings.append(value)
      case .bool(let value): bindings.append(value)
      case .blob(let value): try bindings.append(value)
      }
    }
    let result = try await client.query(PostgresQuery(unsafeSQL: statement.sql, binds: bindings))
    var rows: [SQLRow] = []
    for try await postgresRow in result {
      var row: SQLRow = [:]
      for cell in postgresRow {
        if cell.bytes == nil {
          row[cell.columnName] = .null
          continue
        }
        switch cell.dataType {
        case .int2, .int4, .int8: row[cell.columnName] = .integer(try cell.decode(Int64.self))
        case .float4, .float8: row[cell.columnName] = .real(try cell.decode(Double.self))
        case .bytea: row[cell.columnName] = .blob(try cell.decode(Data.self))
        case .bool: row[cell.columnName] = .bool(try cell.decode(Bool.self))
        default: row[cell.columnName] = .text(try cell.decode(String.self))
        }
      }
      rows.append(row)
    }
    return rows
  }
}
