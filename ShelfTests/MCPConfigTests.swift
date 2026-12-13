import Foundation
import Synchronization
import Testing
@testable import Shelf

final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let items = Mutex<[String: Data]>([:])
    var accounts: Set<String> { items.withLock { Set($0.keys) } }
    func read(account: String) -> Data? { items.withLock { $0[account] } }
    func write(_ data: Data, account: String) throws { items.withLock { $0[account] = data } }
    func delete(account: String) { _ = items.withLock { $0.removeValue(forKey: account) } }
}

private func temporaryStore() -> (MCPConfigStore, InMemorySecretStore) {
    let secrets = InMemorySecretStore()
    let url = FileManager.default.temporaryDirectory.appending(path: "mcp-\(UUID().uuidString).json")
    return (MCPConfigStore(fileURL: url, secrets: secrets), secrets)
}

struct MCPConfigStoreTests {
    @Test func secretsStayOutOfTheFileAndComeBackOnLoad() throws {
        let (store, secrets) = temporaryStore()
        var server = MCPServerConfig(name: "ElevenLabs", kind: .local)
        server.command = "uvx"
        server.arguments = ["elevenlabs-mcp"]
        server.environment = [MCPKeyValue(key: "ELEVENLABS_API_KEY", value: "sk-very-secret"), MCPKeyValue(key: "LANG", value: "en")]
        var remote = MCPServerConfig(name: "Remote", kind: .remote)
        remote.url = "https://example.test/mcp"
        remote.headers = [MCPKeyValue(key: "Authorization", value: "Bearer abc")]
        try store.save([server, remote])

        let fileText = try String(contentsOf: store.fileURL, encoding: .utf8)
        #expect(!fileText.contains("sk-very-secret"))
        #expect(!fileText.contains("Bearer abc"))
        #expect(fileText.contains("\"en\""))
        #expect(secrets.accounts == [server.id.uuidString, remote.id.uuidString])

        let loaded = store.load()
        #expect(loaded == [server, remote])
    }

    @Test func removingAServerDeletesItsSecrets() throws {
        let (store, secrets) = temporaryStore()
        var server = MCPServerConfig(name: "A", kind: .local)
        server.environment = [MCPKeyValue(key: "API_TOKEN", value: "x")]
        try store.save([server])
        #expect(secrets.accounts.count == 1)
        try store.save([])
        #expect(secrets.accounts.isEmpty)
    }

    @Test func missingFileLoadsAsEmpty() {
        #expect(temporaryStore().0.load().isEmpty)
    }
}

struct MCPConfigImporterTests {
    @Test func importsLocalAndRemoteServers() throws {
        let json = """
        {
          "mcpServers": {
            "ElevenLabs": {
              "command": "uvx",
              "args": ["elevenlabs-mcp"],
              "env": { "ELEVENLABS_API_KEY": "<insert-your-api-key-here>" }
            },
            "docs": {
              "type": "http",
              "url": "https://example.test/mcp",
              "headers": { "Authorization": "Bearer t" },
              "disabled": true
            }
          }
        }
        """
        let servers = try MCPConfigImporter.parse(json)
        #expect(servers.map(\.name) == ["ElevenLabs", "docs"])
        #expect(servers[0].kind == .local)
        #expect(servers[0].command == "uvx")
        #expect(servers[0].arguments == ["elevenlabs-mcp"])
        #expect(servers[0].environment.first?.isSecret == true)
        #expect(servers[1].kind == .remote)
        #expect(servers[1].url == "https://example.test/mcp")
        #expect(servers[1].headers.first?.isSecret == true)
        #expect(servers[1].isEnabled == false)
    }

    @Test func importsASingleServerObject() throws {
        let servers = try MCPConfigImporter.parse(#"{"command":"npx","args":["-y","@modelcontextprotocol/server-everything"]}"#)
        #expect(servers.count == 1)
        #expect(servers[0].summary == "npx -y @modelcontextprotocol/server-everything")
    }

    @Test func rejectsBadInput() {
        #expect(throws: MCPConfigImporter.ImportError.invalidJSON) { try MCPConfigImporter.parse("not json") }
        #expect(throws: MCPConfigImporter.ImportError.noServers) { try MCPConfigImporter.parse(#"{"theme":"dark"}"#) }
    }
}

struct ShellWordsTests {
    @Test func splitsWithQuotes() {
        #expect(ShellWords.split(#"-y "my server" --name='a b' plain\ space"#) == ["-y", "my server", "--name=a b", "plain space"])
        #expect(ShellWords.split("  ") == [])
        #expect(ShellWords.split(#"--empty """#) == ["--empty", ""])
    }

    @Test func joinQuotesWordsWithSpaces() {
        #expect(ShellWords.join(["npx", "my server"]) == #"npx "my server""#)
    }
}

@MainActor
struct MCPServerManagerTests {
    private func manager(servers: [MCPServerConfig]) throws -> MCPServerManager {
        let (store, _) = temporaryStore()
        try store.save(servers)
        return MCPServerManager(store: store) { _ in MockTransport.standard() }
    }

    @Test func connectsListsToolsAndCalls() async throws {
        let server = MCPServerConfig(name: "Mock", kind: .local)
        let manager = try manager(servers: [server])
        #expect(manager.status(of: server.id) == .off)
        let tools = try await manager.connect(server.id)
        #expect(tools.map(\.name) == ["echo", "speak"])
        #expect(manager.status(of: server.id).tools.count == 2)
        let result = try await manager.call(MCPToolReference(serverID: server.id, toolName: "echo"), arguments: ["text": "hi"])
        #expect(result.text == "ok")
        await manager.shutdownAll()
        #expect(manager.status(of: server.id) == .off)
    }

    @Test func companionToolsSkipServersNotMarkedForIt() async throws {
        let used = MCPServerConfig(name: "Used", kind: .local)
        var skipped = MCPServerConfig(name: "Skipped", kind: .local)
        skipped.useWithCompanion = false
        var disabled = MCPServerConfig(name: "Off", kind: .local)
        disabled.isEnabled = false
        let manager = try manager(servers: [used, skipped, disabled])
        let tools = await manager.companionTools()
        #expect(Set(tools.map(\.server.id)) == [used.id])
        await manager.shutdownAll()
    }

    @Test func companionToolsAreCapped() async throws {
        let servers = (0..<6).map { MCPServerConfig(name: "S\($0)", kind: .local) }
        let manager = try manager(servers: servers)
        let tools = await manager.companionTools()
        #expect(tools.count == MCPServerManager.companionToolLimit)
        await manager.shutdownAll()
    }

    @Test func failedConnectionsRecordTheError() async throws {
        let (store, _) = temporaryStore()
        let server = MCPServerConfig(name: "Broken", kind: .remote)
        try store.save([server])
        let manager = MCPServerManager(store: store)
        await #expect(throws: (any Error).self) { try await manager.connect(server.id) }
        guard case .failed(let message, _) = manager.status(of: server.id) else {
            Issue.record("expected a failed status")
            return
        }
        #expect(message.contains("URL"))
    }
}
