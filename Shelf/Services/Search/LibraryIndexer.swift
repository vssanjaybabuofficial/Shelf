import Foundation
import Observation
import PDFKit

/// Keeps the search index in step with the library, one book at a time in the background.
@MainActor
@Observable
final class LibraryIndexer {
    let index: SearchIndex
    /// Books still waiting for their text to be indexed.
    private(set) var pending: Set<UUID> = []
    /// Books with no searchable text, usually scans.
    private(set) var withoutText: Set<UUID> = []
    /// Goes up whenever new text becomes searchable, so open results can refresh.
    private(set) var revision = 0

    @ObservationIgnored private var library: [UUID: URL] = [:]
    /// Not retried until the next launch, so an unreadable PDF can't loop.
    @ObservationIgnored private var failed: Set<UUID> = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var needsPass = false

    init(index: SearchIndex) { self.index = index }

    /// Call with the whole library whenever books are added or removed.
    func sync(_ books: [UUID: URL]) {
        library = books
        needsPass = true
        guard worker == nil else { return }
        worker = Task {
            while needsPass {
                needsPass = false
                await pass()
            }
            worker = nil
        }
    }

    /// Waits for the current work to finish.
    func waitUntilIdle() async { await worker?.value }

    private func pass() async {
        guard let indexed = try? await index.indexedBooks() else { return }
        for id in indexed.keys where library[id] == nil {
            try? await index.remove(id)
            revision += 1
        }
        withoutText = Set(indexed.filter { $0.value.isComplete && !$0.value.hasText }.keys).intersection(library.keys)
        pending = Set(library.keys.filter { indexed[$0]?.isComplete != true && !failed.contains($0) })

        for id in pending {
            // The library changed: start over so removed books are dropped promptly.
            if needsPass { return }
            guard let url = library[id] else { continue }
            let index = self.index
            let result = await Task.detached(priority: .utility) {
                try? await PageTextExtractor.index(bookID: id, url: url, into: index)
            }.value
            switch result {
            case .some(let book):
                if book.isComplete, !book.hasText { withoutText.insert(id) }
            case .none:
                failed.insert(id)
            }
            pending.remove(id)
            revision += 1
        }
    }
}

/// Reads page text from a PDF and stores it in batches. Runs off the main actor.
enum PageTextExtractor {
    static let batchSize = 20

    static func index(bookID: UUID, url: URL, into index: SearchIndex) async throws -> IndexedBook {
        var state = try await index.begin(bookID)
        guard !state.isComplete else { return state }
        guard let count = PDFDocument(url: url)?.pageCount, count > 0 else {
            throw ShelfError.unreadablePDF(url.lastPathComponent)
        }
        while !state.isComplete {
            let start = state.nextPage
            let end = min(start + batchSize, count)
            // Reopened per batch: PDFKit keeps every page it has parsed until the document is released.
            let texts = autoreleasepool { () -> [String] in
                guard let document = PDFDocument(url: url) else { return [] }
                return (start..<max(start, end)).map { document.page(at: $0)?.string ?? "" }
            }
            guard texts.count == max(0, end - start) else { throw ShelfError.unreadablePDF(url.lastPathComponent) }
            // False means the book was deleted meanwhile.
            guard try await index.append(texts, startingAt: start, to: bookID, isLast: end >= count) else { return state }
            state = try await index.begin(bookID)
        }
        return state
    }
}
