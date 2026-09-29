import Foundation
import SwiftProtoSQL
import SwiftProtoSQLSQLite
import SwiftProtobuf
import XCTest

final class RuntimeTests: XCTestCase {
  private func account(_ id: String = "alice") -> Example_Account {
    var value = Example_Account()
    value.id = id
    value.email = id + "@example.com"
    value.balance = .max
    value.active = true
    value.avatar = Data([0, 1, 255])
    value.tags = ["swift", "sql"]
    value.metadata = ["nested": "retained"]
    value.phone = "123"
    return value
  }
  func testImageRestoresAnInMemoryDatabase() throws {
    // No image yet (a first launch) is a new database.
    XCTAssertNoThrow(try SQLiteDriver(image: Data()).executeSync(SQLStatement("SELECT 1")))
    let first = try SQLiteDriver()
    let repo = Example_Account.Repository(driver: first)
    try repo.createTableSync()
    try repo.insertSync(account("alice"))
    try repo.insertSync(account("bob"))
    let image = try first.image()
    try first.close()
    XCTAssertFalse(image.isEmpty)
    // A restored database carries on: the rows are there, and it takes more.
    let second = try SQLiteDriver(image: image)
    defer { try? second.close() }
    let restored = Example_Account.Repository(driver: second)
    XCTAssertEqual(try restored.findSync(id: "alice"), account("alice"))
    try restored.insertSync(account("carol"))
    XCTAssertEqual(try restored.selectSync().map(\.id), ["alice", "bob", "carol"])
  }
  func testSyncCRUDAndLosslessPayload() throws {
    let driver = try SQLiteDriver()
    defer { try? driver.close() }
    let repo = Example_Account.Repository(driver: driver)
    try repo.createTableSync()
    // Field 100, varint 42: an unknown field must survive persistence.
    var bytes = try account().serializedData()
    bytes.append(contentsOf: [0xA0, 0x06, 42])
    var value = try Example_Account(serializedBytes: bytes)
    try repo.insertSync(value)
    let loaded = try XCTUnwrap(repo.findSync(id: value.id))
    XCTAssertEqual(loaded, value)
    XCTAssertFalse(loaded.hasDisplayName)
    XCTAssertEqual(loaded.unknownFields, value.unknownFields)
    XCTAssertThrowsError(try repo.insertSync(value))
    value.displayName = ""
    value.avatar = Data()
    value.balance = .min
    value.email = "quote' OR 1=1 --\0@example.com"
    XCTAssertTrue(try repo.updateSync(value))
    XCTAssertEqual(try repo.findSync(id: value.id), value)
    let predicate = Example_Account.SQLColumns.email.equals(value.email)
      .and(Example_Account.SQLColumns.displayName.equals(""))
    XCTAssertEqual(try repo.selectSync(where: predicate), [value])
    XCTAssertEqual(
      try repo.selectSync(where: Example_Account.SQLColumns.displayName.equals(nil)), [])
    XCTAssertTrue(try repo.deleteSync(id: value.id))
    XCTAssertFalse(try repo.deleteSync(id: value.id))
    XCTAssertFalse(try repo.updateSync(value))
    XCTAssertNil(try repo.findSync(id: value.id))
  }
  func testNullPredicatesAndUniqueConstraint() throws {
    let driver = try SQLiteDriver()
    let repo = Example_Account.Repository(driver: driver)
    try repo.createTableSync()
    let first = account()
    var second = account("bob")
    second.email = first.email
    try repo.insertSync(first)
    XCTAssertThrowsError(try repo.insertSync(second))
    XCTAssertEqual(
      try repo.selectSync(where: Example_Account.SQLColumns.displayName.equals(nil)), [first])
    XCTAssertThrowsError(try repo.selectSync(limit: 0))
    XCTAssertThrowsError(try repo.selectSync(limit: -1))
    try driver.close()
    XCTAssertThrowsError(try repo.findSync(id: first.id))
  }
  func testAsyncCRUDAndConcurrentAccess() async throws {
    let driver = try SQLiteDriver()
    let repo = Example_Account.Repository(driver: driver)
    try await repo.createTable()
    try await withThrowingTaskGroup(of: Void.self) { group in
      for i in 0..<100 {
        var value = Example_Account()
        value.id = "id-\(i)"
        value.email = "\(i)@example.com"
        let record = value
        group.addTask { try await repo.insert(record) }
      }
      try await group.waitForAll()
    }
    let all = try await repo.select(limit: 200)
    XCTAssertEqual(all.count, 100)
    var changed = try XCTUnwrap(all.first)
    changed.displayName = "Changed"
    let updated = try await repo.update(changed)
    XCTAssertTrue(updated)
    let found = try await repo.find(id: changed.id)
    XCTAssertEqual(found, changed)
    let deleted = try await repo.delete(id: changed.id)
    XCTAssertTrue(deleted)
    let missing = try await repo.find(id: changed.id)
    XCTAssertNil(missing)
  }
  func testFilePersistence() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: path) }
    let first = try SQLiteDriver(path: path)
    let record = account()
    try Example_Account.Repository(driver: first).createTableSync()
    try Example_Account.Repository(driver: first).insertSync(record)
    try first.close()
    let second = try SQLiteDriver(path: path)
    XCTAssertEqual(try Example_Account.Repository(driver: second).findSync(id: record.id), record)
    try second.close()
  }
  func testDialectAndBoundValues() throws {
    struct Recorder: DatabaseDriver {
      let dialect = SQLDialect.postgres
      func execute(_ statement: SQLStatement) async throws -> [SQLRow] { [] }
    }
    let repo = SQLRepository<Example_Account, Recorder>(driver: Recorder())
    let record = account("Robert'); DROP TABLE accounts;--")
    let insert = try repo.insertStatement(record)
    XCTAssertFalse(insert.sql.contains(record.id))
    XCTAssertEqual(insert.bindings.first, .text(record.id))
    XCTAssertTrue(insert.sql.contains("$1"))
    XCTAssertTrue(repo.createTableStatement().sql.contains("BYTEA"))
    let select = try repo.selectStatement(
      where: Example_Account.SQLColumns.id.equals(record.id), limit: 2)
    XCTAssertEqual(select.bindings, [.text(record.id), .integer(2)])
    XCTAssertTrue(select.sql.hasSuffix("LIMIT $2"))
    XCTAssertEqual(SQLDialect.sqlite.quote("a\"b"), "\"a\"\"b\"")
  }
}
