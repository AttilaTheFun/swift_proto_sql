import AccountProto

func rejected() {
  _ = Example_Account.SQLColumns.balance.equals("not an integer")
}
