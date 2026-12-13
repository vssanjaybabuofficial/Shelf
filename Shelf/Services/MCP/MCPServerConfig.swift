import Foundation
import Security

/// One environment variable or HTTP header. Secret values are kept in the Keychain, never in the config file.
struct MCPKeyValue: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var key: String
    var value: String
    var isSecret: Bool

    init(key: String, value: String, isSecret: Bool? = nil) {
        self.key = key
        self.value = value
        self.isSecret = isSecret ?? Self.looksSecret(key)
    }

    /// Names that usually hold credentials, such as `ELEVENLABS_API_KEY` or `Authorization`.
    static func looksSecret(_ key: String) -> Bool {
        let upper = key.uppercased()
        return ["KEY", "TOKEN", "SECRET", "PASSWORD", "AUTH", "CREDENTIAL"].contains { upper.contains($0) }
    }
}

struct MCPServerConfig: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        case local, remote
    }

    var id = UUID()
    var name: String
    var kind: Kind
    var isEnabled = true
    var useWithCompanion = true
    var confirmToolCalls = true
    // Local servers
    var command = ""
    var arguments: [String] = []
    var environment: [MCPKeyValue] = []
    // Remote servers
    var url = ""
    var headers: [MCPKeyValue] = []

    var isRemote: Bool { kind == .remote }

    /// A one-line description for lists: the command line, or the server's host.
    var summary: String {
        switch kind {
        case .local: ShellWords.join([command] + arguments)
        case .remote: URL(string: url)?.host() ?? url
        }
    }

    func makeTransport() throws -> MCPTransport {
        switch kind {
        case .local:
            let command = command.trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty else { throw MCPError.launchFailed("No command is set.") }
            return StdioTransport(command: command, arguments: arguments, environment: Self.dictionary(environment))
        case .remote:
            guard let url = URL(string: url.trimmingCharacters(in: .whitespaces)),
                  let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host() != nil
            else { throw MCPError.launchFailed("The server URL isn't valid.") }
            return HTTPTransport(url: url, headers: Self.dictionary(headers))
        }
    }

    private static func dictionary(_ pairs: [MCPKeyValue]) -> [String: String] {
        Dictionary(
            pairs.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty }.map { ($0.key, $0.value) },
            uniquingKeysWith: { _, last in last }
        )
    }
}

/// Splits and joins command lines the way a shell would for simple quoting.
enum ShellWords {
    static func split(_ line: String) -> [String] {
        var words: [String] = []
        var current = ""
        var inWord = false
        var quote: Character?
        var escaping = false
        for character in line {
            if escaping {
                current.append(character)
                escaping = false
                inWord = true
            } else if character == "\\" && quote != "'" {
                escaping = true
            } else if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                inWord = true
            } else if character.isWhitespace {
                if inWord { words.append(current) }
                current = ""
                inWord = false
            } else {
                current.append(character)
                inWord = true
            }
        }
        if inWord { words.append(current) }
        return words
    }

    static func join(_ words: [String]) -> String {
        words.filter { !$0.isEmpty }.map { word in
            word.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" })
                ? "\"" + word.replacingOccurrences(of: "\"", with: "\\\"") + "\""
                : word
        }
        .joined(separator: " ")
    }
}

// MARK: - Secrets

protocol SecretStore: Sendable {
    func read(account: String) -> Data?
    func write(_ data: Data, account: String) throws
    func delete(account: String)
}

/// Generic-password items in the login Keychain, one per server.
struct KeychainSecretStore: SecretStore {
    var service = "app.shelf.Shelf.mcp"

    func read(account: String) -> Data? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func write(_ data: Data, account: String) throws {
        let status = SecItemUpdate(baseQuery(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = baseQuery(account)
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "Shelf MCP server secrets"
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw SecretStoreError(status: added) }
        } else if status != errSecSuccess {
            throw SecretStoreError(status: status)
        }
    }

    func delete(account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

struct SecretStoreError: LocalizedError {
    var status: OSStatus
    var errorDescription: String? {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "status \(status)"
        return "The Keychain refused to save the server's secrets (\(message))."
    }
}

// MARK: - Store

/// Keeps server configs in `mcp-servers.json` in the library folder, with secret values moved to a `SecretStore`.
struct MCPConfigStore: Sendable {
    let fileURL: URL
    let secrets: SecretStore

    static let `default` = MCPConfigStore(
        fileURL: LibraryPaths.default.root.appending(path: "mcp-servers.json"),
        secrets: KeychainSecretStore()
    )

    func load() -> [MCPServerConfig] {
        guard let data = try? Data(contentsOf: fileURL),
              let servers = try? JSONDecoder().decode([MCPServerConfig].self, from: data)
        else { return [] }
        return servers.map(withSecrets)
    }

    func save(_ servers: [MCPServerConfig]) throws {
        let previousIDs = Set(((try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([MCPServerConfig].self, from: $0) } ?? []).map(\.id))

        var stripped: [MCPServerConfig] = []
        for server in servers {
            var copy = server
            var secretValues: [String: String] = [:]
            copy.environment = server.environment.map { pair in
                guard pair.isSecret else { return pair }
                secretValues["env." + pair.key] = pair.value
                var blank = pair
                blank.value = ""
                return blank
            }
            copy.headers = server.headers.map { pair in
                guard pair.isSecret else { return pair }
                secretValues["header." + pair.key] = pair.value
                var blank = pair
                blank.value = ""
                return blank
            }
            if secretValues.isEmpty {
                secrets.delete(account: server.id.uuidString)
            } else {
                try secrets.write(try JSONEncoder().encode(secretValues), account: server.id.uuidString)
            }
            stripped.append(copy)
        }
        for removed in previousIDs.subtracting(servers.map(\.id)) {
            secrets.delete(account: removed.uuidString)
        }

        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(stripped).write(to: fileURL, options: .atomic)
    }

    private func withSecrets(_ server: MCPServerConfig) -> MCPServerConfig {
        guard let data = secrets.read(account: server.id.uuidString),
              let values = try? JSONDecoder().decode([String: String].self, from: data)
        else { return server }
        var copy = server
        copy.environment = server.environment.map { pair in
            var filled = pair
            if pair.isSecret, let value = values["env." + pair.key] { filled.value = value }
            return filled
        }
        copy.headers = server.headers.map { pair in
            var filled = pair
            if pair.isSecret, let value = values["header." + pair.key] { filled.value = value }
            return filled
        }
        return copy
    }
}

// MARK: - Import

/// Reads the `{"mcpServers": {…}}` block that MCP servers document in their READMEs.
enum MCPConfigImporter {
    enum ImportError: LocalizedError, Equatable {
        case invalidJSON
        case noServers

        var errorDescription: String? {
            switch self {
            case .invalidJSON: "That isn't valid JSON."
            case .noServers: "No servers were found. Paste a block with \"command\" or \"url\" entries."
            }
        }
    }

    static func parse(_ text: String) throws -> [MCPServerConfig] {
        guard let json = try? JSONValue(jsonString: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let root = json.objectValue
        else { throw ImportError.invalidJSON }

        let entries: [String: JSONValue]
        if let servers = (json["mcpServers"] ?? json["servers"])?.objectValue {
            entries = servers
        } else if isServer(json) {
            entries = ["MCP Server": json]
        } else {
            entries = root.filter { isServer($0.value) }
        }

        let servers = entries.sorted { $0.key < $1.key }.compactMap { name, entry in server(named: name, from: entry) }
        guard !servers.isEmpty else { throw ImportError.noServers }
        return servers
    }

    private static func isServer(_ value: JSONValue) -> Bool {
        value["command"] != nil || value["url"] != nil || value["serverUrl"] != nil
    }

    private static func server(named name: String, from entry: JSONValue) -> MCPServerConfig? {
        let pairs = { (value: JSONValue?) -> [MCPKeyValue] in
            (value?.objectValue ?? [:]).sorted { $0.key < $1.key }.map { key, value in
                MCPKeyValue(key: key, value: value.stringValue ?? value.jsonString)
            }
        }
        var server: MCPServerConfig
        if let url = (entry["url"] ?? entry["serverUrl"])?.stringValue {
            server = MCPServerConfig(name: name, kind: .remote)
            server.url = url
            server.headers = pairs(entry["headers"])
        } else if let command = entry["command"]?.stringValue {
            server = MCPServerConfig(name: name, kind: .local)
            server.command = command
            server.arguments = (entry["args"]?.arrayValue ?? []).compactMap(\.stringValue)
            server.environment = pairs(entry["env"])
        } else {
            return nil
        }
        server.isEnabled = !(entry["disabled"]?.boolValue ?? false)
        return server
    }
}
