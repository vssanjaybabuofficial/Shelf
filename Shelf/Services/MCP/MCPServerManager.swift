import AppKit
import Foundation
import Observation

enum MCPServerStatus: Equatable, Sendable {
    case off
    case connecting
    case connected([MCPToolInfo])
    case failed(message: String, log: String)

    var tools: [MCPToolInfo] {
        if case .connected(let tools) = self { return tools }
        return []
    }
}

/// A tool together with the server that provides it.
struct MCPToolReference: Codable, Hashable, Sendable {
    var serverID: UUID
    var toolName: String
}

/// Owns every configured MCP server: storage, connections, and calls. Shared by the Settings and reader windows.
@MainActor @Observable
final class MCPServerManager {
    static let shared = MCPServerManager(store: .default)

    /// The on-device model has a small context window, so the companion is offered at most this many tools.
    static let companionToolLimit = 8

    private(set) var servers: [MCPServerConfig] = []
    private(set) var statuses: [UUID: MCPServerStatus] = [:]
    private(set) var saveError: String?

    @ObservationIgnored private let store: MCPConfigStore
    @ObservationIgnored private let makeTransport: (MCPServerConfig) throws -> MCPTransport
    @ObservationIgnored private var connections: [UUID: (client: MCPClient, transport: MCPTransport)] = [:]
    @ObservationIgnored private var inFlight: [UUID: Task<[MCPToolInfo], Error>] = [:]
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?

    init(store: MCPConfigStore, makeTransport: @escaping (MCPServerConfig) throws -> MCPTransport = { try $0.makeTransport() }) {
        self.store = store
        self.makeTransport = makeTransport
        servers = store.load()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.terminateLocalServers() }
        }
    }

    func status(of id: UUID) -> MCPServerStatus { statuses[id] ?? .off }
    func server(_ id: UUID) -> MCPServerConfig? { servers.first { $0.id == id } }

    // MARK: Editing

    func add(_ server: MCPServerConfig) {
        servers.append(server)
        persist()
    }

    func update(_ server: MCPServerConfig) {
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return add(server) }
        let changed = servers[index] != server
        servers[index] = server
        persist()
        if changed { disconnect(server.id) }
    }

    func remove(_ id: UUID) {
        servers.removeAll { $0.id == id }
        persist()
        disconnect(id)
        statuses[id] = nil
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        guard var server = server(id) else { return }
        server.isEnabled = enabled
        update(server)
    }

    private func persist() {
        do {
            try store.save(servers)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    // MARK: Connections

    /// Connects (once) and returns the server's tools.
    @discardableResult
    func connect(_ id: UUID) async throws -> [MCPToolInfo] {
        if connections[id] != nil, case .connected(let tools) = status(of: id) { return tools }
        if let task = inFlight[id] { return try await task.value }
        guard let config = server(id) else { throw MCPError.notConnected }

        statuses[id] = .connecting
        let task = Task { () throws -> [MCPToolInfo] in
            let transport = try makeTransport(config)
            let client = MCPClient(transport: transport, timeout: .seconds(60))
            do {
                _ = try await client.connect()
                let tools = try await client.listTools()
                connections[id] = (client, transport)
                return tools
            } catch {
                await client.close()
                throw ConnectionFailure(underlying: error, log: (transport as? StdioTransport)?.stderrTail ?? "")
            }
        }
        inFlight[id] = task
        defer { inFlight[id] = nil }
        do {
            let tools = try await task.value
            statuses[id] = .connected(tools)
            return tools
        } catch let failure as ConnectionFailure {
            statuses[id] = .failed(message: failure.localizedDescription, log: failure.log)
            throw failure
        } catch {
            statuses[id] = .failed(message: error.localizedDescription, log: "")
            throw error
        }
    }

    func disconnect(_ id: UUID) {
        inFlight[id]?.cancel()
        inFlight[id] = nil
        if let connection = connections.removeValue(forKey: id) {
            Task { await connection.client.close() }
        }
        if statuses[id] != nil { statuses[id] = .off }
    }

    func call(_ reference: MCPToolReference, arguments: JSONValue) async throws -> MCPToolResult {
        guard server(reference.serverID)?.isEnabled == true else { throw MCPError.notConnected }
        try await connect(reference.serverID)
        guard let client = connections[reference.serverID]?.client else { throw MCPError.notConnected }
        do {
            return try await client.callTool(name: reference.toolName, arguments: arguments)
        } catch MCPError.disconnected, MCPError.notConnected {
            // The server went away (it exited, or a remote session expired): reconnect once and retry.
            disconnect(reference.serverID)
            try await connect(reference.serverID)
            guard let client = connections[reference.serverID]?.client else { throw MCPError.notConnected }
            return try await client.callTool(name: reference.toolName, arguments: arguments)
        }
    }

    /// Connects to a config that may not be saved yet, lists its tools, and disconnects.
    func test(_ config: MCPServerConfig) async -> Result<[MCPToolInfo], ConnectionFailure> {
        let transport: MCPTransport
        do {
            transport = try makeTransport(config)
        } catch {
            return .failure(ConnectionFailure(underlying: error, log: ""))
        }
        let client = MCPClient(transport: transport, timeout: .seconds(60))
        defer { Task { await client.close() } }
        do {
            _ = try await client.connect()
            return .success(try await client.listTools())
        } catch {
            return .failure(ConnectionFailure(underlying: error, log: (transport as? StdioTransport)?.stderrTail ?? ""))
        }
    }

    /// Tools the companion may use: from enabled servers marked "Use with Companion", connecting as needed.
    /// Servers that fail to connect are skipped. At most `companionToolLimit` tools are returned.
    func companionTools() async -> [(server: MCPServerConfig, tool: MCPToolInfo)] {
        var result: [(MCPServerConfig, MCPToolInfo)] = []
        for server in servers where server.isEnabled && server.useWithCompanion {
            guard let tools = try? await connect(server.id) else { continue }
            for tool in tools {
                guard result.count < Self.companionToolLimit else { return result }
                result.append((server, tool))
            }
        }
        return result
    }

    /// How many tools the companion would see, counting only servers already connected.
    var connectedCompanionToolCount: Int {
        servers.filter { $0.isEnabled && $0.useWithCompanion }.reduce(0) { $0 + status(of: $1.id).tools.count }
    }

    /// Every tool of every connected, enabled server, for pickers.
    var availableTools: [(server: MCPServerConfig, tool: MCPToolInfo)] {
        servers.filter(\.isEnabled).flatMap { server in status(of: server.id).tools.map { (server, $0) } }
    }

    func tool(_ reference: MCPToolReference) -> MCPToolInfo? {
        status(of: reference.serverID).tools.first { $0.name == reference.toolName }
    }

    func shutdownAll() async {
        for id in Array(connections.keys) {
            if let connection = connections.removeValue(forKey: id) { await connection.client.close() }
            statuses[id] = .off
        }
    }

    /// Called as the app quits: stop local server processes right away, without waiting on anything.
    private func terminateLocalServers() {
        for connection in connections.values {
            (connection.transport as? StdioTransport)?.terminateNow()
        }
        connections.removeAll()
    }
}

struct ConnectionFailure: LocalizedError {
    var underlying: Error
    var log: String
    var errorDescription: String? { underlying.localizedDescription }
}
