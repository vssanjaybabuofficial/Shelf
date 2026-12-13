import Foundation
import Synchronization

/// Talks to a remote MCP server over Streamable HTTP: each message is a POST, answered with JSON or an SSE stream.
/// This is the only place Shelf uses the network, and only for remote servers the user added and enabled.
final class HTTPTransport: MCPTransport, @unchecked Sendable {
    private struct State {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation?
        var sessionID: String?
    }

    let url: URL
    let headers: [String: String]
    private let session: URLSession
    private let state = Mutex(State())

    init(url: URL, headers: [String: String] = [:], session: URLSession = .shared) {
        self.url = url
        self.headers = headers
        self.session = session
    }

    var sessionID: String? { state.withLock { $0.sessionID } }

    func start() async throws -> AsyncThrowingStream<Data, Error> {
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        state.withLock { $0.continuation = continuation }
        return stream
    }

    func send(_ data: Data) async throws {
        var request = makeRequest(method: "POST")
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")

        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw MCPError.invalidResponse("not an HTTP response") }
        if let id = http.value(forHTTPHeaderField: "Mcp-Session-Id"), !id.isEmpty {
            state.withLock { $0.sessionID = id }
        }
        guard (200..<300).contains(http.statusCode) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 500 { break }
            }
            throw MCPError.http(status: http.statusCode, body: String(decoding: body, as: UTF8.self))
        }
        if http.statusCode == 202 { return }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("text/event-stream") {
            var parser = SSEParser()
            var line = Data()
            for try await byte in bytes {
                if byte == 0x0A {
                    if let event = parser.consume(line: String(decoding: line, as: UTF8.self)) { deliver(event) }
                    line.removeAll(keepingCapacity: true)
                } else {
                    line.append(byte)
                }
            }
            if !line.isEmpty, let event = parser.consume(line: String(decoding: line, as: UTF8.self)) { deliver(event) }
            if let event = parser.finish() { deliver(event) }
        } else {
            var body = Data()
            for try await byte in bytes { body.append(byte) }
            if !body.isEmpty { yield(body) }
        }
    }

    func close() async {
        let (continuation, sessionID) = state.withLock { state in
            defer {
                state.continuation = nil
                state.sessionID = nil
            }
            return (state.continuation, state.sessionID)
        }
        continuation?.finish()
        if sessionID != nil {
            var request = makeRequest(method: "DELETE")
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
            request.timeoutInterval = 5
            _ = try? await session.data(for: request)
        }
    }

    private func makeRequest(method: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(MCPClient.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        if let id = sessionID { request.setValue(id, forHTTPHeaderField: "Mcp-Session-Id") }
        return request
    }

    private func deliver(_ event: String) {
        let trimmed = event.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        yield(Data(trimmed.utf8))
    }

    private func yield(_ data: Data) {
        let continuation = state.withLock { $0.continuation }
        continuation?.yield(data)
    }
}
