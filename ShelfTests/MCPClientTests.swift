import Foundation
import Synchronization
import Testing
@testable import Shelf

/// An in-memory server: every message Shelf sends goes to `handler`, and whatever it returns is delivered back.
final class MockTransport: MCPTransport, @unchecked Sendable {
    typealias Handler = @Sendable (JSONValue) -> [JSONValue]

    private struct State {
        var continuation: AsyncThrowingStream<Data, Error>.Continuation?
        var sent: [JSONValue] = []
        var closed = false
    }

    private let handler: Handler
    private let state = Mutex(State())

    init(handler: @escaping Handler) { self.handler = handler }

    var sent: [JSONValue] { state.withLock { $0.sent } }
    var isClosed: Bool { state.withLock { $0.closed } }

    func start() async throws -> AsyncThrowingStream<Data, Error> {
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        state.withLock { $0.continuation = continuation }
        return stream
    }

    func send(_ data: Data) async throws {
        let message = try JSONDecoder().decode(JSONValue.self, from: data)
        let replies = handler(message)
        let continuation = state.withLock { state -> AsyncThrowingStream<Data, Error>.Continuation? in
            state.sent.append(message)
            return state.continuation
        }
        for reply in replies {
            continuation?.yield(try JSONEncoder().encode(reply))
        }
    }

    func close() async {
        let continuation = state.withLock { state -> AsyncThrowingStream<Data, Error>.Continuation? in
            state.closed = true
            return state.continuation
        }
        continuation?.finish()
    }

    /// A handler that answers the handshake, `tools/list` (in two pages) and `tools/call`.
    static func standard(call: @escaping @Sendable (String, JSONValue) -> JSONValue = { _, _ in
        ["content": [["type": "text", "text": "ok"]]]
    }) -> MockTransport {
        MockTransport { message in
            guard let id = message["id"], let method = message["method"]?.stringValue else { return [] }
            switch method {
            case "initialize":
                return [["jsonrpc": "2.0", "id": id, "result": [
                    "protocolVersion": "2025-06-18",
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "mock", "version": "1.0"],
                ]]]
            case "tools/list":
                if message["params"]?["cursor"]?.stringValue == "page2" {
                    return [["jsonrpc": "2.0", "id": id, "result": ["tools": [
                        ["name": "speak", "description": "Say text", "inputSchema": ["type": "object"]],
                    ]]]]
                }
                return [["jsonrpc": "2.0", "id": id, "result": [
                    "tools": [["name": "echo", "description": "Echo back", "inputSchema": [
                        "type": "object", "properties": ["text": ["type": "string"]], "required": ["text"],
                    ]]],
                    "nextCursor": "page2",
                ]]]
            case "tools/call":
                let name = message["params"]?["name"]?.stringValue ?? ""
                let args = message["params"]?["arguments"] ?? .null
                return [["jsonrpc": "2.0", "id": id, "result": call(name, args)]]
            default:
                return [["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]]]
            }
        }
    }
}

struct JSONValueTests {
    @Test func roundTripsAllKinds() throws {
        let value: JSONValue = ["a": 1, "b": 2.5, "c": "x", "d": true, "e": .null, "f": [1, "two"]]
        let data = try JSONEncoder().encode(value)
        #expect(try JSONDecoder().decode(JSONValue.self, from: data) == value)
    }

    @Test func encodesWholeNumbersAsIntegers() throws {
        let text = String(decoding: try JSONEncoder().encode(JSONValue.number(7)), as: UTF8.self)
        #expect(text == "7")
    }

    @Test func parsesFromAJSONString() throws {
        let value = try JSONValue(jsonString: #"{"text":"hi","n":3}"#)
        #expect(value["text"]?.stringValue == "hi")
        #expect(value["n"]?.intValue == 3)
    }
}

struct MCPClientTests {
    @Test func handshakeSendsInitializeThenInitialized() async throws {
        let transport = MockTransport.standard()
        let client = MCPClient(transport: transport)
        let info = try await client.connect()
        #expect(info.name == "mock")
        #expect(info.protocolVersion == "2025-06-18")
        let methods = transport.sent.compactMap { $0["method"]?.stringValue }
        #expect(methods == ["initialize", "notifications/initialized"])
        #expect(transport.sent[0]["params"]?["clientInfo"]?["name"]?.stringValue == "Shelf")
        #expect(transport.sent[1]["id"] == nil)
        await client.close()
        #expect(transport.isClosed)
    }

    @Test func listToolsFollowsCursors() async throws {
        let client = MCPClient(transport: MockTransport.standard())
        _ = try await client.connect()
        let tools = try await client.listTools()
        #expect(tools.map(\.name) == ["echo", "speak"])
        #expect(tools[0].inputSchema["required"] == ["text"])
        await client.close()
    }

    @Test func callToolParsesTextAndAudio() async throws {
        let audio = Data([1, 2, 3]).base64EncodedString()
        let transport = MockTransport.standard { name, args in
            ["content": [
                ["type": "text", "text": .string("said \(args["text"]?.stringValue ?? "") via \(name)")],
                ["type": "audio", "data": .string(audio), "mimeType": "audio/mpeg"],
            ]]
        }
        let client = MCPClient(transport: transport)
        _ = try await client.connect()
        let result = try await client.callTool(name: "speak", arguments: ["text": "hello"])
        #expect(result.isError == false)
        #expect(result.text == "said hello via speak")
        #expect(result.audio?.data == Data([1, 2, 3]))
        #expect(result.audio?.mimeType == "audio/mpeg")
        await client.close()
    }

    @Test func callToolReportsToolErrors() async throws {
        let transport = MockTransport.standard { _, _ in
            ["content": [["type": "text", "text": "bad key"]], "isError": true]
        }
        let client = MCPClient(transport: transport)
        _ = try await client.connect()
        let result = try await client.callTool(name: "speak", arguments: [:])
        #expect(result.isError)
        #expect(result.text == "bad key")
        await client.close()
    }

    @Test func rpcErrorsThrow() async throws {
        let client = MCPClient(transport: MockTransport.standard())
        _ = try await client.connect()
        await #expect(throws: MCPError.rpc(code: -32601, message: "Method not found")) {
            _ = try await client.request("resources/list", params: nil)
        }
        await client.close()
    }

    @Test func silentServerTimesOut() async throws {
        let client = MCPClient(transport: MockTransport { _ in [] }, timeout: .milliseconds(100))
        await #expect(throws: MCPError.timeout(method: "initialize")) {
            _ = try await client.connect()
        }
        await client.close()
    }

    @Test func answersServerPings() async throws {
        let transport = MockTransport.standard()
        let client = MCPClient(transport: transport)
        _ = try await client.connect()
        await client.receive(try JSONEncoder().encode(["jsonrpc": "2.0", "id": "p1", "method": "ping"] as JSONValue))
        try await Task.sleep(for: .milliseconds(50))
        #expect(transport.sent.contains { $0["id"] == "p1" && $0["result"] != nil })
        await client.close()
    }
}

struct SSEParserTests {
    @Test func collectsDataLinesIntoEvents() {
        let text = "event: message\ndata: {\"a\":1}\n\n: comment\ndata: line1\ndata: line2\n\n"
        #expect(SSEParser.events(in: text) == [#"{"a":1}"#, "line1\nline2"])
    }

    @Test func handlesCarriageReturnsAndATrailingEvent() {
        #expect(SSEParser.events(in: "data: one\r\n\r\ndata:two") == ["one", "two"])
    }
}
