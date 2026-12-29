/// Numbers for new records: 1, 2, 3 and on, each given once, also after the record that had
/// it is deleted. Kept in the database under `name`; several tables may share one.
public struct SQLSequence<Driver: TransactionalDatabaseDriver>: Sendable {
  public let name: String
  public let driver: Driver
  public init(_ name: String, driver: Driver) {
    self.name = name
    self.driver = driver
  }
  private var table: String { driver.dialect.quote("_swift_proto_sql_sequences") }

  /// The next number. Taken in the transaction that inserts its record, it is given again
  /// if that transaction is rolled back, and so leaves no gap.
  public func nextSync() throws -> Int64 {
    try change(
      "INSERT INTO \(table) (name, last) VALUES (?1, 1) ON CONFLICT (name) DO UPDATE SET last = last + 1 RETURNING last",
      [.text(name)])
  }

  /// Keeps every number up to `number` from being given: for records imported with theirs.
  /// Never lowers the sequence. Answers with the last number now taken.
  @discardableResult
  public func reserveSync(through number: Int64) throws -> Int64 {
    guard number >= 0 else { throw SQLError.invalidRecord("A sequence's numbers start at 1") }
    return try change(
      "INSERT INTO \(table) (name, last) VALUES (?1, ?2) ON CONFLICT (name) DO UPDATE SET last = max(last, excluded.last) RETURNING last",
      [.text(name), .integer(number)])
  }

  private func change(_ sql: String, _ bindings: [SQLValue]) throws -> Int64 {
    guard driver.dialect == .sqlite else {
      throw SQLError.invalidRecord("Sequences are SQLite's alone")
    }
    return try driver.transactionSync {
      _ = try driver.executeSync(
        SQLStatement(
          "CREATE TABLE IF NOT EXISTS \(table) (name TEXT PRIMARY KEY NOT NULL, last BIGINT NOT NULL)"
        ))
      let rows = try driver.executeSync(SQLStatement(sql, bindings: bindings))
      guard case .integer(let number)? = rows.first?["last"] else { throw SQLError.corruptRow }
      return number
    }
  }
}
