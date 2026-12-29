import Foundation
import SwiftProtoSQL
import SwiftSQL

/// SQLite through SwiftSQL (swift_sql): one connection, each statement
/// run with it to itself. Async operations run off the caller's executor, and
/// stop when their task is cancelled.
public final class SQLiteDriver: TransactionalDatabaseDriver {
  public let dialect = SQLDialect.sqlite
  private let database: Database

  public init(path: String = ":memory:", busyTimeoutMilliseconds: Int32 = 5_000) throws {
    database = try Self.translating {
      try Database(path: path, busyTimeout: .milliseconds(Int64(busyTimeoutMilliseconds)))
    }
  }

  private init(database: Database) {
    self.database = database
  }

  /// Later operations throw `.closed`.
  public func close() throws {
    database.close()
  }

  public func executeSync(_ statement: SQLStatement) throws -> [SQLRow] {
    try Self.translating { try database.withConnection { try Self.run(statement, on: $0) } }
  }

  public func execute(_ statement: SQLStatement) async throws -> [SQLRow] {
    do {
      return try await database.perform { try Self.run(statement, on: $0) }
    } catch let error as SQLiteError {
      throw SQLError(error)
    }
  }

  // `body`'s own operations take the database's lock again on this thread (it is recursive),
  // so they run on the connection the transaction is open on.
  @discardableResult
  public func transactionSync<T>(_ body: () throws -> T) throws -> T {
    try Self.translating { try database.transaction(.immediate) { _ in try body() } }
  }

  @discardableResult
  public func transaction<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    do {
      return try await database.perform { try $0.transaction(.immediate) { _ in try body() } }
    } catch let error as SQLiteError {
      throw SQLError(error)
    }
  }

  /// The whole database as one image (SQLite's own file format): what a host without
  /// a file system keeps in its own storage — a browser, say — and hands back to
  /// `init(image:)` the next time.
  public func image() throws -> Data {
    Data(try Self.translating { try database.serialize() })
  }

  /// An in-memory database restored from `image()`'s bytes (empty bytes: a new one).
  public convenience init(image: Data, busyTimeoutMilliseconds: Int32 = 5_000) throws {
    guard !image.isEmpty else {
      try self.init(path: ":memory:", busyTimeoutMilliseconds: busyTimeoutMilliseconds)
      return
    }
    self.init(database: try Self.translating { try Database(serialized: [UInt8](image)) })
  }

  private static func run(_ query: SQLStatement, on connection: Connection) throws -> [SQLRow] {
    try connection.prepare(query.sql) { statement in
      guard statement.parameterCount == query.bindings.count else {
        throw SQLError.invalidRecord("SQL binding count mismatch")
      }
      try statement.bind(arguments: query.bindings.map(\.sqliteValue))
      let names = statement.columnNames
      return try statement.rows { row in
        var out: SQLRow = [:]
        for (index, name) in names.enumerated() {
          switch row.value(index) {
          case .null: out[name] = .null
          case .integer(let value): out[name] = .integer(value)
          case .real(let value): out[name] = .real(value)
          case .text(let value): out[name] = .text(value)
          case .blob(let bytes): out[name] = .blob(Data(bytes))
          }
        }
        return out
      }
    }
  }

  private static func translating<T>(_ body: () throws -> T) throws -> T {
    do {
      return try body()
    } catch let error as SQLiteError {
      throw SQLError(error)
    }
  }
}

extension SQLError {
  /// SwiftSQL's error as this module's: `.closed`, or the database's code
  /// (the primary one, as SQLite reports it without extended codes) and message.
  init(_ error: SQLiteError) {
    self = error.isClosed ? .closed : .database(code: error.code, message: error.message)
  }
}

extension SQLValue {
  /// As SQLite stores it: a boolean as 1 or 0.
  fileprivate var sqliteValue: SQLiteValue {
    switch self {
    case .null: .null
    case .integer(let value): .integer(value)
    case .real(let value): .real(value)
    case .bool(let value): .integer(value ? 1 : 0)
    case .text(let value): .text(value)
    case .blob(let data): .blob([UInt8](data))
    }
  }
}
