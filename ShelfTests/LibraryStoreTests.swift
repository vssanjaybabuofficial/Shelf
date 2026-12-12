import AppKit
import Foundation
import SwiftData
import Testing
@testable import Shelf

@MainActor
struct LibraryStoreTests {
    let container: ModelContainer
    let context: ModelContext
    let workDirectory: URL
    let paths: LibraryPaths

    init() throws {
        container = try Fixtures.makeContainer()
        context = container.mainContext
        workDirectory = try Fixtures.tempDirectory()
        paths = LibraryPaths(root: workDirectory.appending(path: "Library", directoryHint: .isDirectory))
        try paths.ensureDirectories()
    }

    var store: LibraryStore { LibraryStore(context: context, paths: paths) }

    private func importFixture(title: String? = "Fixture Book", author: String? = "Ada Lovelace", fileName: String = "Fixture.pdf") async throws -> Book {
        let source = try Fixtures.makePDF(pages: ["Hello brave new world", "Second page"], title: title, author: author, fileName: fileName, in: workDirectory)
        let result = await store.importPDFs(at: [source])
        #expect(result.failures.isEmpty)
        return try #require(result.books.first)
    }

    @Test func importCopiesFileAndCreatesBook() async throws {
        let source = try Fixtures.makePDF(pages: ["Hello", "World"], title: "Fixture Book", author: "Ada Lovelace", in: workDirectory)
        let result = await store.importPDFs(at: [source])

        let book = try #require(result.books.first)
        #expect(book.title == "Fixture Book")
        #expect(book.author == "Ada Lovelace")
        #expect(book.pageCount == 2)
        #expect(FileManager.default.fileExists(atPath: paths.bookURL(for: book.fileName).path))
        #expect(FileManager.default.fileExists(atPath: source.path), "the original file must be left in place")
        #expect(try context.fetch(FetchDescriptor<Book>()).count == 1)
    }

    @Test func titleFallsBackToFileName() async throws {
        let book = try await importFixture(title: nil, author: nil, fileName: "Deep Work.pdf")
        #expect(book.title == "Deep Work")
        #expect(book.author == nil)
    }

    @Test func coverIsRenderedFromFirstPage() async throws {
        let book = try await importFixture()
        let coverURL = paths.coverURL(for: book.coverFileName)
        let data = try Data(contentsOf: coverURL)
        let rep = try #require(NSBitmapImageRep(data: data))
        #expect(rep.pixelsHigh == Int(CoverService.coverHeight))
        // US Letter is 612 × 792, so the cover keeps that aspect ratio.
        #expect(abs(rep.pixelsWide - Int((CoverService.coverHeight * 612 / 792).rounded())) <= 1)
        #expect(!book.hasCustomCover)
    }

    @Test func nonPDFIsRejected() async throws {
        let textFile = workDirectory.appending(path: "notes.txt")
        try "hello".write(to: textFile, atomically: true, encoding: .utf8)
        let result = await store.importPDFs(at: [textFile])
        #expect(result.books.isEmpty)
        #expect(result.failures.count == 1)
        #expect(try context.fetch(FetchDescriptor<Book>()).isEmpty)
    }

    @Test func customCoverReplacesAndResetRestores() async throws {
        let book = try await importFixture()
        let autoCover = book.coverFileName
        let image = try Fixtures.makePNG(width: 400, height: 1800, in: workDirectory)

        try store.setCustomCover(for: book, imageURL: image)
        let custom = try #require(book.customCoverFileName)
        #expect(book.hasCustomCover)
        #expect(book.coverFileName == custom)
        #expect(book.coverVersion == 1)
        let rep = try #require(NSBitmapImageRep(data: Data(contentsOf: paths.coverURL(for: custom))))
        #expect(rep.pixelsHigh == Int(CoverService.customCoverMaxHeight), "large covers are scaled down")

        store.resetCover(for: book)
        #expect(!book.hasCustomCover)
        #expect(book.coverFileName == autoCover)
        #expect(!FileManager.default.fileExists(atPath: paths.coverURL(for: custom).path))
        #expect(FileManager.default.fileExists(atPath: paths.coverURL(for: autoCover).path))
    }

    @Test func sectionsAreManyToMany() async throws {
        let book = try await importFixture()
        let fiction = store.createSection(name: "Fiction", symbol: "book", color: .purple)
        let toRead = store.createSection(name: "To Read", symbol: "clock", color: .orange)

        store.setMembership(of: book, in: fiction, isMember: true)
        store.setMembership(of: book, in: toRead, isMember: true)
        store.setMembership(of: book, in: toRead, isMember: true) // idempotent

        #expect(book.sections.count == 2)
        #expect(fiction.books.map(\.id) == [book.id])
        #expect(toRead.books.map(\.id) == [book.id])
        #expect(toRead.sortOrder == fiction.sortOrder + 1)

        store.setMembership(of: book, in: fiction, isMember: false)
        #expect(book.sections.map(\.id) == [toRead.id])
        #expect(fiction.books.isEmpty)
    }

    @Test func deletingSectionKeepsBooks() async throws {
        let book = try await importFixture()
        let section = store.createSection(name: "Fiction", symbol: "book", color: .purple)
        store.setMembership(of: book, in: section, isMember: true)

        store.delete(section)

        #expect(try context.fetch(FetchDescriptor<Book>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<ShelfSection>()).isEmpty)
        #expect(book.sections.isEmpty)
    }

    @Test func importIntoSectionAddsMembership() async throws {
        let section = store.createSection(name: "Work", symbol: "briefcase", color: .blue)
        let source = try Fixtures.makePDF(pages: ["Hi"], in: workDirectory)
        let result = await store.importPDFs(at: [source], into: section)
        let book = try #require(result.books.first)
        #expect(book.sections.map(\.id) == [section.id])
    }

    @Test func deletingBookCascadesAndRemovesFiles() async throws {
        let book = try await importFixture()
        let annotation = BookAnnotation(kind: .highlight, color: .yellow, pageIndex: 0, rects: [CGRect(x: 1, y: 2, width: 3, height: 4)], quotedText: "Hello")
        context.insert(annotation)
        annotation.book = book
        let bookmark = Bookmark(pageIndex: 1)
        context.insert(bookmark)
        bookmark.book = book
        try context.save()
        let pdfURL = paths.bookURL(for: book.fileName)
        let coverURL = paths.coverURL(for: book.autoCoverFileName)

        store.delete(book)

        #expect(try context.fetch(FetchDescriptor<Book>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<BookAnnotation>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Bookmark>()).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: pdfURL.path))
        #expect(!FileManager.default.fileExists(atPath: coverURL.path))
    }

    @Test func progressTracksLastPage() {
        let book = Book(title: "T", fileName: "f.pdf", autoCoverFileName: "f.png", pageCount: 11)
        #expect(book.progress == 0)
        book.lastPageIndex = 5
        #expect(book.progress == 0.5)
        book.lastPageIndex = 10
        #expect(book.progress == 1)
    }
}
