import Foundation

struct MCPServerInfo: Sendable, Equatable {
    var name: String
    var version: String
    var protocolVersion: String
    var instructions: String?
}

struct MCPToolInfo: Sendable, Hashable, Identifiable {
    var name: String
    var title: String?
    var description: String
    var inputSchema: JSONValue

    var id: String { name }
    var displayName: String { title ?? name }
}

struct MCPAudio: Sendable, Equatable {
    var data: Data
    var mimeType: String
}

enum MCPContent: Sendable, Equatable {
    case text(String)
    case audio(MCPAudio)
    case image(Data, mimeType: String)
    case resourceLink(uri: String, name: String?, mimeType: String?)
    case resource(uri: String, text: String?, blob: Data?, mimeType: String?)
    case other(String)
}

struct MCPToolResult: Sendable, Equatable {
    var content: [MCPContent]
    var isError: Bool

    /// All text in the result: text blocks, embedded text resources, and the names of linked resources.
    var text: String {
        content.compactMap { item -> String? in
            switch item {
            case .text(let text): text
            case .resource(_, let text?, _, _): text
            case .resourceLink(let uri, let name, _): name.map { "\($0) (\(uri))" } ?? uri
            default: nil
            }
        }
        .joined(separator: "\n")
    }

    /// The first playable audio: an audio block, or an embedded audio resource.
    var audio: MCPAudio? {
        for item in content {
            switch item {
            case .audio(let audio): return audio
            case .resource(_, _, let blob?, let mime?) where mime.hasPrefix("audio/"): return MCPAudio(data: blob, mimeType: mime)
            default: continue
            }
        }
        return nil
    }

    /// URIs of linked resources, in order (a server may answer with a file it wrote).
    var linkedURIs: [String] {
        content.compactMap { item in
            switch item {
            case .resourceLink(let uri, _, _): uri
            case .resource(let uri, nil, nil, _): uri
            default: nil
            }
        }
    }

    init(content: [MCPContent], isError: Bool) {
        self.content = content
        self.isError = isError
    }

    init(json: JSONValue) {
        isError = json["isError"]?.boolValue ?? false
        content = (json["content"]?.arrayValue ?? []).map(Self.parse)
        if content.isEmpty, let structured = json["structuredContent"] {
            content = [.text(structured.jsonString)]
        }
    }

    private static func parse(_ item: JSONValue) -> MCPContent {
        let type = item["type"]?.stringValue ?? ""
        switch type {
        case "text":
            return .text(item["text"]?.stringValue ?? "")
        case "audio", "image":
            let data = item["data"]?.stringValue.flatMap { Data(base64Encoded: $0) } ?? Data()
            let mime = item["mimeType"]?.stringValue ?? (type == "audio" ? "audio/wav" : "image/png")
            return type == "audio" ? .audio(MCPAudio(data: data, mimeType: mime)) : .image(data, mimeType: mime)
        case "resource_link":
            return .resourceLink(
                uri: item["uri"]?.stringValue ?? "",
                name: item["name"]?.stringValue,
                mimeType: item["mimeType"]?.stringValue
            )
        case "resource":
            let resource = item["resource"] ?? .null
            return .resource(
                uri: resource["uri"]?.stringValue ?? "",
                text: resource["text"]?.stringValue,
                blob: resource["blob"]?.stringValue.flatMap { Data(base64Encoded: $0) },
                mimeType: resource["mimeType"]?.stringValue
            )
        default:
            return .other(type)
        }
    }
}

/// A JSON-RPC 2.0 client for one MCP server. It covers what Shelf needs: the handshake, listing tools and calling them.
actor MCPClient {
    static let protocolVersion = "2025-06-18"

    private let transport: MCPTransport
    private let timeout: Duration
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var timers: [Int: Task<Void, Never>] = [:]
    private var reader: Task<Void, Never>?
    private var isClosed = false
    private(set) var serverInfo: MCPServerInfo?

    init(transport: MCPTransport, timeout: Duration = .seconds(30)) {
        self.transport = transport
        self.timeout = timeout
    }

    /// Opens the transport and performs the MCP handshake.
    func connect() async throws -> MCPServerInfo {
        let stream = try await transport.start()
        reader = Task { [weak self] in
            do {
                for try await data in stream {
                    await self?.receive(data)
                }
                await self?.failAll(MCPError.disconnected)
            } catch {
                await self?.failAll(error)
            }
        }
        let result = try await request("initialize", params: [
            "protocolVersion": .string(Self.protocolVersion),
            "capabilities": [:],
            "clientInfo": ["name": "Shelf", "version": .string(Self.appVersion)],
        ])
        let info = MCPServerInfo(
            name: result["serverInfo"]?["name"]?.stringValue ?? "MCP server",
            version: result["serverInfo"]?["version"]?.stringValue ?? "",
            protocolVersion: result["protocolVersion"]?.stringValue ?? Self.protocolVersion,
            instructions: result["instructions"]?.stringValue
        )
        serverInfo = info
        try await notify("notifications/initialized")
        return info
    }

    func listTools() async throws -> [MCPToolInfo] {
        var tools: [MCPToolInfo] = []
        var cursor: String?
        var pages = 0
        repeat {
            let result = try await request("tools/list", params: cursor.map { ["cursor": .string($0)] })
            for tool in result["tools"]?.arrayValue ?? [] {
                guard let name = tool["name"]?.stringValue else { continue }
                tools.append(MCPToolInfo(
                    name: name,
                    title: tool["title"]?.stringValue ?? tool["annotations"]?["title"]?.stringValue,
                    description: tool["description"]?.stringValue ?? "",
                    inputSchema: tool["inputSchema"] ?? ["type": "object"]
                ))
            }
            cursor = result["nextCursor"]?.stringValue
            pages += 1
        } while cursor != nil && pages < 20
        return tools
    }

    func callTool(name: String, arguments: JSONValue) async throws -> MCPToolResult {
        let result = try await request("tools/call", params: ["name": .string(name), "arguments": arguments])
        return MCPToolResult(json: result)
    }

    /// Sends a request and waits for its response.
    func request(_ method: String, params: JSONValue?) async throws -> JSONValue {
        guard !isClosed else { throw MCPError.notConnected }
        let id = nextID
        nextID += 1
        var message: [String: JSONValue] = ["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method)]
        if let params { message["params"] = params }
        let data = try JSONEncoder().encode(JSONValue.object(message))
        let transport = transport
        let timeout = timeout

        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            timers[id] = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                await self?.resolve(id, with: .failure(MCPError.timeout(method: method)))
            }
            Task { [weak self] in
                do {
                    try await transport.send(data)
                } catch {
                    await self?.resolve(id, with: .failure(error))
                }
            }
        }
    }

    func notify(_ method: String, params: JSONValue? = nil) async throws {
        var message: [String: JSONValue] = ["jsonrpc": "2.0", "method": .string(method)]
        if let params { message["params"] = params }
        try await transport.send(JSONEncoder().encode(JSONValue.object(message)))
    }

    func close() async {
        reader?.cancel()
        reader = nil
        failAll(MCPError.disconnected)
        await transport.close()
    }

    /// Handles one message from the server.
    func receive(_ data: Data) async {
        guard let message = try? JSONDecoder().decode(JSONValue.self, from: data) else { return }
        if let batch = message.arrayValue {
            for item in batch { await handle(item) }
        } else {
            await handle(message)
        }
    }

    private func handle(_ message: JSONValue) async {
        if let method = message["method"]?.stringValue {
            // A request from the server needs an answer; notifications don't.
            guard let id = message["id"] else { return }
            let reply: JSONValue = method == "ping"
                ? ["jsonrpc": "2.0", "id": id, "result": [:]]
                : ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": .string("Shelf doesn't support \(method)")]]
            try? await transport.send(JSONEncoder().encode(reply))
            return
        }
        guard let id = message["id"]?.intValue ?? message["id"]?.stringValue.flatMap({ Int($0) }) else { return }
        if let error = message["error"] {
            let code = error["code"]?.intValue ?? -32603
            let text = error["message"]?.stringValue ?? "Unknown error"
            resolve(id, with: .failure(MCPError.rpc(code: code, message: text)))
        } else {
            resolve(id, with: .success(message["result"] ?? .null))
        }
    }

    private func resolve(_ id: Int, with result: Result<JSONValue, Error>) {
        timers.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.resume(with: result)
    }

    private func failAll(_ error: Error) {
        isClosed = true
        for id in Array(pending.keys) {
            resolve(id, with: .failure(error))
        }
    }

    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}
