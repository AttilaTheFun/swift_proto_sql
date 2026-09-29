import AsyncAccountProto
import SwiftProtoSQLSQLite

func rejected(_ driver: SQLiteDriver) throws {
  try Example_AsyncAccount.Repository(driver: driver).createTableSync()
}
