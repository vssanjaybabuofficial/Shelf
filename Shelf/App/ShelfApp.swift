import SwiftData
import SwiftUI

@main
struct ShelfApp: App {
    private let container: ModelContainer
    private let paths: LibraryPaths
    @State private var indexer: LibraryIndexer
    @State private var navigator = ReaderNavigator()

    init() {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let paths = isTesting
            ? LibraryPaths(root: FileManager.default.temporaryDirectory.appending(path: "ShelfTestHost-\(UUID().uuidString)"))
            : LibraryPaths.default
        try? paths.ensureDirectories()
        self.paths = paths
        _indexer = State(initialValue: LibraryIndexer(index: SearchIndex(url: paths.searchIndexURL)))

        let configuration = isTesting
            ? ModelConfiguration(isStoredInMemoryOnly: true)
            : ModelConfiguration(url: paths.storeURL, cloudKitDatabase: .none)
        do {
            container = try ModelContainer(
                for: Book.self, ShelfSection.self, BookAnnotation.self, Bookmark.self,
                configurations: configuration
            )
        } catch {
            fatalError("Could not open the Shelf library: \(error)")
        }
    }

    var body: some Scene {
        Window("Shelf", id: WindowID.library) {
            LibraryView()
        }
        .defaultSize(width: 1100, height: 720)
        .modelContainer(container)
        .environment(\.libraryPaths, paths)
        .environment(indexer)
        .environment(navigator)
        .commands { ShelfCommands() }

        WindowGroup("Reader", id: WindowID.reader, for: UUID.self) { $bookID in
            ReaderWindow(bookID: bookID)
        }
        .defaultSize(width: 1100, height: 850)
        .modelContainer(container)
        .environment(\.libraryPaths, paths)
        .environment(navigator)

        Settings {
            SettingsView()
        }
    }
}

enum WindowID {
    static let library = "library"
    static let reader = "reader"
}
