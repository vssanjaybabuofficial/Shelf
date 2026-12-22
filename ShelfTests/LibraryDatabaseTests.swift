import Foundation
import SwiftData
import Testing
@testable import Shelf

@MainActor
struct LibraryDatabaseTests {
    let url: URL

    init() throws { url = try Fixtures.tempDirectory().appending(path: "Library.store") }

    /// Writes a store the way Shelf did before it had a versioned schema.
    private func writeUnversionedStore() throws {
        let container = try ModelContainer(
            for: Book.self, ShelfSection.self, BookAnnotation.self, Bookmark.self,
            configurations: ModelConfiguration(url: url, cloudKitDatabase: .none)
        )
        let context = container.mainContext
        let book = Book(title: "Old Book", author: "Ada", fileName: "a.pdf", autoCoverFileName: "a.png", pageCount: 9)
        book.lastPageIndex = 4
        context.insert(book)
        let section = ShelfSection(name: "Work", sortOrder: 2)
        context.insert(section)
        book.sections.append(section)
        book.annotations.append(BookAnnotation(kind: .underline, color: .pink, pageIndex: 3, rects: [CGRect(x: 1, y: 2, width: 3, height: 4)], quotedText: "quote", note: "note"))
        book.bookmarks.append(Bookmark(pageIndex: 7, label: "here"))
        try context.save()
    }

    @Test func opensAStoreFromBeforeVersioning() throws {
        try writeUnversionedStore()
        let container = try LibraryDatabase.open(at: url)
        let book = try #require(try container.mainContext.fetch(FetchDescriptor<Book>()).first)
        #expect(book.title == "Old Book")
        #expect(book.lastPageIndex == 4)
        #expect(book.sections.map(\.name) == ["Work"])
        #expect(book.annotations.first?.note == "note")
        #expect(book.annotations.first?.rects == [CGRect(x: 1, y: 2, width: 3, height: 4)])
        #expect(book.bookmarks.first?.label == "here")
    }

    @Test func createsANewStore() throws {
        let container = try LibraryDatabase.open(at: url)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<Book>()) == 0)
    }

    @Test func refusesAndKeepsADamagedStore() throws {
        let junk = Data(repeating: 0x41, count: 8192)
        try junk.write(to: url)
        #expect(throws: (any Error).self) { try LibraryDatabase.open(at: url) }
        #expect(try Data(contentsOf: url) == junk)
    }

    @Test func refusesATruncatedStore() throws {
        try writeUnversionedStore()
        try SQLiteDatabase(url: url).run("PRAGMA wal_checkpoint(TRUNCATE)")
        let whole = try Data(contentsOf: url)
        let half = whole.prefix(whole.count / 2)
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path(percentEncoded: false) + suffix) }
        try half.write(to: url)
        #expect(throws: (any Error).self) { try LibraryDatabase.open(at: url) }
        #expect(try Data(contentsOf: url) == half)
    }
}
