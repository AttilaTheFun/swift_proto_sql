import CSQLite
import Dispatch
import Foundation
import SwiftProtoSQL

/// One connection protected by a serial queue. Async operations run on that queue,
/// never blocking a Swift cooperative executor. All pointer access stays on the queue.
public final class SQLiteDriver: SynchronousDatabaseDriver, @unchecked Sendable {
  public let dialect = SQLDialect.sqlite
  private let queue = DispatchQueue(label: "swift_proto_sql.sqlite")
  private var connection: OpaquePointer?

  public init(path: String = ":memory:", busyTimeoutMilliseconds: Int32 = 5_000) throws {
    var handle: OpaquePointer?
    let code = sqlite3_open_v2(
      path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
    guard code == SQLITE_OK, let handle else {
      let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open SQLite"
      if let handle { sqlite3_close(handle) }
      throw SQLError.database(code: code, message: message)
    }
    connection = handle
    sqlite3_busy_timeout(handle, busyTimeoutMilliseconds)
  }
  deinit { if let connection { sqlite3_close_v2(connection) } }

  /// Closing waits for earlier queued operations. Later operations throw `.closed`.
  public func close() throws {
    try queue.sync {
      guard let connection else { return }
      let code = sqlite3_close(connection)
      guard code == SQLITE_OK else { throw error(code) }
      self.connection = nil
    }
  }
  public func executeSync(_ statement: SQLStatement) throws -> [SQLRow] {
    try queue.sync { try executeLocked(statement) }
  }
  public func execute(_ statement: SQLStatement) async throws -> [SQLRow] {
    try Task.checkCancellation()
    return try await withCheckedThrowingContinuation { continuation in
      queue.async { continuation.resume(with: Result { try self.executeLocked(statement) }) }
    }
  }
  private func error(_ code: Int32) -> SQLError {
    .database(
      code: code,
      message: connection.map { String(cString: sqlite3_errmsg($0)) } ?? "Closed connection")
  }
  private func executeLocked(_ query: SQLStatement) throws -> [SQLRow] {
    guard let connection else { throw SQLError.closed }
    var statement: OpaquePointer?
    let code = sqlite3_prepare_v2(connection, query.sql, -1, &statement, nil)
    guard code == SQLITE_OK, let statement else { throw error(code) }
    defer { sqlite3_finalize(statement) }
    guard sqlite3_bind_parameter_count(statement) == query.bindings.count else {
      throw SQLError.invalidRecord("SQL binding count mismatch")
    }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (offset, value) in query.bindings.enumerated() {
      let index = Int32(offset + 1)
      let result: Int32
      switch value {
      case .null: result = sqlite3_bind_null(statement, index)
      case .integer(let value): result = sqlite3_bind_int64(statement, index, value)
      case .real(let value): result = sqlite3_bind_double(statement, index, value)
      case .bool(let value): result = sqlite3_bind_int(statement, index, value ? 1 : 0)
      case .text(let value):
        result = value.utf8CString.withUnsafeBufferPointer {
          sqlite3_bind_text64(
            statement, index, $0.baseAddress, UInt64($0.count - 1), transient, UInt8(SQLITE_UTF8))
        }
      case .blob(let data):
        if data.isEmpty {
          result = sqlite3_bind_zeroblob(statement, index, 0)
        } else {
          result = data.withUnsafeBytes {
            sqlite3_bind_blob64(statement, index, $0.baseAddress, UInt64($0.count), transient)
          }
        }
      }
      guard result == SQLITE_OK else { throw error(result) }
    }
    var rows: [SQLRow] = []
    while true {
      let result = sqlite3_step(statement)
      if result == SQLITE_DONE { return rows }
      guard result == SQLITE_ROW else { throw error(result) }
      var row: SQLRow = [:]
      for i in 0..<sqlite3_column_count(statement) {
        let name = String(cString: sqlite3_column_name(statement, i))
        switch sqlite3_column_type(statement, i) {
        case SQLITE_INTEGER: row[name] = .integer(sqlite3_column_int64(statement, i))
        case SQLITE_FLOAT: row[name] = .real(sqlite3_column_double(statement, i))
        case SQLITE_TEXT:
          let count = Int(sqlite3_column_bytes(statement, i))
          let bytes = UnsafeBufferPointer(start: sqlite3_column_text(statement, i), count: count)
          row[name] = .text(String(decoding: bytes, as: UTF8.self))
        case SQLITE_BLOB:
          let count = Int(sqlite3_column_bytes(statement, i))
          row[name] = .blob(
            count == 0 ? Data() : Data(bytes: sqlite3_column_blob(statement, i)!, count: count))
        default: row[name] = .null
        }
      }
      rows.append(row)
    }
  }
}
