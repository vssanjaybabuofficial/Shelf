import Foundation
import PDFKit
import SwiftData
import Testing
@testable import Shelf

@MainActor
struct LibrarySearchTests {
    let container: ModelContainer
    let directory: URL

    init() throws {
        container = try Fixtures.makeContainer()
        directory = try Fixtures.tempDirectory()
    }

    private func makeBook(_ title: String, pageCount: Int = 3) -> Book {
        let book = Book(title: title, fileName: "x.pdf", autoCoverFileName: "x.png", pageCount: pageCount)
        container.mainContext.insert(book)
        return book
    }

    private func annotate(_ book: Book, page: Int, quote: String, note: String? = nil) -> BookAnnotation {
        let annotation = BookAnnotation(kind: .highlight, color: .yellow, pageIndex: page, rects: [CGRect(x: 72, y: 700, width: 80, height: 20)], quotedText: quote, note: note)
        book.annotations.append(annotation)
        return annotation
    }

    @Test func combinesTextHighlightsAndNotesByBook() throws {
        let whale = makeBook("Whale"), garden = makeBook("Garden"), other = makeBook("Other")
        let note = annotate(garden, page: 2, quote: "roses", note: "Like the harpoon scene")
        let quote = annotate(whale, page: 0, quote: "the harpoon flew")
        let matches = [BookMatches(bookID: whale.id, pages: [PageMatch(pageIndex: 1, snippet: "a harpoon")], totalPages: 4)]

        let groups = LibrarySearch.combine(matches, query: SearchQuery("harpoon"), books: [garden, other, whale])
        #expect(groups.map(\.book.title) == ["Whale", "Garden"])
        #expect(groups[0].hits.map(\.kind) == [.highlight(quote.id), .page])
        #expect(groups[0].morePages == 3)
        #expect(groups[1].hits.map(\.kind) == [.note(note.id)])
    }

    @Test func staysWithinTheGivenBooks() {
        let hidden = makeBook("Hidden")
        let matches = [BookMatches(bookID: hidden.id, pages: [PageMatch(pageIndex: 0, snippet: "word")], totalPages: 1)]
        #expect(LibrarySearch.combine(matches, query: SearchQuery("word"), books: []).isEmpty)
    }

    @Test func snippetsMarkWhicheverWordsTheyContain() {
        #expect(SearchQuery("alpha beta").ranges(in: "only alpha here", requiringAll: false).count == 1)
    }

    @Test func navigatorHandsEachTargetOverOnce() {
        let navigator = ReaderNavigator(), id = UUID()
        navigator.request(ReaderTarget(pageIndex: 4), in: id)
        #expect(navigator.take(for: UUID()) == nil)
        #expect(navigator.take(for: id)?.pageIndex == 4)
        #expect(navigator.take(for: id) == nil)
    }

    @Test func readerJumpsToPageAndMarksMatches() throws {
        let url = try Fixtures.makePDF(pages: ["Start", "Middle", "A harpoon and a harpoon"], in: directory)
        let book = makeBook("Whale")
        let model = ReaderModel(book: book, documentURL: url, context: container.mainContext)
        model.restorePosition()
        model.show(ReaderTarget(pageIndex: 2, searchText: "harpoon"))
        let document = try #require(model.document)
        #expect(document.index(for: try #require(model.pdfView.currentPage)) == 2)
        #expect(model.searchResults.map(\.string) == ["harpoon", "harpoon"])
        #expect(model.searchText == "harpoon")
    }

    @Test func readerSelectsTheHighlight() throws {
        let url = try Fixtures.makePDF(pages: ["Start", "Middle"], in: directory)
        let book = makeBook("Whale", pageCount: 2)
        let annotation = annotate(book, page: 1, quote: "Middle")
        let model = ReaderModel(book: book, documentURL: url, context: container.mainContext)
        model.restorePosition()
        model.show(ReaderTarget(pageIndex: 1, searchText: "middle", annotationID: annotation.id))
        #expect(model.selectedAnnotationID == annotation.id)
        #expect(model.searchResults.isEmpty)
    }
}
