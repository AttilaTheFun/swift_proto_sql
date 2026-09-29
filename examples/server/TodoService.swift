import Foundation
import GRPCCore
import SwiftProtoSQL
import TodoProtocol

/// One server instance serializes writes, including across suspension points.
/// Revisions and mutation IDs persist in PostgreSQL, so retries survive restarts.
public actor TodoStore<Driver: DatabaseDriver> {
  private let driver: Driver
  private var tail: Task<Void, Never>?
  public init(driver: Driver) { self.driver = driver }
  public func prepare() async throws {
    try await Todo_Todo.Repository(driver: driver).createTable()
  }

  public func push(_ request: Todo_PushRequest) async throws -> Todo_PushResponse {
    let previous = tail
    let driver = self.driver
    let operation = Task {
      await previous?.value
      return try await Self.apply(request, driver: driver)
    }
    tail = Task { _ = await operation.result }
    return try await operation.value
  }
  private static func apply(_ request: Todo_PushRequest, driver: Driver) async throws
    -> Todo_PushResponse
  {
    guard UUID(uuidString: request.todo.id) != nil,
      UUID(uuidString: request.mutationID) != nil,
      request.baseRevision >= 0,
      !request.todo.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      request.todo.title.count <= 300
    else {
      throw RPCError(
        code: .invalidArgument,
        message:
          "A UUID, mutation UUID, nonnegative revision, and title of 1–300 characters are required")
    }
    let repository = Todo_Todo.Repository(driver: driver)
    let existing = try await repository.find(id: request.todo.id)
    if let existing, existing.lastMutationID == request.mutationID {
      return .with { $0.todo = existing }
    }
    if (existing?.revision ?? 0) != request.baseRevision {
      guard let existing else {
        throw RPCError(code: .failedPrecondition, message: "Todo no longer exists on this server")
      }
      return .with {
        $0.todo = existing
        $0.conflict = true
      }
    }
    guard request.baseRevision < Int64.max else {
      throw RPCError(code: .outOfRange, message: "Revision exhausted")
    }
    var updated = request.todo
    updated.revision = request.baseRevision + 1
    updated.lastMutationID = request.mutationID
    if existing == nil {
      try await repository.insert(updated)
    } else {
      try await repository.update(updated)
    }
    return .with { $0.todo = updated }
  }
  public func list(_ request: Todo_ListRequest) async throws -> Todo_ListResponse {
    let d = driver.dialect
    let statement = SQLStatement(
      "SELECT \(d.quote("_proto_payload")) FROM \(d.quote(Todo_Todo.sqlTable)) WHERE \(d.quote("id")) > \(d.placeholder(1)) ORDER BY \(d.quote("id")) LIMIT 201",
      bindings: [.text(request.afterID)])
    let rows = try await driver.execute(statement)
    let records = try SQLRepository<Todo_Todo, Driver>(driver: driver).decode(rows)
    return .with {
      $0.todos = Array(records.prefix(200))
      if records.count > 200 { $0.nextCursor = records[199].id }
    }
  }
}

public struct TodoService<Driver: DatabaseDriver>: Todo_TodoService.SimpleServiceProtocol {
  public let store: TodoStore<Driver>
  public init(store: TodoStore<Driver>) { self.store = store }
  public func push(request: Todo_PushRequest, context: ServerContext) async throws
    -> Todo_PushResponse
  {
    try await store.push(request)
  }
  public func list(request: Todo_ListRequest, context: ServerContext) async throws
    -> Todo_ListResponse
  {
    try await store.list(request)
  }
}
