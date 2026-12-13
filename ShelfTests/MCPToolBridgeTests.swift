import Foundation
import Testing
@testable import Shelf
#if canImport(FoundationModels)
import FoundationModels
#endif

struct MCPToolNamingTests {
    @Test func namesAreModelSafe() {
        #expect(MCPToolNaming.modelName(server: "Eleven Labs!", tool: "text-to-speech") == "eleven_labs_text_to_speech")
        #expect(MCPToolNaming.modelName(server: "日本", tool: "echo") == "tool_echo")
    }

    @Test func duplicateNamesGetASuffix() {
        let first = MCPToolNaming.modelName(server: "a", tool: "b")
        #expect(MCPToolNaming.modelName(server: "a", tool: "b", taken: [first]) == "a_b_2")
    }

    @Test func namesAreLimitedInLength() {
        let name = MCPToolNaming.modelName(server: String(repeating: "s", count: 50), tool: String(repeating: "t", count: 80))
        #expect(name.count <= 60)
    }
}

@MainActor
struct ToolApprovalTests {
    private func server(confirm: Bool) -> MCPServerConfig {
        var server = MCPServerConfig(name: "Voice", kind: .local)
        server.confirmToolCalls = confirm
        return server
    }

    @Test func serversWithoutConfirmationAreAllowedImmediately() async {
        let approval = ToolApproval()
        #expect(await approval.authorize(server: server(confirm: false), toolName: "speak", arguments: [:]))
        #expect(approval.pending == nil)
    }

    @Test func waitsForTheReaderAndHonoursTheirChoice() async throws {
        let approval = ToolApproval()
        let server = server(confirm: true)
        let allowed = Task { await approval.authorize(server: server, toolName: "speak", arguments: ["text": "hi"]) }
        while approval.pending == nil { await Task.yield() }
        let request = try #require(approval.pending)
        #expect(request.argumentsPreview == "text: hi")
        approval.resolve(request, .deny)
        #expect(await allowed.value == false)
        #expect(approval.pending == nil)
    }

    @Test func alwaysAllowSkipsLaterQuestions() async throws {
        let approval = ToolApproval()
        let server = server(confirm: true)
        let first = Task { await approval.authorize(server: server, toolName: "speak", arguments: [:]) }
        while approval.pending == nil { await Task.yield() }
        approval.resolve(try #require(approval.pending), .alwaysAllow)
        #expect(await first.value)
        #expect(await approval.authorize(server: server, toolName: "speak", arguments: [:]))
        ToolApproval.alwaysAllowed.remove(server.id)
    }

    @Test func denyAllReleasesEveryWaitingCall() async {
        let approval = ToolApproval()
        let server = server(confirm: true)
        let calls = [
            Task { await approval.authorize(server: server, toolName: "a", arguments: [:]) },
            Task { await approval.authorize(server: server, toolName: "b", arguments: [:]) },
        ]
        while approval.queue.count < 2 { await Task.yield() }
        approval.denyAll()
        for call in calls { #expect(await call.value == false) }
    }
}

struct AudioFileDetectionTests {
    @Test func findsAnAudioFileNamedInTheText() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "shelf-tts-\(UUID().uuidString).mp3")
        try Data([0]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let result = MCPToolResult(content: [.text("Success. File saved as: \(file.path). Voice used: Rachel")], isError: false)
        #expect(MCPAudioPlayer.audioFile(in: result)?.path == file.path)
    }

    @Test func ignoresMissingAndNonAudioFiles() {
        let result = MCPToolResult(content: [.text("Saved /tmp/definitely-missing-\(UUID().uuidString).mp3 and /etc/hosts")], isError: false)
        #expect(MCPAudioPlayer.audioFile(in: result) == nil)
    }
}

#if canImport(FoundationModels)
struct JSONSchemaConverterTests {
    @Test func convertsTypicalToolSchemas() throws {
        guard #available(macOS 26, *) else { return }
        let schema: JSONValue = [
            "type": "object",
            "properties": [
                "text": ["type": "string", "description": "What to say"],
                "voice": ["type": "string", "enum": ["Rachel", "Adam"]],
                "speed": ["type": "number"],
                "repeat": ["type": "integer"],
                "save": ["type": "boolean"],
                "tags": ["type": "array", "items": ["type": "string"]],
                "options": ["type": "object", "properties": ["format": ["type": ["string", "null"]]]],
                "anything": [:],
            ],
            "required": ["text"],
        ]
        _ = try JSONSchemaConverter.generationSchema(for: schema, name: "speak_arguments")
    }

    @Test func emptySchemasStillConvert() throws {
        guard #available(macOS 26, *) else { return }
        _ = try JSONSchemaConverter.generationSchema(for: ["type": "object"], name: "ping_arguments")
        _ = try JSONSchemaConverter.generationSchema(for: [:], name: "bare_arguments")
    }

    @Test func modelToolPassesArgumentsAsJSON() async throws {
        guard #available(macOS 26, *) else { return }
        let binding = CompanionToolBinding(
            modelName: "voice_speak",
            description: "Say text",
            inputSchema: ["type": "object", "properties": ["text": ["type": "string"]]]
        ) { arguments in
            "got \(arguments["text"]?.stringValue ?? "nothing")"
        }
        let tool = try MCPModelTool(binding)
        #expect(tool.name == "voice_speak")
        let output = try await tool.call(arguments: GeneratedContent(properties: ["text": "hello"]))
        #expect(output == "got hello")
    }
}
#endif
