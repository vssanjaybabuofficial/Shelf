import Foundation
import SwiftData
import Testing
@testable import Shelf

@MainActor
struct LibraryBackupTests {
    let directory: URL
    let paths: LibraryPaths
    let backup: URL

    init() throws {
        directory = try Fixtures.tempDirectory()
        paths = LibraryPaths(root: directory.appending(path: "Shelf", directoryHint: .isDirectory))
        backup = directory.appending(path: "Test.shelfbackup", directoryHint: .isDirectory)
    }

    /// A library on disk with one book, highlight, bookmark and section.
    private func makeLibrary() async throws -> LibraryLauncher {
        let launcher = LibraryLauncher(paths: paths)
        let context = try #require(launcher.container).mainContext
        let store = LibraryStore(context: context, paths: paths)
        let pdf = try Fixtures.makePDF(pages: ["One", "Two"], title: "Kept", in: directory)
        let book = try #require(await store.importPDFs(at: [pdf]).books.first)
        book.annotations.append(BookAnnotation(kind: .highlight, color: .green, pageIndex: 1, rects: [], quotedText: "Two", note: "remember"))
        book.bookmarks.append(Bookmark(pageIndex: 1))
        let section = store.createSection(name: "Work", symbol: "folder", color: .blue)
        store.setMembership(of: book, in: section, isMember: true)
        return launcher
    }

    private func titles(_ launcher: LibraryLauncher) throws -> [String] {
        try #require(launcher.container).mainContext.fetch(FetchDescriptor<Book>()).map(\.title).sorted()
    }

    private func firstBook(_ launcher: LibraryLauncher) throws -> Book {
        let context = try #require(launcher.container).mainContext
        return try #require(try context.fetch(FetchDescriptor<Book>()).first)
    }

    private func asideFolders() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)).filter { $0.contains("before restore") }
    }

    @Test func roundTripBringsEverythingBack() async throws {
        let launcher = try await makeLibrary()
        try Data("servers".utf8).write(to: paths.root.appending(path: "mcp-servers.json"))
        let context = try #require(launcher.container).mainContext
        let original = try #require(try context.fetch(FetchDescriptor<Book>()).first)
        let pdfBytes = try Data(contentsOf: paths.bookURL(for: original.fileName))
        let fileName = original.fileName

        let manifest = try await launcher.backUp(to: backup)
        #expect(manifest.counts == .init(books: 1, sections: 1, annotations: 1, bookmarks: 1))
        #expect(manifest.missing.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: backup.appending(path: "mcp-servers.json").path(percentEncoded: false)))

        LibraryStore(context: context, paths: paths).delete(original)
        try await launcher.restore(from: backup)
        #expect(try titles(launcher).isEmpty, "the open library stays as it is until relaunch")

        let relaunched = LibraryLauncher(paths: paths)
        let book = try firstBook(relaunched)
        #expect(book.title == "Kept")
        #expect(book.annotations.first?.note == "remember")
        #expect(book.bookmarks.count == 1)
        #expect(book.sections.map(\.name) == ["Work"])
        #expect(try Data(contentsOf: paths.bookURL(for: fileName)) == pdfBytes)
        #expect(try Data(contentsOf: paths.root.appending(path: "mcp-servers.json")) == Data("servers".utf8))
        #expect(try asideFolders().count == 1)

        // Nothing left to apply a second time.
        #expect(try titles(LibraryLauncher(paths: paths)) == ["Kept"])
        #expect(try asideFolders().count == 1)
    }

    @Test func replacesAnEarlierBackup() async throws {
        let launcher = try await makeLibrary()
        try await launcher.backUp(to: backup)
        try await launcher.backUp(to: backup)
        #expect(try LibraryBackup.manifest(of: backup).counts.books == 1)
    }

    @Test func notesFilesThatWereAlreadyMissing() async throws {
        let launcher = try await makeLibrary()
        let book = try firstBook(launcher)
        try FileManager.default.removeItem(at: paths.coverURL(for: book.autoCoverFileName))
        #expect(try await launcher.backUp(to: backup).missing == ["Covers/\(book.autoCoverFileName)"])
        try await launcher.restore(from: backup)
    }

    enum Damage: CaseIterable { case changedPDF, missingPDF, damagedStore, noManifest, newerFormat, escapingPath }

    @Test(arguments: Damage.allCases)
    func refusesABadBackup(_ damage: Damage) async throws {
        let launcher = try await makeLibrary()
        try await launcher.backUp(to: backup)
        let manifestURL = backup.appending(path: "manifest.json")
        let pdf = try #require(FileManager.default.contentsOfDirectory(at: backup.appending(path: "Books"), includingPropertiesForKeys: nil).first)
        func editManifest(_ old: String, _ new: String) throws {
            let text = try String(contentsOf: manifestURL, encoding: .utf8)
            #expect(text.contains(old))
            try text.replacingOccurrences(of: old, with: new).write(to: manifestURL, atomically: true, encoding: .utf8)
        }
        switch damage {
        case .changedPDF: try Data("other".utf8).write(to: pdf)
        case .missingPDF: try FileManager.default.removeItem(at: pdf)
        case .damagedStore: try Data(repeating: 0x41, count: 4096).write(to: backup.appending(path: "Library.store"))
        case .noManifest: try FileManager.default.removeItem(at: manifestURL)
        case .newerFormat: try editManifest("\"format\" : 1", "\"format\" : 2")
        case .escapingPath: try editManifest("Books\\/\(pdf.lastPathComponent)", "Books\\/..\\/..\\/evil.pdf")
        }
        await #expect(throws: ShelfError.self) { try await launcher.restore(from: backup) }
        #expect(!FileManager.default.fileExists(atPath: paths.pendingRestoreURL.path(percentEncoded: false)))
        #expect(try titles(LibraryLauncher(paths: paths)) == ["Kept"])
        #expect(try asideFolders().isEmpty)
    }

    @Test func refusesABackupInsideTheLibrary() async throws {
        let launcher = try await makeLibrary()
        await #expect(throws: ShelfError.self) { try await launcher.backUp(to: paths.booksDirectory.appending(path: "x.shelfbackup")) }
    }

    @Test func unfinishedRestoreIsDiscarded() async throws {
        _ = try await makeLibrary()
        try FileManager.default.createDirectory(at: paths.pendingRestoreURL, withIntermediateDirectories: true)
        #expect(try titles(LibraryLauncher(paths: paths)) == ["Kept"])
        #expect(!FileManager.default.fileExists(atPath: paths.pendingRestoreURL.path(percentEncoded: false)))
    }

    @Test func failedSwapPutsTheLibraryBack() async throws {
        let launcher = try await makeLibrary()
        try await launcher.backUp(to: backup)
        try await launcher.restore(from: backup)
        // An undeletable, unmovable staged folder makes the second move fail.
        let pending = paths.pendingRestoreURL.path(percentEncoded: false)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: pending)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: pending) }
        #expect(throws: (any Error).self) { try LibraryBackup.applyPendingRestore(to: paths) }
        #expect(FileManager.default.fileExists(atPath: paths.storeURL.path(percentEncoded: false)))
        #expect(try asideFolders().isEmpty)

        let relaunched = LibraryLauncher(paths: paths)
        #expect(try titles(relaunched) == ["Kept"])
        #expect(relaunched.notice != nil)
    }

    @Test func damagedLibraryCanBeRestoredWithoutRelaunching() async throws {
        do {
            let launcher = try await makeLibrary()
            try await launcher.backUp(to: backup)
        }
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: paths.storeURL.path(percentEncoded: false) + suffix) }
        try Data(repeating: 0x41, count: 4096).write(to: paths.storeURL)

        let broken = LibraryLauncher(paths: paths)
        guard case .failed = broken.state else { Issue.record("expected the recovery screen"); return }
        try await broken.restore(from: backup)
        #expect(try titles(broken) == ["Kept"])
    }
}

@MainActor
struct DuplicateImportTests {
    @Test func findsIdenticalFilesWhateverTheirName() async throws {
        let directory = try Fixtures.tempDirectory()
        let paths = LibraryPaths(root: directory.appending(path: "Library"))
        let container = try Fixtures.makeContainer()
        let store = LibraryStore(context: container.mainContext, paths: paths)
        let original = try Fixtures.makePDF(pages: ["One"], title: "Original", fileName: "a.pdf", in: directory)
        _ = await store.importPDFs(at: [original])

        let renamed = directory.appending(path: "renamed.pdf")
        try FileManager.default.copyItem(at: original, to: renamed)
        var bytes = try Data(contentsOf: original)
        bytes[bytes.count - 1] ^= 1
        let sameSize = directory.appending(path: "same-size.pdf")
        try bytes.write(to: sameSize)
        let twin = directory.appending(path: "twin.pdf")
        try bytes.write(to: twin)

        let result = await store.findDuplicates(in: [renamed, sameSize, twin, directory.appending(path: "gone.pdf")])
        #expect(result.duplicates.map(\.url) == [renamed, twin])
        #expect(result.duplicates.map(\.existingTitle) == ["Original", "same-size"])
        #expect(result.new.map(\.lastPathComponent) == ["same-size.pdf", "gone.pdf"])
    }
}
