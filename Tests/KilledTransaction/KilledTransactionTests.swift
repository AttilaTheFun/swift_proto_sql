import AccountProto
import Foundation
import SwiftProtoSQL
import SwiftProtoSQLSQLite
import XCTest

#if canImport(Glibc)
  import Glibc
#endif

final class KilledTransactionTests: XCTestCase {
  func testAProcessKilledInATransactionLeavesNoneOfIt() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("accounts.sqlite").path
    let driver = try SQLiteDriver(path: path)
    let accounts = Example_Account.Repository(driver: driver)
    try accounts.createTableSync()
    try driver.transactionSync {
      for index in 0..<300 {
        var account = Example_Account()
        account.id = "\(index)"
        account.email = "\(index)@example.com"
        account.balance = 1
        account.avatar = Data(repeating: 1, count: 2000)
        try accounts.insertSync(account)
      }
    }
    let before = try accounts.selectSync(limit: 1000)
    let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
    try driver.close()

    let writer = Process()
    writer.executableURL = URL(
      fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["WRITER"]))
    writer.arguments = [path]
    let output = Pipe()
    writer.standardOutput = output
    try writer.run()
    let said = output.fileHandleForReading.availableData
    XCTAssertEqual(String(decoding: said, as: UTF8.self), "changed\n")
    kill(writer.processIdentifier, SIGKILL)
    writer.waitUntilExit()
    XCTAssertEqual(writer.terminationReason, .uncaughtSignal)

    // It had changed the file itself, or this would prove nothing.
    XCTAssertNotEqual(try Data(contentsOf: URL(fileURLWithPath: path)), bytes)
    XCTAssertTrue(FileManager.default.fileExists(atPath: path + "-journal"))
    let reopened = try SQLiteDriver(path: path)
    let after = Example_Account.Repository(driver: reopened)
    XCTAssertEqual(try after.selectSync(limit: 1000), before)
    XCTAssertEqual(
      try reopened.executeSync(SQLStatement("PRAGMA integrity_check")),
      [["integrity_check": .text("ok")]])
    // And it takes the next transaction.
    try reopened.transactionSync { _ = try after.deleteSync(id: "0") }
    XCTAssertNil(try after.findSync(id: "0"))
  }
}
