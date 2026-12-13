import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// An MCP tool prepared for the companion: a model-safe name plus the closure that runs it.
struct CompanionToolBinding: Sendable {
    let modelName: String
    let description: String
    let inputSchema: JSONValue
    /// Runs the tool. It returns text for the model and never throws for tool-level failures, so the answer can continue.
    let invoke: @Sendable (JSONValue) async throws -> String
}

enum MCPToolNaming {
    /// A name the model can call: the server and tool names joined, limited to letters, digits and underscores.
    static func modelName(server: String, tool: String, taken: Set<String> = []) -> String {
        let base = String(sanitize(server).prefix(20)) + "_" + sanitize(tool)
        var name = String(base.prefix(60))
        var suffix = 2
        while taken.contains(name) {
            name = String(base.prefix(56)) + "_\(suffix)"
            suffix += 1
        }
        return name
    }

    private static func sanitize(_ text: String) -> String {
        let mapped = text.lowercased().unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII ? Character(scalar) : "_"
        }
        let collapsed = String(mapped).split(separator: "_", omittingEmptySubsequences: true).joined(separator: "_")
        return collapsed.isEmpty ? "tool" : collapsed
    }
}

// MARK: - Approval

struct ToolApprovalRequest: Identifiable, Equatable {
    let id = UUID()
    let serverID: UUID
    let serverName: String
    let toolName: String
    let isRemote: Bool
    let argumentsPreview: String
}

/// Asks the reader before the companion calls a tool, for servers that require it.
@MainActor @Observable
final class ToolApproval {
    enum Decision { case allowOnce, alwaysAllow, deny }

    /// Servers the reader chose “Always Allow” for. Lasts until Shelf quits.
    static var alwaysAllowed: Set<UUID> = []

    private(set) var queue: [ToolApprovalRequest] = []
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<Bool, Never>] = [:]

    var pending: ToolApprovalRequest? { queue.first }

    func authorize(server: MCPServerConfig, toolName: String, arguments: JSONValue) async -> Bool {
        guard server.confirmToolCalls, !Self.alwaysAllowed.contains(server.id) else { return true }
        let request = ToolApprovalRequest(
            serverID: server.id,
            serverName: server.name,
            toolName: toolName,
            isRemote: server.isRemote,
            argumentsPreview: CompanionContext.clip(Self.preview(arguments), budget: 400)
        )
        return await withCheckedContinuation { continuation in
            waiting[request.id] = continuation
            queue.append(request)
        }
    }

    func resolve(_ request: ToolApprovalRequest, _ decision: Decision) {
        if decision == .alwaysAllow { Self.alwaysAllowed.insert(request.serverID) }
        queue.removeAll { $0.id == request.id }
        waiting.removeValue(forKey: request.id)?.resume(returning: decision != .deny)
        // Other waiting calls to a server that's now always allowed go ahead too.
        if decision == .alwaysAllow {
            for other in queue where other.serverID == request.serverID {
                resolve(other, .allowOnce)
            }
        }
    }

    func denyAll() {
        for request in queue { resolve(request, .deny) }
    }

    private static func preview(_ arguments: JSONValue) -> String {
        guard let object = arguments.objectValue, !object.isEmpty else { return "No arguments" }
        return object.sorted { $0.key < $1.key }.map { key, value in
            "\(key): \(value.stringValue ?? value.jsonString)"
        }
        .joined(separator: "\n")
    }
}

// MARK: - Foundation Models bridge

#if canImport(FoundationModels)
/// Converts an MCP tool's JSON Schema into a schema the on-device model can fill in.
@available(macOS 26, *)
enum JSONSchemaConverter {
    static func generationSchema(for schema: JSONValue, name: String) throws -> GenerationSchema {
        try GenerationSchema(root: dynamicSchema(for: schema, name: name), dependencies: [])
    }

    static func dynamicSchema(for schema: JSONValue, name: String, depth: Int = 0) -> DynamicGenerationSchema {
        let description = schema["description"]?.stringValue
        if let choices = schema["enum"]?.arrayValue?.compactMap(\.stringValue), !choices.isEmpty {
            return DynamicGenerationSchema(name: name, description: description, anyOf: choices)
        }
        switch primaryType(of: schema) {
        case "object":
            guard depth < 4 else { return DynamicGenerationSchema(type: String.self) }
            let required = Set((schema["required"]?.arrayValue ?? []).compactMap(\.stringValue))
            let properties = (schema["properties"]?.objectValue ?? [:]).sorted { $0.key < $1.key }.map { key, child in
                DynamicGenerationSchema.Property(
                    name: key,
                    description: child["description"]?.stringValue,
                    schema: dynamicSchema(for: child, name: "\(name)_\(key)", depth: depth + 1),
                    isOptional: !required.contains(key)
                )
            }
            return DynamicGenerationSchema(name: name, description: description, properties: properties)
        case "array":
            let items = schema["items"] ?? ["type": "string"]
            return DynamicGenerationSchema(arrayOf: dynamicSchema(for: items, name: "\(name)_item", depth: depth + 1))
        case "integer":
            return DynamicGenerationSchema(type: Int.self)
        case "number":
            return DynamicGenerationSchema(type: Double.self)
        case "boolean":
            return DynamicGenerationSchema(type: Bool.self)
        default:
            return DynamicGenerationSchema(type: String.self)
        }
    }

    /// The schema's type, ignoring "null" in type unions. Untyped schemas with properties count as objects.
    private static func primaryType(of schema: JSONValue) -> String {
        if let type = schema["type"]?.stringValue { return type }
        if let types = schema["type"]?.arrayValue?.compactMap(\.stringValue), let first = types.first(where: { $0 != "null" }) {
            return first
        }
        return schema["properties"] != nil ? "object" : "string"
    }
}

/// An MCP tool the on-device model can call. Its arguments are only known at runtime, so they arrive as `GeneratedContent`.
@available(macOS 26, *)
struct MCPModelTool: Tool {
    let name: String
    let description: String
    let parameters: GenerationSchema
    private let invoke: @Sendable (JSONValue) async throws -> String

    init(_ binding: CompanionToolBinding) throws {
        name = binding.modelName
        description = CompanionContext.clip(binding.description.isEmpty ? binding.modelName : binding.description, budget: 300)
        parameters = try JSONSchemaConverter.generationSchema(for: binding.inputSchema, name: binding.modelName + "_arguments")
        invoke = binding.invoke
    }

    @concurrent func call(arguments: GeneratedContent) async throws -> String {
        let json = (try? JSONValue(jsonString: arguments.jsonString)) ?? [:]
        return try await invoke(json.objectValue == nil ? [:] : json)
    }
}
#endif
