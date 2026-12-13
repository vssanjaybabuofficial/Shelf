import SwiftUI

/// Settings → Voice: choose the MCP tools that read answers aloud and turn speech into questions.
struct VoiceSettingsView: View {
    @State private var voice = VoiceController.shared
    @State private var manager = MCPServerManager.shared
    @State private var isConnecting = false

    var body: some View {
        Form {
            Section {
                toolPicker("Read aloud with", selection: $voice.settings.readAloud)
                if let reference = voice.settings.readAloud {
                    argumentField(
                        text: $voice.settings.readAloudArgument,
                        detected: manager.tool(reference).flatMap { VoiceArgumentResolver.textArgument(in: $0.inputSchema) },
                        label: "Text argument"
                    )
                    HStack {
                        Button(voice.isSpeaking(Self.testID) ? "Stop" : "Test Read Aloud") {
                            if voice.isSpeaking(Self.testID) {
                                voice.stopSpeaking()
                            } else {
                                Task { await voice.readAloud("This is Shelf, reading aloud through your MCP server.", id: Self.testID) }
                            }
                        }
                        if voice.isSpeaking(Self.testID) { ProgressView().controlSize(.small) }
                    }
                }
            } header: {
                Text("Read Aloud")
            } footer: {
                Text("Adds a speaker button to companion answers. Pick a text-to-speech tool, for example from an ElevenLabs MCP server. Audio the tool returns, or an audio file it saves, is played.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                toolPicker("Dictate with", selection: $voice.settings.dictate)
                if let reference = voice.settings.dictate {
                    argumentField(
                        text: $voice.settings.dictateArgument,
                        detected: manager.tool(reference).flatMap { VoiceArgumentResolver.audioArgument(in: $0.inputSchema) },
                        label: "Audio argument"
                    )
                    Picker("Send the recording as", selection: $voice.settings.dictationFormat) {
                        Text("Automatic").tag(VoiceSettings.AudioFormat.automatic)
                        Text("File path").tag(VoiceSettings.AudioFormat.path)
                        Text("Base64 data").tag(VoiceSettings.AudioFormat.base64)
                    }
                }
            } header: {
                Text("Dictation")
            } footer: {
                Text("Adds a microphone button to the companion's question field. Shelf records a 16 kHz WAV file only while you're dictating, sends it to the speech-to-text tool you pick, and deletes it afterwards. Remote tools receive your recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let notice = voice.notice {
                Section {
                    Label(notice, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 460)
        .task { await connectEnabledServers() }
    }

    private static let testID = UUID()

    @ViewBuilder
    private func toolPicker(_ title: String, selection: Binding<MCPToolReference?>) -> some View {
        let tools = manager.availableTools
        Picker(title, selection: selection) {
            Text("None").tag(MCPToolReference?.none)
            if let current = selection.wrappedValue, !tools.contains(where: { $0.server.id == current.serverID && $0.tool.name == current.toolName }) {
                Text("\(manager.server(current.serverID)?.name ?? "Missing server") › \(current.toolName)")
                    .tag(MCPToolReference?.some(current))
            }
            ForEach(manager.servers.filter(\.isEnabled)) { server in
                let serverTools = manager.status(of: server.id).tools
                if !serverTools.isEmpty {
                    Section(server.name) {
                        ForEach(serverTools) { tool in
                            Text(tool.displayName)
                                .tag(MCPToolReference?.some(MCPToolReference(serverID: server.id, toolName: tool.name)))
                        }
                    }
                }
            }
        }
        if tools.isEmpty {
            HStack {
                if isConnecting {
                    ProgressView().controlSize(.small)
                    Text("Connecting to your MCP servers…")
                } else if manager.servers.contains(where: \.isEnabled) {
                    Text("No tools yet. Check the servers in the MCP Servers tab.")
                    Button("Retry") { Task { await connectEnabledServers() } }
                        .buttonStyle(.link)
                } else {
                    Text("Add an MCP server in the MCP Servers tab first.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func argumentField(text: Binding<String>, detected: String?, label: String) -> some View {
        TextField(label, text: text, prompt: Text(detected.map { "\($0) (detected)" } ?? "Not detected: enter a name"))
            .font(.body.monospaced())
    }

    private func connectEnabledServers() async {
        isConnecting = true
        defer { isConnecting = false }
        let manager = manager
        let connections = manager.servers.filter(\.isEnabled).map { server in
            Task { _ = try? await manager.connect(server.id) }
        }
        for connection in connections { await connection.value }
    }
}
