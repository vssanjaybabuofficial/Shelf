import Foundation
import PDFKit

/// Result of preparing one PDF on a background thread.
struct ImportedFile: Sendable {
    let id: UUID
    let title: String
    let author: String?
    let fileName: String
    let coverFileName: String
    let pageCount: Int
}

/// File work for importing: copy the PDF, read its metadata, render its cover.
/// Never touches SwiftData, so it can run off the main actor.
enum LibraryImporter {
    static func prepare(source: URL, paths: LibraryPaths) throws -> ImportedFile {
        let didAccess = source.startAccessingSecurityScopedResource()
        defer { if didAccess { source.stopAccessingSecurityScopedResource() } }

        let name = source.lastPathComponent
        guard source.pathExtension.lowercased() == "pdf" else { throw ShelfError.notAPDF(name) }
        guard let document = PDFDocument(url: source), document.pageCount > 0, let firstPage = document.page(at: 0) else {
            throw ShelfError.unreadablePDF(name)
        }
        guard !document.isLocked else { throw ShelfError.lockedPDF(name) }

        try paths.ensureDirectories()
        let id = UUID()
        let fileName = "\(id.uuidString).pdf"
        let coverFileName = "\(id.uuidString).png"
        let destination = paths.bookURL(for: fileName)

        try FileManager.default.copyItem(at: source, to: destination)
        do {
            let png = try CoverService.renderPNG(page: firstPage)
            try png.write(to: paths.coverURL(for: coverFileName), options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }

        let attributes = document.documentAttributes ?? [:]
        let title = attribute(PDFDocumentAttribute.titleAttribute, in: attributes)
            ?? source.deletingPathExtension().lastPathComponent
        let author = attribute(PDFDocumentAttribute.authorAttribute, in: attributes)

        return ImportedFile(
            id: id,
            title: title,
            author: author,
            fileName: fileName,
            coverFileName: coverFileName,
            pageCount: document.pageCount
        )
    }

    private static func attribute(_ key: PDFDocumentAttribute, in attributes: [AnyHashable: Any]) -> String? {
        let raw = (attributes[key] ?? attributes[key.rawValue]) as? String
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
