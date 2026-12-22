import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            ReadingSettingsView()
                .tabItem { Label("Reading", systemImage: "book") }
            MCPSettingsView()
                .tabItem { Label("MCP Servers", systemImage: "server.rack") }
            VoiceSettingsView()
                .tabItem { Label("Voice", systemImage: "waveform") }
        }
    }
}

/// The page-turning settings from V1.
struct ReadingSettingsView: View {
    @AppStorage(ReaderPreferences.animationKey) private var animates = true
    @AppStorage(ReaderPreferences.soundKey) private var playsSound = true
    @AppStorage(ReaderPreferences.volumeKey) private var volume = 0.6

    var body: some View {
        Form {
            Section("Page Colours") {
                ReadingThemePicker()
            }
            Section {
                Toggle("Animate page turns", isOn: $animates)
                Toggle("Play page-turn sound", isOn: $playsSound)
                LabeledContent("Volume") {
                    HStack {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: $volume, in: 0...1)
                            .onChange(of: volume) { _, newValue in PageTurnSound.shared.play(volume: newValue) }
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                }
                .disabled(!playsSound)
                Button("Preview Sound") { PageTurnSound.shared.play(volume: volume) }
                    .disabled(!playsSound)
            } header: {
                Text("Page Turning")
            } footer: {
                Text("Pages turn like a book in the Book: Single Page and Book: Two Pages layouts. Turn with ← →, Space, a swipe, the scroll wheel, or ⌘[ and ⌘]. If Reduce Motion is on in Accessibility settings, pages change without the curl.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
