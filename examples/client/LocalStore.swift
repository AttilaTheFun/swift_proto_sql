import Foundation
import SwiftProtoSQL
import SwiftProtoSQLSQLite
import TodoLocalProtocol
import TodoProtocol

public protocol TodoRemote: Sendable {
  func push(_ request: Todo_PushRequest) async throws -> Todo_PushResponse
  func list(_ request: Todo_ListRequest) async throws -> Todo_ListResponse
}
public struct SyncReport: Sendable {
  public var pushed = 0
  public var received = 0
  public var conflicts = 0
}
public enum TodoError: Error { case invalidTitle, missingTodo, alreadySyncing, invalidResponse }

/// All local edits and acknowledgement handling are serialized by this actor.
/// Each row atomically persists the visible todo and its durable outbox entry.
public actor LocalStore {
  private let driver: SQLiteDriver
  private let repository: Todo_LocalTodo.Repository<SQLiteDriver>
  private var syncing = false
  public init(path: String) throws {
    driver = try SQLiteDriver(path: path)
    repository = Todo_LocalTodo.Repository(driver: driver)
    try repository.createTableSync()
  }
  private func rows() throws -> [Todo_LocalTodo] {
    try SQLRepository<Todo_LocalTodo, SQLiteDriver>(driver: driver).decode(
      driver.executeSync(
        SQLStatement("SELECT \"_proto_payload\" FROM \"local_todos\" ORDER BY \"id\"")))
  }
  public func todos(includeDeleted: Bool = false) throws -> [Todo_Todo] {
    try rows().map(\.todo).filter { includeDeleted || !$0.deleted }
  }
  public func pendingCount() throws -> Int { try rows().filter { !$0.pendingID.isEmpty }.count }
  public func add(title: String) throws -> String {
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title.count <= 300 else { throw TodoError.invalidTitle }
    let id = UUID().uuidString.lowercased()
    var row = Todo_LocalTodo()
    row.id = id
    row.todo = .with {
      $0.id = id
      $0.title = title
    }
    row.pendingID = UUID().uuidString
    try repository.insertSync(row)
    return id
  }
  public func edit(id: String, title: String? = nil, completed: Bool? = nil, deleted: Bool? = nil)
    throws
  {
    guard var row = try repository.findSync(id: id) else { throw TodoError.missingTodo }
    if let title {
      let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !title.isEmpty, title.count <= 300 else { throw TodoError.invalidTitle }
      row.todo.title = title
    }
    if let completed { row.todo.completed = completed }
    if let deleted { row.todo.deleted = deleted }
    row.pendingID = UUID().uuidString
    try repository.updateSync(row)
  }
  public func sync(with remote: any TodoRemote) async throws -> SyncReport {
    guard !syncing else { throw TodoError.alreadySyncing }
    syncing = true
    defer { syncing = false }
    var report = SyncReport()
    let pending = try rows().filter { !$0.pendingID.isEmpty }
    for sent in pending {
      let request = Todo_PushRequest.with {
        $0.todo = sent.todo
        $0.baseRevision = sent.baseRevision
        $0.mutationID = sent.pendingID
      }
      let response = try await remote.push(request)
      guard response.todo.id == sent.id, response.todo.revision > 0,
        var current = try repository.findSync(id: sent.id)
      else { throw TodoError.invalidResponse }
      if current.pendingID == sent.pendingID {
        current.todo = response.todo
        current.pendingID = ""
        if response.conflict { report.conflicts += 1 }
      }
      // A newer edit made while the RPC was in flight stays queued, rebased
      // on the acknowledged server version instead of being erased.
      current.baseRevision = response.todo.revision
      current.todo.revision = response.todo.revision
      try repository.updateSync(current)
      report.pushed += 1
    }
    var cursor = ""
    repeat {
      let response = try await remote.list(.with { $0.afterID = cursor })
      for todo in response.todos {
        if var row = try repository.findSync(id: todo.id) {
          if row.pendingID.isEmpty && todo.revision >= row.baseRevision {
            row.todo = todo
            row.baseRevision = todo.revision
            try repository.updateSync(row)
          }
        } else {
          let row = Todo_LocalTodo.with {
            $0.id = todo.id
            $0.todo = todo
            $0.baseRevision = todo.revision
          }
          try repository.insertSync(row)
        }
        report.received += 1
      }
      guard response.nextCursor.isEmpty || response.nextCursor > cursor else {
        throw TodoError.invalidResponse
      }
      cursor = response.nextCursor
    } while !cursor.isEmpty
    return report
  }
}
