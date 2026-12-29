import Foundation
import SwiftProtoSQL
import SwiftProtoSQLSQLite
import XCTest

final class TransactionTests: XCTestCase {
  private struct Stop: Error {}
  private func account(_ id: String, balance: Int64 = 0) -> Example_Account {
    var value = Example_Account()
    value.id = id
    value.email = id + "@example.com"
    value.balance = balance
    return value
  }
  private func database(path: String = ":memory:") throws -> (
    SQLiteDriver, Example_Account.Repository<SQLiteDriver>
  ) {
    let driver = try SQLiteDriver(path: path)
    let accounts = Example_Account.Repository(driver: driver)
    try accounts.createTableSync()
    return (driver, accounts)
  }

  func testCommitsTogetherOrNotAtAll() throws {
    let (driver, accounts) = try database()
    let others = Example_SyncAccount.Repository(driver: driver)
    try others.createTableSync()
    var other = Example_SyncAccount()
    other.id = 1
    let count = try driver.transactionSync {
      try accounts.insertSync(account("alice"))
      try others.insertSync(other)
      return try accounts.selectSync().count
    }
    XCTAssertEqual(count, 1)
    XCTAssertThrowsError(
      try driver.transactionSync {
        try accounts.deleteSync(id: "alice")
        try others.deleteSync(id: 1)
        throw Stop()
      }
    ) { XCTAssertTrue($0 is Stop) }
    XCTAssertEqual(try accounts.findSync(id: "alice"), account("alice"))
    XCTAssertEqual(try others.findSync(id: 1), other)
    // The database's own error undoes what came before it, and is this module's.
    XCTAssertThrowsError(
      try driver.transactionSync {
        try accounts.insertSync(account("bob"))
        try accounts.insertSync(account("alice"))
      }
    ) { error in
      guard case SQLError.database = error else { return XCTFail("\(error)") }
    }
    XCTAssertEqual(try accounts.selectSync().map(\.id), ["alice"])
  }

  func testInnerTransactionIsUndoneAlone() throws {
    let (driver, accounts) = try database()
    try driver.transactionSync {
      try accounts.insertSync(account("alice"))
      try? driver.transactionSync {
        try accounts.insertSync(account("bob"))
        throw Stop()
      }
      try accounts.insertSync(account("carol"))
    }
    XCTAssertEqual(try accounts.selectSync().map(\.id), ["alice", "carol"])
  }

  func testConcurrentTransactionsLoseNoUpdate() async throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: path) }
    // Two connections, as two processes would have.
    let (first, accounts) = try database(path: path)
    let second = try SQLiteDriver(path: path)
    try accounts.insertSync(account("alice"))
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0..<100 {
        let driver = index.isMultiple(of: 2) ? first : second
        group.addTask {
          try await driver.transaction {
            let accounts = Example_Account.Repository(driver: driver)
            guard var value = try accounts.findSync(id: "alice") else { throw Stop() }
            value.balance += 1
            try accounts.updateSync(value)
          }
        }
      }
      try await group.waitForAll()
    }
    XCTAssertEqual(try accounts.findSync(id: "alice")?.balance, 100)
  }

  func testAsyncTransactionRollsBackAndReportsClosed() async throws {
    let (driver, accounts) = try database()
    let value = account("alice")
    do {
      try await driver.transaction {
        try accounts.insertSync(value)
        throw Stop()
      }
      XCTFail("committed")
    } catch is Stop {}
    XCTAssertEqual(try accounts.selectSync(), [])
    try driver.close()
    do {
      try await driver.transaction {}
      XCTFail("ran")
    } catch { XCTAssertEqual(error as? SQLError, .closed) }
    XCTAssertThrowsError(try driver.transactionSync {}) {
      XCTAssertEqual($0 as? SQLError, .closed)
    }
  }

  func testOrderAndComparison() throws {
    typealias Columns = Example_Account.SQLColumns
    let (_, accounts) = try database()
    for (id, balance) in [("d", 1), ("a", 2), ("c", 2), ("b", 3)] as [(String, Int64)] {
      try accounts.insertSync(account(id, balance: balance))
    }
    // Equal balances come by primary key.
    XCTAssertEqual(
      try accounts.selectSync(orderBy: [Columns.balance.descending]).map(\.id),
      ["b", "a", "c", "d"])
    XCTAssertEqual(
      try accounts.selectSync(orderBy: [Columns.balance.ascending, Columns.id.descending]).map(\.id),
      ["d", "c", "a", "b"])
    XCTAssertEqual(
      try accounts.selectSync(
        where: Columns.balance.greaterThan(1).and(Columns.balance.lessThan(3)),
        orderBy: [Columns.balance.ascending], limit: 1
      ).map(\.id), ["a"])
    XCTAssertEqual(try accounts.selectSync(where: Columns.displayName.greaterThan("")), [])
    XCTAssertThrowsError(try accounts.selectSync(orderBy: [], limit: 0))
    XCTAssertEqual(try accounts.selectSync().map(\.id), ["a", "b", "c", "d"])
  }

  func testSequence() throws {
    let (driver, accounts) = try database()
    let numbers = SQLSequence("accounts", driver: driver)
    XCTAssertEqual(try numbers.nextSync(), 1)
    XCTAssertEqual(try SQLSequence("others", driver: driver).nextSync(), 1)
    try driver.transactionSync { try accounts.insertSync(account("\(numbers.nextSync())")) }
    try accounts.deleteSync(id: "2")
    XCTAssertEqual(try numbers.nextSync(), 3)
    // Rolled back with its record, a number is given again.
    XCTAssertThrowsError(
      try driver.transactionSync {
        XCTAssertEqual(try numbers.nextSync(), 4)
        throw Stop()
      })
    XCTAssertEqual(try numbers.nextSync(), 4)
    XCTAssertEqual(try numbers.reserveSync(through: 40), 40)
    XCTAssertEqual(try numbers.reserveSync(through: 7), 40)
    XCTAssertEqual(try numbers.nextSync(), 41)
    XCTAssertThrowsError(try numbers.reserveSync(through: -1))
  }
}
