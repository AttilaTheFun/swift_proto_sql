import SwiftProtoSQLSQLite
import SyncAccountProto

func rejected(_ driver: SQLiteDriver) async throws {
  try await Example_SyncAccount.Repository(driver: driver).createTable()
}
