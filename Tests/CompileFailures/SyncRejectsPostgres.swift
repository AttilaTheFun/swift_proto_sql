import SwiftProtoSQLPostgres
import SyncAccountProto

func rejected(_ driver: PostgresDriver) {
  _ = Example_SyncAccount.Repository(driver: driver)
}
