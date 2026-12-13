import Foundation
import Testing
@testable import Shelf

struct VoiceArgumentResolverTests {
    let ttsSchema: JSONValue = [
        "type": "object",
        "properties": [
            "voice_name": ["type": "string"],
            "text": ["type": "string"],
            "stability": ["type": "number"],
        ],
        "required": ["text"],
    ]

    @Test func picksTheTextArgument() {
        #expect(VoiceArgumentResolver.textArgument(in: ttsSchema) == "text")
        let other: JSONValue = ["type": "object", "properties": ["voice": ["type": "string"], "sentence": ["type": "string"]], "required": ["sentence"]]
        #expect(VoiceArgumentResolver.textArgument(in: other) == "sentence")
        #expect(VoiceArgumentResolver.textArgument(in: ["type": "object"]) == nil)
    }

    @Test func overridesWin() {
        #expect(VoiceArgumentResolver.textArgument(in: ttsSchema, override: " voice_name ") == "voice_name")
        #expect(VoiceArgumentResolver.textArgument(in: ttsSchema, override: "  ") == "text")
    }

    @Test func picksTheAudioArgumentAndFormat() {
        let pathSchema: JSONValue = ["type": "object", "properties": [
            "language": ["type": "string"], "input_file_path": ["type": "string"],
        ]]
        #expect(VoiceArgumentResolver.audioArgument(in: pathSchema) == "input_file_path")
        #expect(VoiceArgumentResolver.audioFormat(for: "input_file_path", setting: .automatic) == .path)

        let dataSchema: JSONValue = ["type": "object", "properties": ["audio_base64": ["type": "string"]], "required": ["audio_base64"]]
        #expect(VoiceArgumentResolver.audioArgument(in: dataSchema) == "audio_base64")
        #expect(VoiceArgumentResolver.audioFormat(for: "audio_base64", setting: .automatic) == .base64)
        #expect(VoiceArgumentResolver.audioFormat(for: "audio_base64", setting: .path) == .path)
    }

    @Test func buildsArguments() throws {
        #expect(VoiceArgumentResolver.readAloudArguments(text: "Hello", schema: ttsSchema) == ["text": "Hello"])

        let file = FileManager.default.temporaryDirectory.appending(path: "voice-\(UUID().uuidString).wav")
        try Data([1, 2]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let pathSchema: JSONValue = ["type": "object", "properties": ["file_path": ["type": "string"]]]
        #expect(try VoiceArgumentResolver.dictationArguments(file: file, schema: pathSchema) == ["file_path": .string(file.path)])
        let dataSchema: JSONValue = ["type": "object", "properties": ["audio_data": ["type": "string"]]]
        #expect(try VoiceArgumentResolver.dictationArguments(file: file, schema: dataSchema) == ["audio_data": .string(Data([1, 2]).base64EncodedString())])
    }
}

struct VoiceSettingsTests {
    @Test func roundTripsThroughUserDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "VoiceSettingsTests-\(UUID().uuidString)"))
        #expect(VoiceSettings.load(from: defaults) == VoiceSettings())
        var settings = VoiceSettings()
        settings.readAloud = MCPToolReference(serverID: UUID(), toolName: "text_to_speech")
        settings.readAloudArgument = "text"
        settings.dictate = MCPToolReference(serverID: UUID(), toolName: "speech_to_text")
        settings.dictationFormat = .base64
        settings.save(to: defaults)
        #expect(VoiceSettings.load(from: defaults) == settings)
    }
}
