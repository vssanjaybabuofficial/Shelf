import Foundation
import Observation

/// One place a search matched, inside one book.
struct SearchHit: Identifiable, Equatable {
    enum Kind: Equatable {
        case page
        case highlight(UUID)
        case note(UUID)
    }

    let kind: Kind
    let pageIndex: Int
    let text: String

    var id: String {
        switch kind {
        case .page: "page-\(pageIndex)"
        case .highlight(let id), .note(let id): id.uuidString
        }
    }

    var annotationID: UUID? {
        switch kind {
        case .page: nil
        case .highlight(let id), .note(let id): id
        }
    }
}

struct BookHits: Identifiable {
    let book: Book
    let hits: [SearchHit]
    /// Matching pages beyond the ones listed.
    let morePages: Int

    var id: UUID { book.id }
}

@MainActor
enum LibrarySearch {
    /// Joins index matches with highlights and notes, limited to `books`. Keeps the index's
    /// best-first order; books that match only in highlights or notes follow.
    static func combine(_ matches: [BookMatches], query: SearchQuery, books: [Book]) -> [BookHits] {
        guard query.canSearchContent else { return [] }
        let rank = Dictionary(uniqueKeysWithValues: matches.enumerated().map { ($1.bookID, $0) })
        return books
            .compactMap { book -> BookHits? in
                let match = rank[book.id].map { matches[$0] }
                let hits = annotationHits(in: book, query: query)
                    + (match?.pages ?? []).map { SearchHit(kind: .page, pageIndex: $0.pageIndex, text: $0.snippet) }
                guard !hits.isEmpty else { return nil }
                return BookHits(book: book, hits: hits, morePages: (match?.totalPages ?? 0) - (match?.pages.count ?? 0))
            }
            .sorted { (rank[$0.id] ?? .max, $0.book.title) < (rank[$1.id] ?? .max, $1.book.title) }
    }

    private static func annotationHits(in book: Book, query: SearchQuery) -> [SearchHit] {
        book.annotations
            .sorted { ($0.pageIndex, -$0.topY) < ($1.pageIndex, -$1.topY) }
            .compactMap { annotation in
                if let note = annotation.note, !query.ranges(in: note).isEmpty {
                    return SearchHit(kind: .note(annotation.id), pageIndex: annotation.pageIndex, text: note)
                }
                if !query.ranges(in: annotation.quotedText).isEmpty {
                    return SearchHit(kind: .highlight(annotation.id), pageIndex: annotation.pageIndex, text: annotation.quotedText)
                }
                return nil
            }
    }
}

/// Where a reader window should go, and what to mark there.
struct ReaderTarget: Equatable {
    let pageIndex: Int
    var searchText = ""
    var annotationID: UUID?
}

/// Hands a search result to the reader window showing that book, whether it is open yet or not.
@MainActor
@Observable
final class ReaderNavigator {
    private(set) var targets: [UUID: ReaderTarget] = [:]

    func request(_ target: ReaderTarget, in bookID: UUID) { targets[bookID] = target }
    func take(for bookID: UUID) -> ReaderTarget? { targets.removeValue(forKey: bookID) }
}
