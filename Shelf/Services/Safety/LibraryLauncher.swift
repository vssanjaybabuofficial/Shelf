import AppKit
import Observation
import SwiftData
import UniformTypeIdentifiers

/// Opens the library at launch, and runs the Back Up and Restore commands.
@MainActor
@Observable
final class LibraryLauncher {
    enum State {
        case ready(ModelContainer)
        case failed(String)
    }

    let paths: LibraryPaths
    private(set) var state: State
    /// What a backup or restore is doing, for the progress sheet.
    private(set) var activity: String?
    /// Something to tell the reader once the library is on screen.
    var notice: String?

    init(paths: LibraryPaths, inMemory: Bool = false) {
        self.paths = paths
        (state, notice) = Self.load(paths, inMemory: inMemory)
    }

    var container: ModelContainer? {
        if case .ready(let container) = state { container } else { nil }
    }

    private static func load(_ paths: LibraryPaths, inMemory: Bool = false) -> (State, notice: String?) {
        var notice: String?
        do {
            if inMemory {
                try paths.ensureDirectories()
                return (.ready(try LibraryDatabase.inMemory()), nil)
            }
            do {
                try LibraryBackup.applyPendingRestore(to: paths)
            } catch {
                // Only carry on if the old library is in place; otherwise an empty one would be created.
                guard FileManager.default.fileExists(atPath: paths.storeURL.path(percentEncoded: false)) else { throw error }
                try? FileManager.default.removeItem(at: paths.pendingRestoreURL)
                notice = "The restore could not be finished, so your previous library was kept. \(error.localizedDescription)"
            }
            try paths.ensureDirectories()
            return (.ready(try LibraryDatabase.open(at: paths.storeURL)), notice)
        } catch {
            return (.failed(error.localizedDescription), notice)
        }
    }

    // MARK: Work

    @discardableResult
    func backUp(to destination: URL) async throws -> BackupManifest {
        try container?.mainContext.save()
        let paths = self.paths
        activity = "Backing up your library…"
        defer { activity = nil }
        return try await Task.detached(priority: .userInitiated) { try LibraryBackup.create(from: paths, at: destination) }.value
    }

    /// Checks the backup and gets it ready. With no library open it is swapped in at once;
    /// otherwise that happens at the next launch.
    func restore(from backup: URL) async throws {
        let paths = self.paths
        activity = "Checking the backup…"
        defer { activity = nil }
        try await Task.detached(priority: .userInitiated) { try LibraryBackup.stageRestore(from: backup, into: paths) }.value
        if container == nil { (state, notice) = Self.load(paths) }
    }

    // MARK: Menu commands

    func presentBackUp() {
        let panel = NSSavePanel()
        panel.title = "Back Up Library"
        panel.prompt = "Back Up"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [Self.backupType]
        panel.nameFieldStringValue = "Shelf \(Date.now.formatted(.iso8601.year().month().day())).\(LibraryBackup.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let manifest = try await backUp(to: url)
                var details = "\(manifest.counts.books) books, \(manifest.counts.annotations) highlights and notes, and \(manifest.counts.bookmarks) bookmarks were saved."
                if !manifest.missing.isEmpty {
                    details += "\n\n\(manifest.missing.count) files were already missing from the library and could not be included."
                }
                show("Backup Complete", details)
            } catch {
                show("The Library Could Not Be Backed Up", error.localizedDescription, style: .warning)
            }
        }
    }

    func presentRestore() {
        let panel = NSOpenPanel()
        panel.message = "Choose a Shelf backup"
        panel.prompt = "Restore"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let manifest: BackupManifest
        do {
            manifest = try LibraryBackup.manifest(of: url)
        } catch {
            show("This Backup Can't Be Used", error.localizedDescription, style: .warning)
            return
        }

        let confirm = NSAlert()
        confirm.messageText = "Replace your library with this backup?"
        confirm.informativeText = "It was made on \(manifest.createdAt.formatted(date: .long, time: .shortened)) and has \(manifest.counts.books) books and \(manifest.counts.annotations) highlights and notes. Your current library folder is kept beside it, not deleted."
        confirm.addButton(withTitle: "Restore")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        Task {
            let needsRestart = container != nil
            do {
                try await restore(from: url)
            } catch {
                show("The Backup Could Not Be Restored", "\(error.localizedDescription)\n\nYour current library has not changed.", style: .warning)
                return
            }
            guard needsRestart else { return }
            let alert = NSAlert()
            alert.messageText = "Quit to finish restoring"
            alert.informativeText = "The backup is ready and replaces your library the next time Shelf opens. Anything you change before quitting stays in the old library."
            alert.addButton(withTitle: "Quit Shelf")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { NSApp.terminate(nil) }
        }
    }

    func showInFinder() { NSWorkspace.shared.activateFileViewerSelecting([paths.root]) }

    private static var backupType: UTType { UTType(filenameExtension: LibraryBackup.fileExtension, conformingTo: .package) ?? .package }

    private func show(_ title: String, _ details: String, style: NSAlert.Style = .informational) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = details
        alert.runModal()
    }
}
