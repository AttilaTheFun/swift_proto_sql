import CSQLite
import Foundation
import SwiftProtoSQL

#if canImport(Dispatch)
  import Dispatch
#endif

/// One connection protected by a serial queue. Async operations run on that queue,
/// never blocking a Swift cooperative executor. All pointer access stays on the queue.
///
/// Where there is no Dispatch (single-threaded WebAssembly), there is one thread and
/// nothing to serialize: operations run where they are called.
public final class SQLiteDriver: SynchronousDatabaseDriver, @unchecked Sendable {
  public let dialect = SQLDialect.sqlite
  #if canImport(Dispatch)
    private let queue = DispatchQueue(label: "swift_proto_sql.sqlite")
  #endif
  private var connection: OpaquePointer?

  private func serialized<T>(_ body: () throws -> T) rethrows -> T {
    #if canImport(Dispatch)
      return try queue.sync(execute: body)
    #else
      return try body()
    #endif
  }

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
    try serialized {
      guard let connection else { return }
      let code = sqlite3_close(connection)
      guard code == SQLITE_OK else { throw error(code) }
      self.connection = nil
    }
  }
  public func executeSync(_ statement: SQLStatement) throws -> [SQLRow] {
    try serialized { try executeLocked(statement) }
  }
  public func execute(_ statement: SQLStatement) async throws -> [SQLRow] {
    try Task.checkCancellation()
    #if canImport(Dispatch)
      return try await withCheckedThrowingContinuation { continuation in
        queue.async { continuation.resume(with: Result { try self.executeLocked(statement) }) }
      }
    #else
      return try executeLocked(statement)
    #endif
  }

  /// The whole database as one image (SQLite's own file format): what a host without
  /// a file system keeps in its own storage — a browser, say — and hands back to
  /// `init(image:)` the next time.
  public func image() throws -> Data {
    try serialized {
      guard let connection else { throw SQLError.closed }
      var size: sqlite3_int64 = 0
      guard let bytes = sqlite3_serialize(connection, "main", &size, 0) else {
        // An empty database has no pages yet.
        return Data()
      }
      defer { sqlite3_free(bytes) }
      return Data(bytes: bytes, count: Int(size))
    }
  }

  /// An in-memory database restored from `image()`'s bytes (empty bytes: a new one).
  public convenience init(image: Data, busyTimeoutMilliseconds: Int32 = 5_000) throws {
    try self.init(path: ":memory:", busyTimeoutMilliseconds: busyTimeoutMilliseconds)
    guard !image.isEmpty else { return }
    try serialized {
      guard let connection else { throw SQLError.closed }
      // SQLite takes ownership of a buffer from its own allocator and may grow it.
      guard let buffer = sqlite3_malloc64(UInt64(image.count)) else {
        throw SQLError.database(code: SQLITE_NOMEM, message: "Out of memory")
      }
      image.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: image.count)
      let code = sqlite3_deserialize(
        connection, "main", buffer.assumingMemoryBound(to: UInt8.self),
        sqlite3_int64(image.count), sqlite3_int64(image.count),
        UInt32(SQLITE_DESERIALIZE_FREEONCLOSE | SQLITE_DESERIALIZE_RESIZEABLE))
      guard code == SQLITE_OK else { throw error(code) }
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
