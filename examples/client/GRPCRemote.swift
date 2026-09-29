import GRPCCore
import GRPCNIOTransportHTTP2Posix
import TodoProtocol

public struct GRPCRemote: TodoRemote {
  public let host: String
  public let port: Int
  public init(host: String, port: Int = 50051) {
    self.host = host
    self.port = port
  }
  private var options: CallOptions {
    var value = CallOptions.defaults
    value.timeout = .seconds(5)
    return value
  }
  public func push(_ request: Todo_PushRequest) async throws -> Todo_PushResponse {
    try await withGRPCClient(
      transport: .http2NIOPosix(target: .dns(host: host, port: port), transportSecurity: .plaintext)
    ) {
      try await Todo_TodoService.Client(wrapping: $0).push(request, options: options)
    }
  }
  public func list(_ request: Todo_ListRequest) async throws -> Todo_ListResponse {
    try await withGRPCClient(
      transport: .http2NIOPosix(target: .dns(host: host, port: port), transportSecurity: .plaintext)
    ) {
      try await Todo_TodoService.Client(wrapping: $0).list(request, options: options)
    }
  }
}
