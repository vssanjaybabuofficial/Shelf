import Foundation
import Synchronization
import Testing
@testable import Shelf

struct StdioTransportTests {
    @Test func framesMessagesAsLines() async throws {
        // `cat` echoes every line back, which exercises framing in both directions.
        let transport = StdioTransport(command: "/bin/cat", useLoginShell: false)
        let stream = try await transport.start()
        try await transport.send(Data(#"{"a":1}"#.utf8))
        try await transport.send(Data(#"{"b":2}"#.utf8))
        var received: [String] = []
        for try await data in stream {
            received.append(String(decoding: data, as: UTF8.self))
            if received.count == 2 { break }
        }
        #expect(received == [#"{"a":1}"#, #"{"b":2}"#])
        await transport.close()
    }

    @Test func missingCommandFailsWithItsError() async throws {
        let transport = StdioTransport(command: "shelf-no-such-mcp-server")
        let stream = try await transport.start()
        await #expect(throws: MCPError.self) {
            for try await _ in stream {}
        }
        #expect(transport.stderrTail.contains("not found"))
    }

    @Test func passesEnvironmentToTheServer() async throws {
        let transport = StdioTransport(
            command: "/bin/sh",
            arguments: ["-c", #"read line; printf '{"key":"%s"}\n' "$SHELF_TEST_KEY""#],
            environment: ["SHELF_TEST_KEY": "secret-123"],
            useLoginShell: false
        )
        let stream = try await transport.start()
        try await transport.send(Data("{}".utf8))
        var first: String?
        for try await data in stream {
            first = String(decoding: data, as: UTF8.self)
            break
        }
        #expect(first == #"{"key":"secret-123"}"#)
        await transport.close()
    }
}

/// Answers HTTP requests in tests without touching the network.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = Data()
    }

    nonisolated(unsafe) static var responder: (@Sendable (URLRequest, Data) -> Reply)?
    static let requests = Mutex<[(URLRequest, Data)]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(buffer, count: count)
            }
            stream.close()
        }
        Self.requests.withLock { $0.append((request, body)) }
        let reply = Self.responder?(request, body) ?? Reply(status: 500)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

@Suite(.serialized)
struct HTTPTransportTests {
    let url = URL(string: "https://mcp.example.test/mcp")!

    init() {
        StubURLProtocol.requests.withLock { $0.removeAll() }
    }

    @Test func postsJSONAndDeliversAJSONReply() async throws {
        StubURLProtocol.responder = { _, _ in
            .init(body: Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8))
        }
        let transport = HTTPTransport(url: url, headers: ["Authorization": "Bearer t0k"], session: StubURLProtocol.session())
        let stream = try await transport.start()
        try await transport.send(Data(#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#.utf8))
        var iterator = stream.makeAsyncIterator()
        let reply = try await iterator.next()
        #expect(reply.map { String(decoding: $0, as: UTF8.self) } == #"{"jsonrpc":"2.0","id":1,"result":{}}"#)

        let (request, body) = try #require(StubURLProtocol.requests.withLock { $0.first })
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer t0k")
        #expect(request.value(forHTTPHeaderField: "Accept")?.contains("text/event-stream") == true)
        #expect(request.value(forHTTPHeaderField: "MCP-Protocol-Version") == MCPClient.protocolVersion)
        #expect(String(decoding: body, as: UTF8.self).contains("ping"))
        StubURLProtocol.responder = { _, _ in .init(status: 200) }
        await transport.close()
    }

    @Test func readsSSERepliesAndKeepsTheSessionID() async throws {
        StubURLProtocol.responder = { request, _ in
            guard request.httpMethod == "POST" else { return .init(status: 200) }
            return .init(
                headers: ["Content-Type": "text/event-stream", "Mcp-Session-Id": "abc"],
                body: Data("event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"ok\":true}}\n\n".utf8)
            )
        }
        let transport = HTTPTransport(url: url, session: StubURLProtocol.session())
        let stream = try await transport.start()
        try await transport.send(Data(#"{"id":1}"#.utf8))
        var iterator = stream.makeAsyncIterator()
        let reply = try #require(try await iterator.next())
        #expect(try JSONDecoder().decode(JSONValue.self, from: reply)["result"]?["ok"] == true)
        #expect(transport.sessionID == "abc")

        try await transport.send(Data(#"{"id":2}"#.utf8))
        let second = try #require(StubURLProtocol.requests.withLock { $0.dropFirst().first })
        #expect(second.0.value(forHTTPHeaderField: "Mcp-Session-Id") == "abc")

        await transport.close()
        let delete = StubURLProtocol.requests.withLock { $0.last }
        #expect(delete?.0.httpMethod == "DELETE")
    }

    @Test func httpErrorsThrow() async throws {
        StubURLProtocol.responder = { _, _ in .init(status: 401, body: Data("unauthorized".utf8)) }
        let transport = HTTPTransport(url: url, session: StubURLProtocol.session())
        _ = try await transport.start()
        await #expect(throws: MCPError.http(status: 401, body: "unauthorized")) {
            try await transport.send(Data("{}".utf8))
        }
        await transport.close()
    }

    @Test func clientHandshakeWorksOverHTTP() async throws {
        StubURLProtocol.responder = { _, body in
            let message = (try? JSONDecoder().decode(JSONValue.self, from: body)) ?? .null
            guard let id = message["id"] else { return .init(status: 202) }
            let reply: JSONValue = ["jsonrpc": "2.0", "id": id, "result": [
                "protocolVersion": "2025-06-18", "serverInfo": ["name": "remote", "version": "2"],
            ]]
            return .init(body: try! JSONEncoder().encode(reply))
        }
        let client = MCPClient(transport: HTTPTransport(url: url, session: StubURLProtocol.session()))
        let info = try await client.connect()
        #expect(info.name == "remote")
        await client.close()
    }
}
