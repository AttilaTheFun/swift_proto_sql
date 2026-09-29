import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2Posix
import PostgresNIO
import SwiftProtoSQLPostgres
import TodoServerCore

@main struct TodoServer {
  static func main() async throws {
    let env = ProcessInfo.processInfo.environment
    let client = PostgresClient(
      configuration: .init(
        host: env["POSTGRES_HOST"] ?? "127.0.0.1",
        port: Int(env["POSTGRES_PORT"] ?? "5432") ?? 5432,
        username: env["POSTGRES_USER"] ?? "todo",
        password: env["POSTGRES_PASSWORD"] ?? "todo-local",
        database: env["POSTGRES_DB"] ?? "todo",
        tls: .disable))
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { await client.run() }
      defer { group.cancelAll() }
      let store = TodoStore(driver: PostgresDriver(client: client))
      try await store.prepare()
      let port = Int(env["TODO_PORT"] ?? "50051") ?? 50051
      let transport = HTTP2ServerTransport.Posix(
        address: .ipv4(host: "0.0.0.0", port: port), transportSecurity: .plaintext)
      let server = GRPCServer(transport: transport, services: [TodoService(store: store)])
      print("Todo gRPC server listening on 0.0.0.0:\(port)")
      try await server.serve()
    }
  }
}
