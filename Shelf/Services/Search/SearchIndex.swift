import Foundation

/// A page whose text matches a query.
struct PageMatch: Equatable, Sendable {
    let pageIndex: Int
    /// Text around the match, on one line.
    let snippet: String
}

/// Matches in one book: the best few pages, and how many there are in all.
struct BookMatches: Equatable, Sendable {
    let bookID: UUID
    var pages: [PageMatch]
    var totalPages: Int
}

struct IndexedBook: Equatable, Sendable {
    /// Pages before this one are stored.
    var nextPage: Int
    var isComplete: Bool
    var hasText: Bool
}

/// Full-text index of every page, kept apart from the library database. It is only a cache:
/// a damaged or outdated file is thrown away and filled again.
actor SearchIndex {
    private static let version = 1

    private let url: URL
    private var connection: SQLiteDatabase?

    init(url: URL) { self.url = url }

    // MARK: Writing

    /// Registers the book if needed and returns how far it has been indexed.
    func begin(_ bookID: UUID) throws -> IndexedBook {
        try withDatabase { db in
            try db.run("INSERT OR IGNORE INTO books (id, next_page, complete, has_text) VALUES (?, 0, 0, 0)", [.text(bookID.uuidString)])
            return try Self.books(in: db)[bookID] ?? IndexedBook(nextPage: 0, isComplete: false, hasText: false)
        }
    }

    /// Stores a run of pages and the progress in one step, so a quit never leaves half a batch.
    /// Returns false when the book is gone or the batch isn't the next one; nothing is stored then.
    func append(_ texts: [String], startingAt page: Int, to bookID: UUID, isLast: Bool) throws -> Bool {
        try withDatabase { db in
            guard let book = try Self.books(in: db)[bookID], !book.isComplete, book.nextPage == page else { return false }
            let id = SQLiteValue.text(bookID.uuidString)
            try db.transaction {
                var hasText = book.hasText
                for (offset, text) in texts.enumerated() {
                    guard text.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                    hasText = true
                    try db.run("INSERT INTO pages (book_id, page) VALUES (?, ?)", [id, .int(page + offset)])
                    try db.run("INSERT INTO page_text (rowid, text) VALUES (last_insert_rowid(), ?)", [.text(text)])
                }
                try db.run(
                    "UPDATE books SET next_page = ?, complete = ?, has_text = ? WHERE id = ?",
                    [.int(page + texts.count), .int(isLast ? 1 : 0), .int(hasText ? 1 : 0), id]
                )
            }
            return true
        }
    }

    func remove(_ bookID: UUID) throws {
        try withDatabase { db in
            let id = SQLiteValue.text(bookID.uuidString)
            try db.transaction {
                try db.run("DELETE FROM page_text WHERE rowid IN (SELECT id FROM pages WHERE book_id = ?)", [id])
                try db.run("DELETE FROM pages WHERE book_id = ?", [id])
                try db.run("DELETE FROM books WHERE id = ?", [id])
            }
        }
    }

    // MARK: Reading

    func indexedBooks() throws -> [UUID: IndexedBook] {
        try withDatabase { try Self.books(in: $0) }
    }

    /// Best matches first, both across books and within each book.
    func search(_ query: SearchQuery, pagesPerBook: Int = 5) throws -> [BookMatches] {
        guard query.canSearchContent else { return [] }
        return try withDatabase { db in
            var order: [UUID] = []
            var best: [UUID: [(row: Int, page: Int)]] = [:]
            var totals: [UUID: Int] = [:]
            try db.query("""
                SELECT pages.id, pages.book_id, pages.page FROM page_text
                JOIN pages ON pages.id = page_text.rowid
                WHERE page_text MATCH ? ORDER BY page_text.rank, pages.id
                """, [.text(query.ftsExpression)]) { row in
                guard let book = UUID(uuidString: row.text(1)) else { return }
                if totals[book] == nil { order.append(book) }
                totals[book, default: 0] += 1
                if best[book, default: []].count < pagesPerBook {
                    best[book, default: []].append((row.int(0), row.int(2)))
                }
            }
            // FTS5's own snippet() repeats the whole prefix search for every page, which takes
            // seconds in a large library. Reading the page text by row is immediate.
            return try order.map { book in
                let pages = try (best[book] ?? []).map { item in
                    // A newer search is waiting; don't hold it up.
                    try Task.checkCancellation()
                    var text = ""
                    try db.query("SELECT text FROM page_text WHERE rowid = ?", [.int(item.row)]) { text = $0.text(0) }
                    return PageMatch(pageIndex: item.page, snippet: query.snippet(of: text))
                }
                return BookMatches(bookID: book, pages: pages, totalPages: totals[book] ?? pages.count)
            }
        }
    }

    // MARK: File

    private static func books(in db: SQLiteDatabase) throws -> [UUID: IndexedBook] {
        var result: [UUID: IndexedBook] = [:]
        try db.query("SELECT id, next_page, complete, has_text FROM books") { row in
            guard let id = UUID(uuidString: row.text(0)) else { return }
            result[id] = IndexedBook(nextPage: row.int(1), isComplete: row.int(2) == 1, hasText: row.int(3) == 1)
        }
        return result
    }

    private func withDatabase<T>(_ body: (SQLiteDatabase) throws -> T) throws -> T {
        do {
            return try body(database())
        } catch let error as SQLiteError where error.isCorruption {
            deleteFile()
            return try body(database())
        }
    }

    private func database() throws -> SQLiteDatabase {
        if let connection { return connection }
        var db = try SQLiteDatabase(url: url)
        var version = 0
        var tables = 0
        try db.query("PRAGMA user_version") { version = $0.int(0) }
        try db.query("SELECT count(*) FROM sqlite_master") { tables = $0.int(0) }
        if tables > 0, version != Self.version {
            deleteFile()
            db = try SQLiteDatabase(url: url)
            tables = 0
        }
        try db.run("PRAGMA journal_mode = WAL")
        try db.run("PRAGMA synchronous = NORMAL")
        if tables == 0 {
            try db.transaction {
                try db.run("CREATE TABLE books (id TEXT PRIMARY KEY, next_page INTEGER NOT NULL, complete INTEGER NOT NULL, has_text INTEGER NOT NULL)")
                try db.run("CREATE TABLE pages (id INTEGER PRIMARY KEY, book_id TEXT NOT NULL, page INTEGER NOT NULL, UNIQUE (book_id, page))")
                try db.run("CREATE VIRTUAL TABLE page_text USING fts5(text, tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3')")
                try db.run("PRAGMA user_version = \(Self.version)")
            }
        }
        connection = db
        return db
    }

    private func deleteFile() {
        connection = nil
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path(percentEncoded: false) + suffix)
        }
    }
}
