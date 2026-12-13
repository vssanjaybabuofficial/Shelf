import AVFoundation
import Foundation
import Observation
import UniformTypeIdentifiers

/// Plays audio returned by MCP tools: inline `audio` content, or an audio file the tool wrote.
@MainActor @Observable
final class MCPAudioPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = MCPAudioPlayer()

    private(set) var isPlaying = false
    private(set) var lastError: String?
    @ObservationIgnored private var player: AVAudioPlayer?

    func play(_ audio: MCPAudio) {
        start { try AVAudioPlayer(data: audio.data, fileTypeHint: UTType(mimeType: audio.mimeType)?.identifier) }
    }

    func play(file: URL) {
        start { try AVAudioPlayer(contentsOf: file) }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    private func start(_ make: () throws -> AVAudioPlayer) {
        stop()
        do {
            let player = try make()
            player.delegate = self
            guard player.play() else { throw CocoaError(.fileReadCorruptFile) }
            self.player = player
            isPlaying = true
            lastError = nil
        } catch {
            lastError = "The audio couldn't be played (\(error.localizedDescription))."
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.player = nil
            self.isPlaying = false
        }
    }

    nonisolated private static let audioExtensions: Set<String> = ["mp3", "wav", "m4a", "aac", "aif", "aiff", "caf", "flac", "ogg", "opus"]

    /// An existing local audio file the result points to: a `file://` resource link, or an absolute path in its text.
    nonisolated static func audioFile(in result: MCPToolResult) -> URL? {
        var candidates: [String] = result.linkedURIs
        let pattern = #"(?:file://)?(/[^\s"'<>]+\.[A-Za-z0-9]{2,5})"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let text = result.text as NSString
            for match in regex.matches(in: result.text, range: NSRange(location: 0, length: text.length)) {
                candidates.append(text.substring(with: match.range(at: 1)))
            }
        }
        for candidate in candidates {
            let url = candidate.hasPrefix("file://")
                ? URL(string: candidate)
                : candidate.hasPrefix("/") ? URL(fileURLWithPath: candidate.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)"))) : nil
            guard let url, url.isFileURL,
                  audioExtensions.contains(url.pathExtension.lowercased()),
                  FileManager.default.fileExists(atPath: url.path)
            else { continue }
            return url
        }
        return nil
    }
}

// MARK: - Settings

/// Which MCP tools provide voice, stored in UserDefaults.
struct VoiceSettings: Codable, Equatable, Sendable {
    enum AudioFormat: String, Codable, Sendable, CaseIterable {
        case automatic, path, base64
    }

    var readAloud: MCPToolReference?
    /// The argument that receives the text. Empty means detect it from the tool's schema.
    var readAloudArgument = ""
    var dictate: MCPToolReference?
    /// The argument that receives the recording. Empty means detect it from the tool's schema.
    var dictateArgument = ""
    var dictationFormat: AudioFormat = .automatic

    static let defaultsKey = "voiceSettings"

    static func load(from defaults: UserDefaults = .standard) -> VoiceSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(VoiceSettings.self, from: data)
        else { return VoiceSettings() }
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.defaultsKey)
    }
}

/// Works out which arguments of a voice tool receive the text or the recording.
enum VoiceArgumentResolver {
    private static let textNames = ["text", "input", "content", "message", "prompt", "query"]
    private static let audioHints = ["path", "file", "audio", "url", "uri", "data"]

    static func textArgument(in schema: JSONValue, override: String = "") -> String? {
        if let name = trimmed(override) { return name }
        let strings = stringProperties(in: schema)
        if let named = textNames.lazy.compactMap({ name in strings.first { $0.name.lowercased() == name } }).first {
            return named.name
        }
        return (strings.first { $0.isRequired } ?? strings.first)?.name
    }

    static func audioArgument(in schema: JSONValue, override: String = "") -> String? {
        if let name = trimmed(override) { return name }
        let candidates = stringProperties(in: schema).filter { property in
            audioHints.contains { property.name.lowercased().contains($0) }
        }
        return (candidates.first { $0.isRequired } ?? candidates.first)?.name
    }

    static func audioFormat(for argument: String, setting: VoiceSettings.AudioFormat) -> VoiceSettings.AudioFormat {
        switch setting {
        case .path, .base64: return setting
        case .automatic:
            let name = argument.lowercased()
            return name.contains("base64") || name.contains("data") || name.contains("content") ? .base64 : .path
        }
    }

    static func readAloudArguments(text: String, schema: JSONValue, override: String = "") -> JSONValue? {
        guard let argument = textArgument(in: schema, override: override) else { return nil }
        return [argument: .string(text)]
    }

    static func dictationArguments(file: URL, schema: JSONValue, override: String = "", format: VoiceSettings.AudioFormat = .automatic) throws -> JSONValue? {
        guard let argument = audioArgument(in: schema, override: override) else { return nil }
        switch audioFormat(for: argument, setting: format) {
        case .base64: return [argument: .string(try Data(contentsOf: file).base64EncodedString())]
        case .path, .automatic: return [argument: .string(file.path)]
        }
    }

    private static func trimmed(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    private static func stringProperties(in schema: JSONValue) -> [(name: String, isRequired: Bool)] {
        let required = Set((schema["required"]?.arrayValue ?? []).compactMap(\.stringValue))
        return (schema["properties"]?.objectValue ?? [:])
            .filter { _, property in
                let type = property["type"]
                return type == nil || type?.stringValue == "string" || type?.arrayValue?.contains("string") == true
            }
            .map { (name: $0.key, isRequired: required.contains($0.key)) }
            .sorted { ($0.isRequired ? 0 : 1, $0.name) < ($1.isRequired ? 0 : 1, $1.name) }
    }
}

// MARK: - Recording

/// Records 16 kHz mono WAV, the format speech-to-text tools accept most widely.
@MainActor
final class DictationRecorder {
    private var recorder: AVAudioRecorder?
    private(set) var fileURL: URL?

    var isRecording: Bool { recorder?.isRecording ?? false }

    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "shelf-dictation-\(UUID().uuidString).wav")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
        self.recorder = recorder
        fileURL = url
    }

    /// Stops recording and returns the file. The caller deletes it when done.
    func stop() -> URL? {
        recorder?.stop()
        recorder = nil
        defer { fileURL = nil }
        return fileURL
    }
}

// MARK: - Controller

/// Runs the voice features through the MCP tools chosen in Settings → Voice.
@MainActor @Observable
final class VoiceController {
    static let shared = VoiceController()

    var settings = VoiceSettings.load() {
        didSet { settings.save() }
    }
    /// The message being read aloud, while the tool runs or its audio plays.
    private(set) var speakingID: UUID?
    private(set) var isSpeakingBusy = false
    private(set) var isRecording = false
    private(set) var isTranscribing = false
    /// The last problem, shown in the companion panel.
    var notice: String?

    @ObservationIgnored private let recorder = DictationRecorder()
    @ObservationIgnored private let manager = MCPServerManager.shared
    @ObservationIgnored private let player = MCPAudioPlayer.shared

    var canReadAloud: Bool { isUsable(settings.readAloud) }
    var canDictate: Bool { isUsable(settings.dictate) }

    func isSpeaking(_ id: UUID) -> Bool {
        speakingID == id && (isSpeakingBusy || player.isPlaying)
    }

    func readAloud(_ text: String, id: UUID) async {
        guard let reference = settings.readAloud else { return }
        stopSpeaking()
        speakingID = id
        isSpeakingBusy = true
        defer { isSpeakingBusy = false }
        do {
            let schema = try await schema(for: reference)
            guard let arguments = VoiceArgumentResolver.readAloudArguments(text: text, schema: schema, override: settings.readAloudArgument) else {
                return report("“\(reference.toolName)” has no text argument. Set one in Settings → Voice.")
            }
            let result = try await manager.call(reference, arguments: arguments)
            guard speakingID == id else { return }
            if result.isError { return report(result.text.isEmpty ? "The read-aloud tool reported an error." : result.text) }
            if let audio = result.audio {
                player.play(audio)
            } else if let file = MCPAudioPlayer.audioFile(in: result) {
                player.play(file: file)
            } else {
                return report(result.text.isEmpty ? "The read-aloud tool returned no audio." : "The read-aloud tool said: \(CompanionContext.clip(result.text, budget: 300))")
            }
            if let error = player.lastError { report(error) }
        } catch {
            report(error.localizedDescription)
        }
    }

    func stopSpeaking() {
        player.stop()
        speakingID = nil
    }

    func startDictation() async {
        guard settings.dictate != nil, !isRecording, !isTranscribing else { return }
        guard await DictationRecorder.requestPermission() else {
            return report("Shelf can't use the microphone. Allow it in System Settings → Privacy & Security → Microphone.")
        }
        do {
            try recorder.start()
            isRecording = true
            notice = nil
        } catch {
            report("Recording couldn't start (\(error.localizedDescription)).")
        }
    }

    /// Stops recording and returns the transcript, or nil if it failed.
    func finishDictation() async -> String? {
        guard isRecording, let reference = settings.dictate else { return nil }
        isRecording = false
        guard let file = recorder.stop() else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        isTranscribing = true
        defer { isTranscribing = false }
        do {
            let schema = try await schema(for: reference)
            guard let arguments = try VoiceArgumentResolver.dictationArguments(
                file: file, schema: schema, override: settings.dictateArgument, format: settings.dictationFormat
            ) else {
                report("“\(reference.toolName)” has no audio argument. Set one in Settings → Voice.")
                return nil
            }
            let result = try await manager.call(reference, arguments: arguments)
            let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if result.isError || text.isEmpty {
                report(result.isError ? text : "The dictation tool returned no text.")
                return nil
            }
            return text
        } catch {
            report(error.localizedDescription)
            return nil
        }
    }

    func cancelDictation() {
        guard isRecording else { return }
        isRecording = false
        if let file = recorder.stop() { try? FileManager.default.removeItem(at: file) }
    }

    private func isUsable(_ reference: MCPToolReference?) -> Bool {
        guard let reference, let server = manager.server(reference.serverID) else { return false }
        return server.isEnabled
    }

    private func schema(for reference: MCPToolReference) async throws -> JSONValue {
        let tools = try await manager.connect(reference.serverID)
        guard let tool = tools.first(where: { $0.name == reference.toolName }) else {
            throw CompanionError.message("The server no longer offers “\(reference.toolName)”. Choose another tool in Settings → Voice.")
        }
        return tool.inputSchema
    }

    private func report(_ message: String) {
        notice = message
    }
}
