import Foundation
import PostgresNIO
import SwiftProtoSQL
import SwiftProtoSQLPostgres
import XCTest

final class PostgresTests: XCTestCase {
  func testLivePostgresCRUD() async throws {
    guard
      let port = ProcessInfo.processInfo.environment["SWIFT_PROTO_SQL_POSTGRES_PORT"].flatMap(
        Int.init)
    else {
      throw XCTSkip("Set SWIFT_PROTO_SQL_POSTGRES_PORT to run against a disposable local database")
    }
    let client = PostgresClient(
      configuration: .init(
        host: "127.0.0.1", port: port,
        username: ProcessInfo.processInfo.environment["SWIFT_PROTO_SQL_POSTGRES_USER"]
          ?? "postgres",
        password: ProcessInfo.processInfo.environment["SWIFT_PROTO_SQL_POSTGRES_PASSWORD"],
        database: "postgres", tls: .disable
      ))
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { await client.run() }
      defer { group.cancelAll() }
      let driver = PostgresDriver(client: client)
      // The async-generated repository accepts the async-only PostgresDriver.
      let repo = Example_AsyncAccount.Repository(driver: driver)
      _ = try await driver.execute(SQLStatement("DROP TABLE IF EXISTS async_accounts"))
      try await repo.createTable()
      var record = Example_AsyncAccount()
      record.id = .max
      record.name = "O'Reilly'); DROP TABLE async_accounts;--"
      record.active = true
      record.score = 1.25
      record.data = Data([0, 255])
      record.tags = ["nested", "retained"]
      try await repo.insert(record)
      let found = try await repo.find(id: record.id)
      XCTAssertEqual(found, record)
      let nullRows = try await repo.select(
        where: Example_AsyncAccount.SQLColumns.nickname.equals(nil))
      XCTAssertEqual(nullRows, [record])
      let boolRows = try await repo.select(
        where: Example_AsyncAccount.SQLColumns.active.equals(true))
      XCTAssertEqual(boolRows, [record])
      record.name = "updated"
      record.nickname = ""
      record.data = Data()
      let updated = try await repo.update(record)
      XCTAssertTrue(updated)
      let changed = try await repo.find(id: record.id)
      XCTAssertEqual(changed, record)
      let deleted = try await repo.delete(id: record.id)
      XCTAssertTrue(deleted)
      let deletedAgain = try await repo.delete(id: record.id)
      XCTAssertFalse(deletedAgain)
      let missing = try await repo.find(id: record.id)
      XCTAssertNil(missing)
      _ = try await driver.execute(SQLStatement("DROP TABLE async_accounts"))
    }
  }
}
