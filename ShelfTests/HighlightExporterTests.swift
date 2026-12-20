import Foundation
import Testing
@testable import Shelf

struct HighlightExporterTests {
    @Test func groupsByPageInReadingOrder() throws {
        let entries = [
            ExportEntry(pageIndex: 2, kind: .underline, color: .blue, text: "later page", note: nil, topY: 100),
            ExportEntry(pageIndex: 0, kind: .highlight, color: .yellow, text: "lower on page one", note: nil, topY: 200),
            ExportEntry(pageIndex: 0, kind: .highlight, color: .green, text: "top of page one", note: "My note", topY: 700),
        ]
        let markdown = HighlightExporter.markdown(title: "My Book", author: "Ada", entries: entries)

        #expect(markdown.hasPrefix("# My Book\n_by Ada_"))
        #expect(markdown.contains("3 annotations"))
        #expect(markdown.contains("> top of page one"))
        #expect(markdown.contains("**Note:** My note"))
        #expect(markdown.contains("_Blue underline_"))

        let page1 = try #require(markdown.range(of: "## Page 1"))
        let page3 = try #require(markdown.range(of: "## Page 3"))
        let top = try #require(markdown.range(of: "top of page one"))
        let lower = try #require(markdown.range(of: "lower on page one"))
        #expect(page1.lowerBound < page3.lowerBound)
        #expect(top.lowerBound < lower.lowerBound)
        #expect(markdown.components(separatedBy: "## Page 1").count == 2, "one heading per page")
    }

    @Test func multilineQuotesStayQuoted() {
        let entries = [ExportEntry(pageIndex: 0, kind: .highlight, color: .yellow, text: "line one\nline two", note: nil, topY: 0)]
        let markdown = HighlightExporter.markdown(title: "T", author: nil, entries: entries)
        #expect(markdown.contains("> line one\n> line two"))
        #expect(!markdown.contains("_by"))
    }

    @Test(arguments: ["line one\r\nline two", "line one\rline two"])
    func quotesWithCarriageReturnsStayQuoted(text: String) {
        let entries = [ExportEntry(pageIndex: 0, kind: .highlight, color: .yellow, text: text, note: nil, topY: 0)]
        let markdown = HighlightExporter.markdown(title: "T", author: nil, entries: entries)
        #expect(markdown.contains("> line one\n> line two"))
        #expect(!markdown.unicodeScalars.contains("\r"))
    }

    @Test func emptyExportSaysSo() {
        let markdown = HighlightExporter.markdown(title: "Empty", author: nil, entries: [])
        #expect(markdown.contains("_No highlights yet._"))
        #expect(markdown.contains("0 annotations"))
    }
}
