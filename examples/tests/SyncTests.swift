import Foundation
import SwiftProtoSQLSQLite
import TodoClient
import TodoProtocol
import TodoServerCore
import XCTest

private struct InProcessRemote: TodoRemote {
  let server: TodoStore<SQLiteDriver>
  func push(_ request: Todo_PushRequest) async throws -> Todo_PushResponse {
    try await server.push(request)
  }
  func list(_ request: Todo_ListRequest) async throws -> Todo_ListResponse {
    try await server.list(request)
  }
}
private actor LoseFirstResponse: TodoRemote {
  let server: TodoStore<SQLiteDriver>
  var first = true
  init(server: TodoStore<SQLiteDriver>) { self.server = server }
  func push(_ request: Todo_PushRequest) async throws -> Todo_PushResponse {
    let result = try await server.push(request)
    if first {
      first = false
      throw URLError(.networkConnectionLost)
    }
    return result
  }
  func list(_ request: Todo_ListRequest) async throws -> Todo_ListResponse {
    try await server.list(request)
  }
}
private actor PausingRemote: TodoRemote {
  let server: TodoStore<SQLiteDriver>
  var started = false
  var continuation: CheckedContinuation<Void, Never>?
  init(server: TodoStore<SQLiteDriver>) { self.server = server }
  func push(_ request: Todo_PushRequest) async throws -> Todo_PushResponse {
    let result = try await server.push(request)
    started = true
    await withCheckedContinuation { continuation = $0 }
    return result
  }
  func resume() {
    continuation?.resume()
    continuation = nil
  }
  func list(_ request: Todo_ListRequest) async throws -> Todo_ListResponse {
    try await server.list(request)
  }
}
final class SyncTests: XCTestCase {
  func testOfflinePersistenceConflictAndDeletion() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("a.sqlite").path
    let first = try LocalStore(path: path)
    let id = try await first.add(title: "offline")
    let restarted = try LocalStore(path: path)
    let pending = try await restarted.pendingCount()
    XCTAssertEqual(pending, 1)
    let server = TodoStore(driver: try SQLiteDriver())
    try await server.prepare()
    let remote = InProcessRemote(server: server)
    _ = try await restarted.sync(with: remote)
    let second = try LocalStore(path: ":memory:")
    _ = try await second.sync(with: remote)
    try await restarted.edit(id: id, title: "server winner")
    try await second.edit(id: id, title: "stale edit")
    _ = try await restarted.sync(with: remote)
    let report = try await second.sync(with: remote)
    XCTAssertEqual(report.conflicts, 1)
    let conflictRows = try await second.todos()
    XCTAssertEqual(conflictRows.first?.title, "server winner")
    try await second.edit(id: id, deleted: true)
    _ = try await second.sync(with: remote)
    _ = try await restarted.sync(with: remote)
    let visible = try await restarted.todos()
    let tombstones = try await restarted.todos(includeDeleted: true)
    XCTAssertTrue(visible.isEmpty)
    XCTAssertTrue(try XCTUnwrap(tombstones.first).deleted)
  }
  func testLostAcknowledgementIsIdempotent() async throws {
    let server = TodoStore(driver: try SQLiteDriver())
    try await server.prepare()
    let local = try LocalStore(path: ":memory:")
    _ = try await local.add(title: "exactly one revision")
    let remote = LoseFirstResponse(server: server)
    do {
      _ = try await local.sync(with: remote)
      XCTFail("Expected lost response")
    } catch is URLError {}
    let queued = try await local.pendingCount()
    XCTAssertEqual(queued, 1)
    _ = try await local.sync(with: remote)
    let todos = try await local.todos()
    let pending = try await local.pendingCount()
    XCTAssertEqual(todos.first?.revision, 1)
    XCTAssertEqual(pending, 0)
  }
  func testEditDuringSyncRemainsQueued() async throws {
    let server = TodoStore(driver: try SQLiteDriver())
    try await server.prepare()
    let local = try LocalStore(path: ":memory:")
    let id = try await local.add(title: "first")
    let remote = PausingRemote(server: server)
    let sync = Task { try await local.sync(with: remote) }
    while !(await remote.started) { try await Task.sleep(for: .milliseconds(1)) }
    try await local.edit(id: id, title: "edited in flight")
    await remote.resume()
    _ = try await sync.value
    let queued = try await local.pendingCount()
    let current = try await local.todos()
    XCTAssertEqual(queued, 1)
    XCTAssertEqual(current.first?.title, "edited in flight")
    _ = try await local.sync(with: InProcessRemote(server: server))
    let result = try await server.list(.init())
    XCTAssertEqual(result.todos.first?.title, "edited in flight")
    XCTAssertEqual(result.todos.first?.revision, 2)
  }
  func testPaginationAndConcurrentPushes() async throws {
    let server = TodoStore(driver: try SQLiteDriver())
    try await server.prepare()
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0..<205 {
        group.addTask {
          _ = try await server.push(
            .with {
              $0.todo.id = UUID().uuidString
              $0.todo.title = "Todo \(index)"
              $0.mutationID = UUID().uuidString
            })
        }
      }
      try await group.waitForAll()
    }
    let local = try LocalStore(path: ":memory:")
    _ = try await local.sync(with: InProcessRemote(server: server))
    let rows = try await local.todos()
    XCTAssertEqual(rows.count, 205)
    XCTAssertEqual(Set(rows.map(\.id)).count, 205)
  }
}
