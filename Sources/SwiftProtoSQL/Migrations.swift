/// One change to a database made by an earlier version of an application, run once in it.
public struct SQLMigration<Driver: TransactionalDatabaseDriver>: Sendable {
  public let name: String
  let change: @Sendable (Driver) throws -> Void
  /// `name` is recorded in the database: never change it once released.
  public init(_ name: String, _ change: @escaping @Sendable (Driver) throws -> Void) {
    self.name = name
    self.change = change
  }
}

public enum SQLMigrationError: Error, Sendable, Equatable {
  /// Two migrations have this name.
  case duplicateName(String)
  /// The database has had `found` where the application lists `expected`, or nothing: a
  /// newer version made it, or the list was reordered. Nothing was changed.
  case unexpectedHistory(found: String, expected: String?)
}

extension TransactionalDatabaseDriver {
  /// Runs those of `migrations` the database has not had, in order, in one transaction: if
  /// one throws, the database stays as it was. Answers with the names of those it ran.
  /// Released migrations stay in the list, in place; new ones go at its end.
  @discardableResult
  public func migrateSync(_ migrations: [SQLMigration<Self>]) throws -> [String] {
    var names = Set<String>()
    for migration in migrations where !names.insert(migration.name).inserted {
      throw SQLMigrationError.duplicateName(migration.name)
    }
    let table = dialect.quote("_swift_proto_sql_migrations")
    return try transactionSync {
      _ = try executeSync(
        SQLStatement(
          "CREATE TABLE IF NOT EXISTS \(table) (position BIGINT PRIMARY KEY NOT NULL, name TEXT NOT NULL UNIQUE)"
        ))
      let applied = try executeSync(SQLStatement("SELECT name FROM \(table) ORDER BY position"))
        .map { row in
          guard case .text(let name)? = row["name"] else { throw SQLError.corruptRow }
          return name
        }
      for (index, name) in applied.enumerated() {
        let expected = index < migrations.count ? migrations[index].name : nil
        guard name == expected else {
          throw SQLMigrationError.unexpectedHistory(found: name, expected: expected)
        }
      }
      for (index, migration) in migrations.enumerated().dropFirst(applied.count) {
        try migration.change(self)
        _ = try executeSync(
          SQLStatement(
            "INSERT INTO \(table) (position, name) VALUES (\(dialect.placeholder(1)), \(dialect.placeholder(2)))",
            bindings: [.integer(Int64(index)), .text(migration.name)]))
      }
      return migrations.dropFirst(applied.count).map(\.name)
    }
  }
}

extension SQLRepository where Driver: TransactionalDatabaseDriver {
  /// Makes the table again as the message's annotations now describe it, its records kept:
  /// for a migration, after a column was added, removed or renamed, or its constraints
  /// changed. Every column is written from the payload, so a field that was stored but had
  /// no column gets its values. Creates the table if it is missing. Throws, changing
  /// nothing, when a record breaks a new constraint.
  ///
  /// Indexes and triggers made by hand go with the old table: make them again after it. So
  /// would rows elsewhere that a hand-made cascading foreign key ties to it.
  public func rebuildTableSync() throws {
    guard driver.dialect == .sqlite else {
      throw SQLError.invalidRecord("Only SQLite tables can be rebuilt")
    }
    let name = Record.sqlTable
    let old = driver.dialect.quote(name)
    let temporary = "_swift_proto_sql_new_" + name
    try driver.transactionSync {
      let exists = try !driver.executeSync(
        SQLStatement(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1 COLLATE NOCASE",
          bindings: [.text(name)])
      ).isEmpty
      guard exists else { return try createTableSync() }
      _ = try driver.executeSync(createTableStatement(named: temporary))
      var last = Int64.min
      while true {
        let rows = try driver.executeSync(
          SQLStatement(
            "SELECT _rowid_ AS _row, _proto_payload FROM \(old) WHERE _rowid_ > ?1 ORDER BY _rowid_ LIMIT 200",
            bindings: [.integer(last)]))
        for (row, record) in zip(rows, try decode(rows)) {
          guard case .integer(let id)? = row["_row"] else { throw SQLError.corruptRow }
          last = id
          _ = try driver.executeSync(insertStatement(record, into: temporary))
        }
        if rows.isEmpty { break }
      }
      _ = try driver.executeSync(SQLStatement("DROP TABLE \(old)"))
      _ = try driver.executeSync(
        SQLStatement("ALTER TABLE \(driver.dialect.quote(temporary)) RENAME TO \(old)"))
    }
  }
}
