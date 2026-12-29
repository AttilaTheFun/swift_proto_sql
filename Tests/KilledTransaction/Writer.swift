import AccountProto
import Foundation
import SwiftProtoSQL
import SwiftProtoSQLSQLite

/// Changes every account in one transaction, says so, and waits there to be killed.
@main struct Writer {
  static func main() throws {
    let driver = try SQLiteDriver(path: CommandLine.arguments[1])
    // Next to no cache: changed pages reach the file before the transaction ends.
    _ = try driver.executeSync(SQLStatement("PRAGMA cache_size = 1"))
    let accounts = Example_Account.Repository(driver: driver)
    try driver.transactionSync {
      for var account in try accounts.selectSync(limit: 1000) {
        account.balance = 2
        account.avatar = Data(repeating: 2, count: 2000)
        try accounts.updateSync(account)
      }
      try accounts.deleteSync(id: "0")
      FileHandle.standardOutput.write(Data("changed\n".utf8))
      Thread.sleep(forTimeInterval: 60)
    }
  }
}
