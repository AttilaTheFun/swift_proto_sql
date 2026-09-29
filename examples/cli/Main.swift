import Foundation
import TodoClient
import TodoProtocol

struct Snapshot: Codable {
  struct Item: Codable {
    let id: String
    let title: String
    let completed: Bool
    let deleted: Bool
    let revision: Int64
  }
  let todos: [Item]
  let pending: Int
}
@main struct TodoCLI {
  static func main() async throws {
    var args = Array(CommandLine.arguments.dropFirst())
    var host = ProcessInfo.processInfo.environment["TODO_HOST"] ?? "127.0.0.1"
    var port = 50051
    var db =
      ProcessInfo.processInfo.environment["TODO_DB"]
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        ".swift-proto-sql/todos.sqlite"
      ).path
    var offline = false
    var json = false
    while let flag = args.first, flag.hasPrefix("--") {
      args.removeFirst()
      switch flag {
      case "--offline": offline = true
      case "--json": json = true
      case "--host", "--port", "--db":
        guard !args.isEmpty else { throw Usage.error }
        let value = args.removeFirst()
        if flag == "--host" { host = value }
        if flag == "--db" { db = value }
        if flag == "--port" {
          guard let number = Int(value), (1...65535).contains(number) else { throw Usage.error }
          port = number
        }
      default: throw Usage.error
      }
    }
    guard let command = args.first else {
      print(Usage.text)
      return
    }
    args.removeFirst()
    try FileManager.default.createDirectory(
      at: URL(fileURLWithPath: db).deletingLastPathComponent(), withIntermediateDirectories: true)
    let store = try LocalStore(path: db)
    switch command {
    case "add":
      guard args.count == 1 else { throw Usage.error }
      _ = try await store.add(title: args[0])
    case "edit":
      guard args.count == 2 else { throw Usage.error }
      try await store.edit(id: args[0], title: args[1])
    case "done", "reopen":
      guard args.count == 1 else { throw Usage.error }
      try await store.edit(id: args[0], completed: command == "done")
    case "delete":
      guard args.count == 1 else { throw Usage.error }
      try await store.edit(id: args[0], deleted: true)
    case "list", "sync": guard args.isEmpty else { throw Usage.error }
    default: throw Usage.error
    }
    if !offline {
      do {
        let report = try await store.sync(with: GRPCRemote(host: host, port: port))
        if report.conflicts > 0 {
          FileHandle.standardError.write(
            Data("\(report.conflicts) conflict(s): server state kept.\n".utf8))
        }
      } catch {
        FileHandle.standardError.write(
          Data("Sync failed. Local edits remain queued in \(db).\n".utf8))
        throw error
      }
    }
    let todos = try await store.todos()
    let pending = try await store.pendingCount()
    if json {
      let snapshot = Snapshot(
        todos: todos.map {
          .init(
            id: $0.id, title: $0.title, completed: $0.completed, deleted: $0.deleted,
            revision: $0.revision)
        }, pending: pending)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
    } else {
      for todo in todos {
        print("[\(todo.completed ? "x" : " ")] \(todo.id)  \(todo.title)  (r\(todo.revision))")
      }
      print("\(todos.count) todos; \(pending) pending changes")
    }
  }
  enum Usage: Error, CustomStringConvertible {
    case error
    static let text =
      "todo [--host HOST] [--port PORT] [--db PATH] [--offline] [--json] add TITLE | edit ID TITLE | done ID | reopen ID | delete ID | list | sync"
    var description: String { Self.text }
  }
}
