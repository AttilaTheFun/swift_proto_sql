import Foundation
import SwiftProtoSQL
import SwiftProtoSQLSQLite
import SwiftProtobuf
import XCTest

final class MigrationTests: XCTestCase {
  private struct Stop: Error {}
  private typealias Migration = SQLMigration<SQLiteDriver>
  private typealias Account = Example_V2_Account

  /// `Example_Account`'s and `Example_SyncAccount`'s tables, with alice and bob, as this
  /// library made them before it had transactions or migrations (at c3d9b01). Bob's payload
  /// has a field 11, which that version of the message did not know.
  private static let oldDatabase = Data(
    base64Encoded: """
      U1FMaXRlIGZvcm1hdCAzAAIAAQEAQCAgAAAAAAAAAAgAAAAAAAAAAAAAAAIAAAAEAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAUAAAABAfsAAAAACAH7ANIA0gAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAALwUGF0Md
      AQBpbmRleHNxbGl0ZV9hdXRvaW5kZXhfYWNjb3VudHNfMmFjY291bnRzBi8EBhdDHQEAaW5kZXhzcWxpdGVfYXV0b2luZGV4
      X2FjY291bnRzXzFhY2NvdW50cwWBBgEHFycnAYFLdGFibGVzeW5jX2FjY291bnRzc3luY19hY2NvdW50cwJDUkVBVEUgVEFC
      TEUgInN5bmNfYWNjb3VudHMiICgiaWQiIEJJR0lOVCBQUklNQVJZIEtFWSBOT1QgTlVMTCwgIl9wcm90b19wYXlsb2FkIiBC
      TE9CIE5PVCBOVUxMKTkCBhdNJwEAaW5kZXhzcWxpdGVfYXV0b2luZGV4X3N5bmNfYWNjb3VudHNfMXN5bmNfYWNjb3VudHMD
      AAAAAAAABwMNAAAAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAoAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADQAAAAIBcQABrgFxAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAOwIIEysAAQgMTGJvYmJvYkBleGFtcGxlLmNvbQcKA2JvYhIPYm9i
      QGV4YW1wbGUuY29tIAc6BGtlcHRYCVABCBcvAAYIDGBhbGljZWFsaWNlQGV4YW1wbGUuY29tf/////////8KBWFsaWNlEhFh
      bGljZUBleGFtcGxlLmNvbSD//////////386BGtlcHQKAAAAAgHvAAH3Ae8AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAHAxMBYm9iAggDFwlhbGljZQoAAAACAdcAAesB1wAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAABMDKwFib2JAZXhhbXBsZS5jb20CFAMvCWFsaWNlQGV4YW1wbGUuY29tDQH4AAMAOwABNAG9ADsA0gDSAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACBdgMHFx0dAYM/dGFibGVhY2NvdW50c2FjY291bnRzBENSRUFU
      RSBUQUJMRSAiYWNjb3VudHMiICgiaWQiIFRFWFQgUFJJTUFSWSBLRVkgTk9UIE5VTEwsICJlbWFpbCIgVEVYVCBOT1QgTlVM
      TCBVTklRVUUsICJkaXNwbGF5X25hbWUiIFRFWFQsICJiYWxhbmNlIiBCSUdJTlQgTk9UIE5VTEwsICJhY3RpdmUiIEJPT0xF
      QU4gTk9UIE5VTEwsICJhdmF0YXIiIEJMT0IgTk9UIE5VTEwsICJfcHJvdG9fcGF5bG9hZCIgQkxPQiBOT1QgTlVMTCmBBgEH
      FycnAYFLdGFibGVzeW5jX2FjY291bnRzc3luY19hY2NvdW50cwJDUkVBVEUgVEFCTEUgInN5bmNfYWNjb3VudHMiICgiaWQi
      IEJJR0lOVCBQUklNQVJZIEtFWSBOT1QgTlVMTCwgIl9wcm90b19wYXlsb2FkIiBCTE9CIE5PVCBOVUxMKTkCBhdNJwEAaW5k
      ZXhzcWxpdGVfYXV0b2luZGV4X3N5bmNfYWNjb3VudHNfMXN5bmNfYWNjb3VudHMDAAAACAAAAAANAAAAAgGeAAHPAZ4AAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAvBQYXQx0BAGluZGV4c3FsaXRlX2F1dG9pbmRleF9hY2Nv
      dW50c18yYWNjb3VudHMGLwQGF0MdAQBpbmRleHNxbGl0ZV9hdXRvaW5kZXhfYWNjb3VudHNfMWFjY291bnRzBQ==
      """, options: .ignoreUnknownCharacters)!

  private static let migrations = [
    Migration("accounts") { try Account.Repository(driver: $0).createTableSync() },
    Migration("accounts have a revision") {
      try Account.Repository(driver: $0).rebuildTableSync()
    },
  ]
  private func columns(_ driver: SQLiteDriver) throws -> [SQLValue?] {
    try driver.executeSync(SQLStatement("PRAGMA table_info(accounts)")).map { $0["name"] }
  }

  func testUpgradesADatabaseTheOldLibraryMade() throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: path) }
    try Self.oldDatabase.write(to: URL(fileURLWithPath: path))
    let driver = try SQLiteDriver(path: path)
    let old = try Example_Account.Repository(driver: driver).selectSync()
    XCTAssertEqual(old.map(\.id), ["alice", "bob"])
    XCTAssertEqual(
      try driver.migrateSync(Self.migrations), ["accounts", "accounts have a revision"])

    let accounts = Account.Repository(driver: driver)
    let new = try accounts.selectSync()
    // Nothing of a record is lost, and the new column is filled from what was stored.
    XCTAssertEqual(try new.map { try $0.serializedData() }, try old.map { try $0.serializedData() })
    XCTAssertEqual(new.map(\.balance), [.max, 7])
    XCTAssertEqual(
      try accounts.selectSync(where: Account.SQLColumns.revision.equals(9)).map(\.id), ["bob"])
    XCTAssertEqual(
      try columns(driver),
      ["id", "email", "display_name", "balance", "active", "revision", "_proto_payload"]
        .map { .text($0) })
    // `email` is no longer unique; the other table is untouched.
    var third = Account()
    third.id = "carol"
    third.email = "bob@example.com"
    try accounts.insertSync(third)
    XCTAssertEqual(try Example_SyncAccount.Repository(driver: driver).selectSync(), [])
    try driver.close()

    let reopened = try SQLiteDriver(path: path)
    XCTAssertEqual(try reopened.migrateSync(Self.migrations), [])
    XCTAssertEqual(try Account.Repository(driver: reopened).selectSync().count, 3)
    XCTAssertEqual(
      try reopened.executeSync(SQLStatement("PRAGMA integrity_check")),
      [["integrity_check": .text("ok")]])
  }

  func testTheSameMigrationsMakeANewDatabase() throws {
    let driver = try SQLiteDriver()
    XCTAssertEqual(try driver.migrateSync(Self.migrations).count, 2)
    XCTAssertEqual(try columns(driver).count, 7)
  }

  func testAFailedUpgradeChangesNothing() throws {
    let driver = try SQLiteDriver(image: Self.oldDatabase)
    let before = try driver.image()
    XCTAssertThrowsError(
      try driver.migrateSync(Self.migrations + [Migration("fails") { _ in throw Stop() }])
    ) { XCTAssertTrue($0 is Stop) }
    XCTAssertEqual(try columns(driver).count, 7)
    XCTAssertEqual(try columns(driver).last, .text("_proto_payload"))
    XCTAssertTrue(try columns(driver).contains(.text("avatar")))
    XCTAssertEqual(
      try driver.executeSync(
        SQLStatement("SELECT name FROM sqlite_master WHERE name LIKE '_swift_proto_sql%'")), [])
    XCTAssertEqual(try driver.image().count, before.count)
    XCTAssertEqual(try driver.migrateSync(Self.migrations).count, 2)
  }

  func testARebuildThatBreaksAConstraintChangesNothing() throws {
    let driver = try SQLiteDriver()
    let accounts = Account.Repository(driver: driver)
    try accounts.createTableSync()
    for id in ["alice", "bob"] {
      var account = Account()
      account.id = id
      account.email = "shared@example.com"
      try accounts.insertSync(account)
    }
    // The first version's email is unique.
    XCTAssertThrowsError(try Example_Account.Repository(driver: driver).rebuildTableSync())
    XCTAssertEqual(try accounts.selectSync().map(\.id), ["alice", "bob"])
  }

  func testRebuildsMoreRecordsThanItReadsAtOnce() throws {
    let driver = try SQLiteDriver()
    let old = Example_Account.Repository(driver: driver)
    try old.createTableSync()
    try driver.transactionSync {
      for index in 0..<401 {
        var account = Example_Account()
        account.id = "\(index)"
        account.email = "\(index)@example.com"
        try old.insertSync(account)
      }
    }
    let accounts = Account.Repository(driver: driver)
    try accounts.rebuildTableSync()
    XCTAssertEqual(try accounts.selectSync(limit: 1000).count, 401)
  }

  func testRefusesAnUnexpectedHistory() throws {
    let driver = try SQLiteDriver()
    let one = Migration("one") { _ in }
    let two = Migration("two") { _ in }
    XCTAssertEqual(try driver.migrateSync([one, two]), ["one", "two"])
    XCTAssertThrowsError(try driver.migrateSync([one])) {
      XCTAssertEqual(
        $0 as? SQLMigrationError, .unexpectedHistory(found: "two", expected: nil))
    }
    XCTAssertThrowsError(try driver.migrateSync([two, one])) {
      XCTAssertEqual(
        $0 as? SQLMigrationError, .unexpectedHistory(found: "one", expected: "two"))
    }
    XCTAssertThrowsError(try driver.migrateSync([one, one])) {
      XCTAssertEqual($0 as? SQLMigrationError, .duplicateName("one"))
    }
    XCTAssertEqual(try driver.migrateSync([one, two, Migration("three") { _ in }]), ["three"])
  }
}
