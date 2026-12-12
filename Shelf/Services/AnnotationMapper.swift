import AppKit
import PDFKit

/// Text captured from a selection on one page.
struct CapturedMarkup: Sendable, Equatable {
    let pageIndex: Int
    let rects: [CGRect]
    let text: String
}

/// Converts between stored `BookAnnotation`s and the transient `PDFAnnotation`s drawn on screen.
enum AnnotationMapper {
    static let userNamePrefix = "shelf:"

    /// Splits a selection into one capture per page, with one rect per text line.
    static func capture(_ selection: PDFSelection, in document: PDFDocument) -> [CapturedMarkup] {
        var rectsByPage: [Int: [CGRect]] = [:]
        var textByPage: [Int: [String]] = [:]
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let index = document.index(for: page)
                guard index != NSNotFound else { continue }
                let rect = line.bounds(for: page)
                guard rect.width > 0.5, rect.height > 0.5 else { continue }
                rectsByPage[index, default: []].append(rect)
                let text = line.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !text.isEmpty { textByPage[index, default: []].append(text) }
            }
        }
        return rectsByPage.keys.sorted().map { index in
            CapturedMarkup(
                pageIndex: index,
                rects: rectsByPage[index] ?? [],
                text: (textByPage[index] ?? []).joined(separator: " ")
            )
        }
    }

    /// Builds the on-screen annotations (one per line rect) for a stored annotation.
    static func pdfAnnotations(kind: MarkupKind, color: HighlightColor, rects: [CGRect], id: UUID, note: String?) -> [PDFAnnotation] {
        rects.map { rect in
            let annotation = PDFAnnotation(bounds: rect, forType: kind.pdfSubtype, withProperties: nil)
            annotation.color = kind == .highlight ? color.nsColor.withAlphaComponent(0.45) : color.nsColor
            annotation.userName = userNamePrefix + id.uuidString
            annotation.contents = note
            if kind != .highlight {
                let border = PDFBorder()
                border.lineWidth = 1.5
                annotation.border = border
            }
            return annotation
        }
    }

    /// The `BookAnnotation.id` a drawn annotation belongs to, or nil if it is not ours.
    static func shelfID(of annotation: PDFAnnotation) -> UUID? {
        guard let name = annotation.userName, name.hasPrefix(userNamePrefix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(userNamePrefix.count)))
    }
}

extension MarkupKind {
    var pdfSubtype: PDFAnnotationSubtype {
        switch self {
        case .highlight: .highlight
        case .underline: .underline
        case .strikeOut: .strikeOut
        }
    }
}
