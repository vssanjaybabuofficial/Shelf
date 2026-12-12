import CoreGraphics
import Foundation
import SwiftData

enum MarkupKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case highlight, underline, strikeOut

    var id: Self { self }

    var label: String {
        switch self {
        case .highlight: "Highlight"
        case .underline: "Underline"
        case .strikeOut: "Strikethrough"
        }
    }

    var symbol: String {
        switch self {
        case .highlight: "highlighter"
        case .underline: "underline"
        case .strikeOut: "strikethrough"
        }
    }
}

/// A highlight, underline or strikethrough on one page. Stored only in the
/// app database; it is drawn onto the in-memory PDFDocument at display time.
@Model
final class BookAnnotation {
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var colorRaw: String
    var pageIndex: Int
    /// JSON-encoded `[CGRect]` in PDF page space (one rect per text line).
    var rectsData: Data
    var quotedText: String
    var note: String?
    var createdAt: Date
    var book: Book?

    init(
        id: UUID = UUID(),
        kind: MarkupKind,
        color: HighlightColor,
        pageIndex: Int,
        rects: [CGRect],
        quotedText: String,
        note: String? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.colorRaw = color.rawValue
        self.pageIndex = pageIndex
        self.rectsData = (try? JSONEncoder().encode(rects)) ?? Data()
        self.quotedText = quotedText
        self.note = note
        self.createdAt = createdAt
    }

    var kind: MarkupKind {
        get { MarkupKind(rawValue: kindRaw) ?? .highlight }
        set { kindRaw = newValue.rawValue }
    }

    var color: HighlightColor {
        get { HighlightColor(rawValue: colorRaw) ?? .yellow }
        set { colorRaw = newValue.rawValue }
    }

    var rects: [CGRect] {
        get { (try? JSONDecoder().decode([CGRect].self, from: rectsData)) ?? [] }
        set { rectsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    /// Top edge on the page (PDF space grows upward), used for reading order.
    var topY: CGFloat { rects.map(\.maxY).max() ?? 0 }
}
