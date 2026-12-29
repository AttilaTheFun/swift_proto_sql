/// A driver that runs several operations as one: all of them happen, or none does.
public protocol TransactionalDatabaseDriver: SynchronousDatabaseDriver {
  /// Runs `body` in a transaction: committed when it returns, rolled back when it throws.
  /// The `Sync` operations `body` makes with this driver, through any repository, belong to
  /// it; other threads' wait until it ends. The database is locked for writing from the
  /// start, so what `body` reads can't change before it writes. Inside another transaction
  /// it is a part of that one, undone by itself when it throws.
  ///
  /// Let an operation's error leave `body`: some undo the whole transaction at once.
  @discardableResult
  func transactionSync<T>(_ body: () throws -> T) throws -> T

  /// `transactionSync` off the caller's executor. Cancelling the task stops the statement
  /// under way, and with it the transaction.
  @discardableResult
  func transaction<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T
}
