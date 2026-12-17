import Foundation
import SwiftUI

/// Where the library keeps its files. Injectable so tests use a temp folder.
struct LibraryPaths: Sendable, Equatable {
    let root: URL

    var booksDirectory: URL { root.appending(path: "Books", directoryHint: .isDirectory) }
    var coversDirectory: URL { root.appending(path: "Covers", directoryHint: .isDirectory) }
    var storeURL: URL { root.appending(path: "Library.store") }
    /// Full-text search cache. Safe to delete; it is rebuilt from the PDFs.
    var searchIndexURL: URL { root.appending(path: "SearchIndex.sqlite") }

    /// A checked backup waiting to become the library at the next launch.
    var pendingRestoreURL: URL { sibling("\(root.lastPathComponent) (restoring)") }

    func sibling(_ name: String) -> URL { root.deletingLastPathComponent().appending(path: name, directoryHint: .isDirectory) }

    static let `default`: LibraryPaths = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return LibraryPaths(root: base.appending(path: "Shelf", directoryHint: .isDirectory))
    }()

    func ensureDirectories() throws {
        for directory in [root, booksDirectory, coversDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    func bookURL(for fileName: String) -> URL { booksDirectory.appending(path: fileName) }
    func coverURL(for fileName: String) -> URL { coversDirectory.appending(path: fileName) }
}

extension EnvironmentValues {
    @Entry var libraryPaths: LibraryPaths = .default
}
