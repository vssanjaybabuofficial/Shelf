import Foundation
import Testing
@testable import Shelf

struct SearchQueryTests {
    @Test func splitsIntoQuotedWordsWithAPrefix() {
        #expect(SearchQuery("brave new").ftsExpression == "\"brave\" \"new\"*")
        #expect(SearchQuery("foo\"bar").words == ["foo", "bar"])
        #expect(SearchQuery(" * \" ").words.isEmpty)
        #expect(!SearchQuery("a").canSearchContent)
        #expect(SearchQuery("ab").canSearchContent)
    }

    @Test func snippetSurroundsTheFirstMatch() {
        let filler = Array(repeating: "filler", count: 60).joined(separator: "\n")
        let snippet = SearchQuery("needle").snippet(of: filler + " needle " + filler)
        #expect(snippet.contains("filler needle filler"))
        #expect(snippet.hasPrefix("…filler") && snippet.hasSuffix("filler…"))
        #expect(snippet.count < 200)
        #expect(SearchQuery("needle").snippet(of: "a\nneedle") == "a needle")
    }

    @Test func rangesFollowTheIndexRules() {
        let text = "The Café serves coffee; decaf too"
        #expect(SearchQuery("caf").ranges(in: text).map { String(text[$0]) } == ["Caf"])
        #expect(SearchQuery("cafe cof").ranges(in: text).map { String(text[$0]) } == ["Café", "cof"])
        #expect(SearchQuery("serv coffee").ranges(in: text).isEmpty)
        #expect(SearchQuery("").ranges(in: text).isEmpty)
    }
}

struct SearchIndexTests {
    let url: URL
    let index: SearchIndex

    init() throws {
        url = try Fixtures.tempDirectory().appending(path: "SearchIndex.sqlite")
        index = SearchIndex(url: url)
    }

    private func add(_ pages: [String], to index: SearchIndex? = nil) async throws -> UUID {
        let id = UUID()
        let target = index ?? self.index
        _ = try await target.begin(id)
        #expect(try await target.append(pages, startingAt: 0, to: id, isLast: true))
        return id
    }

    @Test func findsBookPageAndSnippet() async throws {
        let whale = try await add(["Nothing here", "Call me Ishmael.\nSome years ago"])
        _ = try await add(["A different story"])
        let results = try await index.search(SearchQuery("ishm"))
        #expect(results.map(\.bookID) == [whale])
        #expect(results.first?.pages.map(\.pageIndex) == [1])
        #expect(results.first?.pages.first?.snippet == "Call me Ishmael. Some years ago")
    }

    @Test func ignoresCaseAndAccentsAndNeedsEveryWord() async throws {
        _ = try await add(["Un café noir", "noir only"])
        #expect(try await index.search(SearchQuery("CAFE noir")).first?.totalPages == 1)
        #expect(try await index.search(SearchQuery("cafe rouge")).isEmpty)
    }

    @Test(arguments: ["\"", "*", "AND", "foo\"bar", "NEAR(", "a OR b", "-x", "col:val", "^^", "'; DROP TABLE books", "\0ab"])
    func oddInputNeverFails(_ text: String) async throws {
        _ = try await add(["plain text"])
        _ = try await index.search(SearchQuery(text))
    }

    @Test func limitsPagesPerBookButCountsAll() async throws {
        _ = try await add(Array(repeating: "needle", count: 9))
        let result = try #require(try await index.search(SearchQuery("needle"), pagesPerBook: 3).first)
        #expect(result.pages.count == 3)
        #expect(result.totalPages == 9)
    }

    @Test func removingABookRemovesItsText() async throws {
        let id = try await add(["needle"])
        try await index.remove(id)
        #expect(try await index.search(SearchQuery("needle")).isEmpty)
        #expect(try await index.append(["needle"], startingAt: 0, to: id, isLast: true) == false)
    }

    @Test func repeatedBatchIsRefused() async throws {
        let id = UUID()
        _ = try await index.begin(id)
        #expect(try await index.append(["one"], startingAt: 0, to: id, isLast: false))
        #expect(try await index.append(["one"], startingAt: 0, to: id, isLast: false) == false)
        #expect(try await index.begin(id) == IndexedBook(nextPage: 1, isComplete: false, hasText: true))
    }

    @Test func persistsAcrossOpens() async throws {
        let id = try await add(["needle"])
        #expect(try await SearchIndex(url: url).search(SearchQuery("needle")).map(\.bookID) == [id])
    }

    @Test func damagedFileIsReplaced() async throws {
        try Data(repeating: 0x41, count: 8192).write(to: url)
        _ = try await add(["needle"])
        #expect(try await index.search(SearchQuery("needle")).count == 1)
    }

    @Test func otherVersionIsRebuilt() async throws {
        do {
            let old = try SQLiteDatabase(url: url)
            try old.run("CREATE TABLE books (something TEXT)")
            try old.run("PRAGMA user_version = 99")
        }
        _ = try await add(["needle"])
        #expect(try await index.search(SearchQuery("needle")).count == 1)
    }
}

@MainActor
struct LibraryIndexerTests {
    let directory: URL
    let index: SearchIndex
    let indexer: LibraryIndexer

    init() throws {
        directory = try Fixtures.tempDirectory()
        index = SearchIndex(url: directory.appending(path: "SearchIndex.sqlite"))
        indexer = LibraryIndexer(index: index)
    }

    @Test func indexesNewBooksAndDropsDeletedOnes() async throws {
        let first = UUID(), second = UUID()
        let a = try Fixtures.makePDF(pages: ["Hello brave world", "Quiet lighthouse"], fileName: "a.pdf", in: directory)
        let b = try Fixtures.makePDF(pages: ["Another lighthouse"], fileName: "b.pdf", in: directory)
        indexer.sync([first: a])
        indexer.sync([first: a, second: b])
        await indexer.waitUntilIdle()
        #expect(indexer.pending.isEmpty)
        #expect(Set(try await index.search(SearchQuery("lighthouse")).map(\.bookID)) == [first, second])

        indexer.sync([second: b])
        await indexer.waitUntilIdle()
        #expect(try await index.search(SearchQuery("lighthouse")).map(\.bookID) == [second])
    }

    @Test func resumesWhereItStopped() async throws {
        let id = UUID()
        let pages = (0..<45).map { "needle number \($0)" }
        let url = try Fixtures.makePDF(pages: pages, in: directory)
        _ = try await index.begin(id)
        _ = try await index.append(Array(pages.prefix(20)), startingAt: 0, to: id, isLast: false)

        indexer.sync([id: url])
        await indexer.waitUntilIdle()
        #expect(try await index.begin(id) == IndexedBook(nextPage: 45, isComplete: true, hasText: true))
        #expect(try await index.search(SearchQuery("needle")).first?.totalPages == 45)
    }

    @Test func reportsBooksWithoutTextAndSkipsUnreadableOnes() async throws {
        let scan = UUID(), missing = UUID()
        let url = try Fixtures.makePDF(pages: ["", ""], in: directory)
        indexer.sync([scan: url, missing: directory.appending(path: "missing.pdf")])
        await indexer.waitUntilIdle()
        #expect(indexer.withoutText == [scan])
        #expect(indexer.pending.isEmpty)
    }
}
