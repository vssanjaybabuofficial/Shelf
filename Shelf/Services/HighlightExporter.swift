import AppKit
import UniformTypeIdentifiers

/// One annotation, flattened for export.
struct ExportEntry: Sendable {
    let pageIndex: Int
    let kind: MarkupKind
    let color: HighlightColor
    let text: String
    let note: String?
    let topY: CGFloat
}

/// Writes a book's highlights and notes as Markdown.
enum HighlightExporter {
    static func markdown(title: String, author: String?, entries: [ExportEntry], exportedAt: Date = .now) -> String {
        var lines: [String] = ["# \(title)"]
        if let author, !author.isEmpty { lines.append("_by \(author)_") }
        lines.append("")
        let count = entries.count
        lines.append("Exported from Shelf on \(exportedAt.formatted(date: .long, time: .omitted)) · \(count) annotation\(count == 1 ? "" : "s")")
        lines.append("")

        guard !entries.isEmpty else {
            lines.append("_No highlights yet._")
            return lines.joined(separator: "\n") + "\n"
        }

        let sorted = entries.sorted { ($0.pageIndex, -$0.topY) < ($1.pageIndex, -$1.topY) }
        var currentPage: Int?
        for entry in sorted {
            if entry.pageIndex != currentPage {
                currentPage = entry.pageIndex
                lines.append("## Page \(entry.pageIndex + 1)")
                lines.append("")
            }
            let quote = entry.text.isEmpty ? "(no text)" : entry.text
            for quoteLine in quote.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                lines.append("> \(quoteLine)")
            }
            lines.append("")
            lines.append("_\(entry.color.label) \(entry.kind.label.lowercased())_")
            if let note = entry.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                lines.append("")
                lines.append("**Note:** \(note)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func entries(for book: Book) -> [ExportEntry] {
        book.annotations.map {
            ExportEntry(pageIndex: $0.pageIndex, kind: $0.kind, color: $0.color, text: $0.quotedText, note: $0.note, topY: $0.topY)
        }
    }

    /// Shows a save panel and writes the Markdown file.
    @MainActor
    static func presentExport(for book: Book) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText]
        panel.canCreateDirectories = true
        let safeTitle = book.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(safeTitle) – Highlights.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = markdown(title: book.title, author: book.author, entries: entries(for: book))
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
