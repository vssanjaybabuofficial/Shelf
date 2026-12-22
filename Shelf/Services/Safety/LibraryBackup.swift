import Foundation
import SwiftData

/// `manifest.json` inside a backup.
struct BackupManifest: Codable, Equatable, Sendable {
    struct Counts: Codable, Equatable, Sendable {
        var books = 0
        var sections = 0
        var annotations = 0
        var bookmarks = 0
    }

    struct File: Codable, Equatable, Sendable {
        /// Relative to the backup, for example `Books/<id>.pdf`.
        let path: String
        let sha256: String
    }

    static let currentFormat = 1

    var format = Self.currentFormat
    var schemaVersion = LibraryDatabase.schemaVersion
    var createdAt = Date.now
    var counts: Counts
    var files: [File]
    /// Files the library was already missing when it was backed up.
    var missing: [String]
}

/// Copies a library to and from a backup folder. Runs off the main actor and works only on
/// copies of the database, so the open library is never disturbed.
enum LibraryBackup {
    static let fileExtension = "shelfbackup"
    private static let manifestName = "manifest.json"
    private static let storeName = "Library.store"
    /// Written last, so a half-copied restore is never used.
    private static let readyName = ".ready"

    // MARK: Back up

    @discardableResult
    static func create(from paths: LibraryPaths, at destination: URL) throws -> BackupManifest {
        guard !isInside(destination, paths.root) else { throw ShelfError.backupInsideLibrary }
        let files = FileManager.default
        // Built beside the destination and moved at the end, so a failure leaves no partial backup.
        let scratch = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination.deletingLastPathComponent(), create: true)
        defer { try? files.removeItem(at: scratch) }
        let draft = scratch.appending(path: "draft", directoryHint: .isDirectory)
        let target = LibraryPaths(root: draft)
        try target.ensureDirectories()

        try SQLiteDatabase.copy(paths.storeURL, to: target.storeURL)
        let contents = try inspect(target.storeURL)
        var manifest = BackupManifest(counts: contents.counts, files: [], missing: [])
        manifest.files.append(.init(path: storeName, sha256: try FileDigest.sha256(of: target.storeURL)))
        for path in contents.filePaths {
            let source = paths.root.appending(path: path)
            guard files.fileExists(atPath: source.path(percentEncoded: false)) else {
                manifest.missing.append(path)
                continue
            }
            let copy = draft.appending(path: path)
            try files.copyItem(at: source, to: copy)
            manifest.files.append(.init(path: path, sha256: try FileDigest.sha256(of: copy)))
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: draft.appending(path: manifestName))

        if files.fileExists(atPath: destination.path(percentEncoded: false)) {
            _ = try files.replaceItemAt(destination, withItemAt: draft)
        } else {
            try files.moveItem(at: draft, to: destination)
        }
        return manifest
    }

    // MARK: Restore

    static func manifest(of backup: URL) throws -> BackupManifest {
        struct Header: Decodable { let format: Int; let schemaVersion: Int }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: backup.appending(path: manifestName)),
              let header = try? decoder.decode(Header.self, from: data) else { throw ShelfError.backupUnreadable }
        guard header.format <= BackupManifest.currentFormat, header.schemaVersion <= LibraryDatabase.schemaVersion else {
            throw ShelfError.backupTooNew
        }
        guard let manifest = try? decoder.decode(BackupManifest.self, from: data) else { throw ShelfError.backupUnreadable }
        return manifest
    }

    /// Copies a backup next to the library and checks every file. The library itself isn't touched
    /// until `applyPendingRestore`.
    static func stageRestore(from backup: URL, into paths: LibraryPaths) throws {
        let manifest = try manifest(of: backup)
        let files = FileManager.default
        let pending = LibraryPaths(root: paths.pendingRestoreURL)
        try? files.removeItem(at: pending.root)
        do {
            try pending.ensureDirectories()
            for file in manifest.files {
                guard isAllowed(file.path) else { throw ShelfError.backupDamaged("unexpected file “\(file.path)”.") }
                let source = backup.appending(path: file.path)
                let isRegular = try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile
                guard isRegular == true else { throw ShelfError.backupDamaged("“\(file.path)” is missing.") }
                let copy = pending.root.appending(path: file.path)
                try files.copyItem(at: source, to: copy)
                guard try FileDigest.sha256(of: copy) == file.sha256 else { throw ShelfError.backupDamaged("“\(file.path)” has changed.") }
            }
            guard manifest.files.contains(where: { $0.path == storeName }) else { throw ShelfError.backupDamaged("the database is missing.") }
            let contents = try inspect(pending.storeURL)
            let present = Set(manifest.files.map(\.path)).union(manifest.missing)
            if let absent = contents.filePaths.first(where: { !present.contains($0) }) {
                throw ShelfError.backupDamaged("“\(absent)” is missing.")
            }
            try Data().write(to: pending.root.appending(path: readyName))
        } catch {
            try? files.removeItem(at: pending.root)
            throw error
        }
    }

    /// Call before the library is opened. Swaps in a staged backup and keeps the old library folder
    /// beside it. If the swap fails, the old library is put back. Returns where the old one went.
    @discardableResult
    static func applyPendingRestore(to paths: LibraryPaths, now: Date = .now) throws -> URL? {
        let files = FileManager.default
        let pending = paths.pendingRestoreURL
        func exists(_ url: URL) -> Bool { files.fileExists(atPath: url.path(percentEncoded: false)) }
        guard exists(pending) else { return nil }
        guard exists(pending.appending(path: readyName)) else {
            // Left over from a restore that was interrupted while copying.
            try? files.removeItem(at: pending)
            return nil
        }

        var previous: URL?
        if exists(paths.root) {
            // Server settings aren't part of a backup; carry the current ones over.
            let settings = "mcp-servers.json"
            if exists(paths.root.appending(path: settings)), !exists(pending.appending(path: settings)) {
                try files.copyItem(at: paths.root.appending(path: settings), to: pending.appending(path: settings))
            }
            let stamp = now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .init(identifier: .gregorian)))
            let aside = paths.sibling("\(paths.root.lastPathComponent) (before restore \(stamp))")
            try files.moveItem(at: paths.root, to: aside)
            previous = aside
        }
        do {
            try files.moveItem(at: pending, to: paths.root)
        } catch {
            if let previous { try files.moveItem(at: previous, to: paths.root) }
            throw error
        }
        try? files.removeItem(at: paths.root.appending(path: readyName))
        return previous
    }

    // MARK: Contents

    private struct Contents {
        var counts: BackupManifest.Counts
        var filePaths: [String]
    }

    /// Opens a scratch copy, which also proves the database can be read.
    private static func inspect(_ store: URL) throws -> Contents {
        let scratch = FileManager.default.temporaryDirectory.appending(path: "ShelfInspect-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let copy = scratch.appending(path: storeName)
        try FileManager.default.copyItem(at: store, to: copy)
        let container = try LibraryDatabase.open(at: copy)
        // The context doesn't keep its container alive.
        return try withExtendedLifetime(container) {
            let context = ModelContext(container)
            let books = try context.fetch(FetchDescriptor<Book>())
            let counts = BackupManifest.Counts(
                books: books.count,
                sections: try context.fetchCount(FetchDescriptor<ShelfSection>()),
                annotations: try context.fetchCount(FetchDescriptor<BookAnnotation>()),
                bookmarks: try context.fetchCount(FetchDescriptor<Bookmark>())
            )
            let paths = books.flatMap { book in
                ["Books/\(book.fileName)", "Covers/\(book.autoCoverFileName)"] + (book.customCoverFileName.map { ["Covers/\($0)"] } ?? [])
            }
            if let bad = paths.first(where: { !isAllowed($0) }) { throw ShelfError.backupDamaged("unexpected file “\(bad)”.") }
            return Contents(counts: counts, filePaths: paths)
        }
    }

    /// Only the database and plain files directly inside Books or Covers, so a crafted backup
    /// can't write or delete anything elsewhere.
    private static func isAllowed(_ path: String) -> Bool {
        if path == storeName { return true }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && ["Books", "Covers"].contains(parts[0]) && !["", ".", ".."].contains(parts[1])
    }

    private static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let parent = folder.resolvingSymlinksInPath().pathComponents
        let parts = url.deletingLastPathComponent().resolvingSymlinksInPath().pathComponents
        return parts.starts(with: parent)
    }
}
