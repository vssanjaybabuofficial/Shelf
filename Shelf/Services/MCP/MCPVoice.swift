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
