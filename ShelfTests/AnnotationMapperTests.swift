import Foundation
import PDFKit
import Testing
@testable import Shelf

@MainActor
struct AnnotationMapperTests {
    let document: PDFDocument

    init() throws {
        let directory = try Fixtures.tempDirectory()
        let url = try Fixtures.makePDF(pages: ["Hello brave new world", "Second page text"], in: directory)
        document = try #require(PDFDocument(url: url))
    }

    @Test func capturesSingleLineSelection() throws {
        let selection = try #require(document.findString("brave new", withOptions: []).first)
        let captures = AnnotationMapper.capture(selection, in: document)

        #expect(captures.count == 1)
        let capture = try #require(captures.first)
        #expect(capture.pageIndex == 0)
        #expect(capture.text == "brave new")
        #expect(capture.rects.count == 1)
        #expect(capture.rects[0].width > 10)
    }

    @Test func splitsSelectionAcrossPages() throws {
        let first = try #require(document.findString("Hello", withOptions: []).first)
        let second = try #require(document.findString("Second", withOptions: []).first)
        first.add(second)

        let captures = AnnotationMapper.capture(first, in: document)
        #expect(captures.map(\.pageIndex) == [0, 1])
        #expect(captures.map(\.text) == ["Hello", "Second"])
    }

    @Test(arguments: MarkupKind.allCases)
    func buildsTaggedPDFAnnotations(kind: MarkupKind) throws {
        let id = UUID()
        let rects = [CGRect(x: 72, y: 700, width: 120, height: 20), CGRect(x: 72, y: 670, width: 80, height: 20)]
        let drawn = AnnotationMapper.pdfAnnotations(kind: kind, color: .green, rects: rects, id: id, note: "Remember this")

        #expect(drawn.count == 2)
        for (annotation, rect) in zip(drawn, rects) {
            #expect(AnnotationMapper.shelfID(of: annotation) == id)
            #expect(annotation.bounds == rect)
            #expect(annotation.contents == "Remember this")
            let type = try #require(annotation.type)
            #expect(kind.pdfSubtype.rawValue.hasSuffix(type))
        }
    }

    @Test func ignoresForeignAnnotations() {
        let foreign = PDFAnnotation(bounds: .zero, forType: .text, withProperties: nil)
        foreign.userName = "Someone"
        #expect(AnnotationMapper.shelfID(of: foreign) == nil)
    }

    @Test func storedAnnotationRoundTripsRectsAndStyle() {
        let rects = [CGRect(x: 1.5, y: 2, width: 30, height: 12), CGRect(x: 1.5, y: 20, width: 44, height: 12)]
        let annotation = BookAnnotation(kind: .underline, color: .pink, pageIndex: 3, rects: rects, quotedText: "q")
        #expect(annotation.rects == rects)
        #expect(annotation.kind == .underline)
        #expect(annotation.color == .pink)
        #expect(annotation.topY == 32)

        annotation.kind = .strikeOut
        annotation.color = .blue
        #expect(annotation.kindRaw == "strikeOut")
        #expect(annotation.colorRaw == "blue")
    }
}
