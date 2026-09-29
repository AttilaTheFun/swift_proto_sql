import AccountProto
import SwiftProtoSQLPostgres

func rejected(_ driver: PostgresDriver) {
  _ = Example_Account.Repository(driver: driver)
}
