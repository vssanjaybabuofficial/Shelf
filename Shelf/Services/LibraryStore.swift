import Foundation
import SwiftData

/// All library mutations: import, covers, sections, deletion.
@MainActor
struct LibraryStore {
    let context: ModelContext
    let paths: LibraryPaths

    struct ImportResult {
        var books: [Book] = []
        var failures: [String] = []
    }

    // MARK: Import

    /// Copies each PDF into the library and renders its cover off the main thread.
    func importPDFs(at urls: [URL], into section: ShelfSection? = nil) async -> ImportResult {
        var result = ImportResult()
        let paths = self.paths
        for url in urls {
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try LibraryImporter.prepare(source: url, paths: paths)
                }.value
                let book = Book(
                    id: file.id,
                    title: file.title,
                    author: file.author,
                    fileName: file.fileName,
                    autoCoverFileName: file.coverFileName,
                    pageCount: file.pageCount
                )
                context.insert(book)
                if let section { book.sections.append(section) }
                result.books.append(book)
            } catch {
                result.failures.append(error.localizedDescription)
            }
        }
        try? context.save()
        return result
    }

    /// Separates PDFs the library already has. Reads files off the main thread.
    func findDuplicates(in urls: [URL]) async -> (new: [URL], duplicates: [DuplicateImport]) {
        let books = (try? context.fetch(FetchDescriptor<Book>())) ?? []
        let library = books.map { DuplicateFinder.LibraryFile(url: documentURL(for: $0), title: $0.title) }
        return await Task.detached(priority: .userInitiated) { DuplicateFinder.split(urls, against: library) }.value
    }

    // MARK: Covers

    func setCustomCover(for book: Book, imageData: Data) throws {
        let png = try CoverService.normalizedCoverPNG(fromImageData: imageData)
        let name = "\(book.id.uuidString)-custom.png"
        try paths.ensureDirectories()
        try png.write(to: paths.coverURL(for: name), options: .atomic)
        book.customCoverFileName = name
        book.coverVersion += 1
        try? context.save()
    }

    func setCustomCover(for book: Book, imageURL: URL) throws {
        let didAccess = imageURL.startAccessingSecurityScopedResource()
        defer { if didAccess { imageURL.stopAccessingSecurityScopedResource() } }
        try setCustomCover(for: book, imageData: Data(contentsOf: imageURL))
    }

    func resetCover(for book: Book) {
        if let name = book.customCoverFileName {
            try? FileManager.default.removeItem(at: paths.coverURL(for: name))
        }
        book.customCoverFileName = nil
        book.coverVersion += 1
        try? context.save()
    }

    func coverURL(for book: Book) -> URL { paths.coverURL(for: book.coverFileName) }
    func documentURL(for book: Book) -> URL { paths.bookURL(for: book.fileName) }

    // MARK: Books

    /// Removes the library's copy of the PDF, its covers, annotations and bookmarks.
    /// The file the user originally imported is never touched.
    func delete(_ book: Book) {
        let files = [book.fileName, book.autoCoverFileName, book.customCoverFileName].compactMap { $0 }
        for (index, name) in files.enumerated() {
            let url = index == 0 ? paths.bookURL(for: name) : paths.coverURL(for: name)
            try? FileManager.default.removeItem(at: url)
        }
        context.delete(book)
        try? context.save()
    }

    // MARK: Sections

    @discardableResult
    func createSection(name: String, symbol: String, color: PaletteColor) -> ShelfSection {
        let existing = (try? context.fetch(FetchDescriptor<ShelfSection>())) ?? []
        let next = (existing.map(\.sortOrder).max() ?? -1) + 1
        let section = ShelfSection(name: name, symbol: symbol, color: color, sortOrder: next)
        context.insert(section)
        try? context.save()
        return section
    }

    func setMembership(of book: Book, in section: ShelfSection, isMember: Bool) {
        let contains = book.sections.contains { $0.id == section.id }
        if isMember, !contains {
            book.sections.append(section)
        } else if !isMember, contains {
            book.sections.removeAll { $0.id == section.id }
        }
        try? context.save()
    }

    /// Deletes the section only; its books stay in the library.
    func delete(_ section: ShelfSection) {
        context.delete(section)
        try? context.save()
    }

    func reorder(_ sections: [ShelfSection]) {
        for (index, section) in sections.enumerated() { section.sortOrder = index }
        try? context.save()
    }
}
