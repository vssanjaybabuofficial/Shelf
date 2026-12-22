import SwiftData
import SwiftUI

/// Shows `content` with the open library, or the recovery screen when it can't be opened.
struct LibraryGate<Content: View>: View {
    let launcher: LibraryLauncher
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            switch launcher.state {
            case .ready(let container):
                content()
                    .modelContainer(container)
                    .environment(\.libraryPaths, launcher.paths)
            case .failed(let reason):
                LibraryRecoveryView(reason: reason, launcher: launcher)
            }
        }
    }
}

struct LibraryRecoveryView: View {
    let reason: String
    let launcher: LibraryLauncher

    var body: some View {
        ContentUnavailableView {
            Label("Shelf Can't Open Your Library", systemImage: "exclamationmark.triangle")
        } description: {
            Text("The library database may be damaged. Nothing has been deleted or changed, and your PDFs are still in the library folder.")
            Text(reason).font(.caption).textSelection(.enabled)
        } actions: {
            Button("Restore from Backup…") { launcher.presentRestore() }
                .buttonStyle(.borderedProminent)
            Button("Show in Finder") { launcher.showInFinder() }
            Button("Quit Shelf") { NSApp.terminate(nil) }
        }
        .disabled(launcher.activity != nil)
        .overlay(alignment: .bottom) {
            if let activity = launcher.activity { ProgressView(activity).padding() }
        }
        .frame(minWidth: 480, minHeight: 360)
    }
}
