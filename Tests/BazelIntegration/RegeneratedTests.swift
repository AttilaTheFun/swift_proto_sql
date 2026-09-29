import AccountProto
import AsyncAccountProto
import Foundation
import NamingProto
import SwiftProtoSQLSQLite
import SyncAccountProto
import XCTest

final class RegeneratedTests: XCTestCase {
  func testNestedNamesAndScalarProjection() throws {
    let driver = try SQLiteDriver()
    let repo = CustomOuter.Item.Repository(driver: driver)
    try repo.createTableSync()
    var value = CustomOuter.Item()
    value.class = "keyword"
    value.signedValue = .min
    value.unsignedValue = .max
    value.ratio = 1.25
    value.fullWidth = .max
    value.state = .UNRECOGNIZED(99)
    try repo.insertSync(value)
    XCTAssertEqual(try repo.findSync(id: value.class), value)
    XCTAssertEqual(
      try repo.selectSync(where: CustomOuter.Item.SQLColumns.data.equals(nil)), [value])
    value.data = Data()
    XCTAssertTrue(try repo.updateSync(value))
    XCTAssertEqual(
      try repo.selectSync(where: CustomOuter.Item.SQLColumns.data.equals(Data())), [value])
  }
  func testFreshBazelGeneratedBindings() async throws {
    let driver = try SQLiteDriver()
    let both = Example_Account.Repository(driver: driver)
    try both.createTableSync()
    var record = Example_Account()
    record.id = "bazel"
    record.email = "bazel@example.com"
    try await both.insert(record)
    XCTAssertEqual(try both.findSync(id: record.id), record)

    let asyncOnly = Example_AsyncAccount.Repository(driver: driver)
    try await asyncOnly.createTable()
    var asyncRecord = Example_AsyncAccount()
    asyncRecord.id = 42
    try await asyncOnly.insert(asyncRecord)
    let found = try await asyncOnly.find(id: 42)
    XCTAssertEqual(found, asyncRecord)

    let syncOnly = Example_SyncAccount.Repository(driver: driver)
    try syncOnly.createTableSync()
    var syncRecord = Example_SyncAccount()
    syncRecord.id = 7
    try syncOnly.insertSync(syncRecord)
    XCTAssertEqual(try syncOnly.findSync(id: 7), syncRecord)
  }
}
