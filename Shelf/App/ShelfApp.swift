import SwiftData
import SwiftUI

@main
struct ShelfApp: App {
    @State private var launcher: LibraryLauncher
    @State private var indexer: LibraryIndexer
    @State private var navigator = ReaderNavigator()

    init() {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let paths = isTesting
            ? LibraryPaths(root: FileManager.default.temporaryDirectory.appending(path: "ShelfTestHost-\(UUID().uuidString)"))
            : LibraryPaths.default
        _launcher = State(initialValue: LibraryLauncher(paths: paths, inMemory: isTesting))
        _indexer = State(initialValue: LibraryIndexer(index: SearchIndex(url: paths.searchIndexURL)))
    }

    var body: some Scene {
        Window("Shelf", id: WindowID.library) {
            LibraryGate(launcher: launcher) { LibraryView() }
                .environment(launcher)
                .environment(indexer)
                .environment(navigator)
        }
        .defaultSize(width: 1100, height: 720)
        .commands { ShelfCommands(launcher: launcher) }

        WindowGroup("Reader", id: WindowID.reader, for: UUID.self) { $bookID in
            LibraryGate(launcher: launcher) { ReaderWindow(bookID: bookID) }
                .environment(navigator)
        }
        .defaultSize(width: 1100, height: 850)

        Settings {
            SettingsView()
        }
    }
}

enum WindowID {
    static let library = "library"
    static let reader = "reader"
}
