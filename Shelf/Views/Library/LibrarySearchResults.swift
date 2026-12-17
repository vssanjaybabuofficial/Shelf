import SwiftUI

/// Results for the library search field: books by title or author, then matching text,
/// highlights and notes grouped by book.
struct LibrarySearchResults: View {
    let searchText: String
    let titleMatches: [Book]
    /// Books in the current sidebar selection.
    let scope: [Book]
    let actions: BookActions
    let openHit: (Book, SearchHit) -> Void

    @Environment(LibraryIndexer.self) private var indexer
    @State private var groups: [BookHits] = []
    @State private var query = SearchQuery("")
    @State private var isSearching = true
    @State private var errorMessage: String?

    private struct SearchKey: Equatable {
        let text: String
        let revision: Int
        let books: Set<UUID>
    }

    private var key: SearchKey {
        SearchKey(text: searchText, revision: indexer.revision, books: Set(scope.map(\.id)))
    }

    /// Guards against showing a book that was deleted after the search ran.
    private var visibleGroups: [BookHits] {
        let ids = Set(scope.map(\.id))
        return groups.filter { ids.contains($0.id) }
    }

    var body: some View {
        Group {
            if titleMatches.isEmpty, visibleGroups.isEmpty, errorMessage == nil {
                if isSearching {
                    ProgressView()
                } else {
                    ContentUnavailableView {
                        Label("No Results for “\(searchText)”", systemImage: "magnifyingglass")
                    } description: {
                        Text(coverageNote ?? "Check the spelling or try another search.")
                    }
                }
            } else {
                results
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: key) { await search() }
    }

    private var results: some View {
        List {
            if !titleMatches.isEmpty {
                Section("Books") {
                    ForEach(titleMatches) { book in
                        Button { actions.open(book) } label: { BookResultRow(book: book) }
                            .buttonStyle(.plain)
                            .contextMenu { BookMenu(book: book, actions: actions) }
                    }
                }
            }
            ForEach(visibleGroups) { group in
                Section {
                    ForEach(group.hits) { hit in
                        Button { openHit(group.book, hit) } label: { HitRow(hit: hit, query: query) }
                            .buttonStyle(.plain)
                    }
                    if group.morePages > 0 {
                        Text("And \(group.morePages) more page\(group.morePages == 1 ? "" : "s"). Open the book and press ⌘F to see them all.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(group.book.title)
                }
            }
            if let note = errorMessage ?? coverageNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.inset)
    }

    /// Says what the search could not look at, so a missing result isn't a mystery.
    private var coverageNote: String? {
        let ids = Set(scope.map(\.id))
        let pending = indexer.pending.intersection(ids).count
        let scans = indexer.withoutText.intersection(ids).count
        var parts: [String] = []
        if pending > 0 { parts.append("Still reading the text of \(pending) book\(pending == 1 ? "" : "s").") }
        if scans > 0 { parts.append("\(scans) book\(scans == 1 ? " has" : "s have") no searchable text, usually because the pages are scanned.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func search() async {
        isSearching = true
        // Wait for a pause in typing; a newer key cancels this task.
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let newQuery = SearchQuery(searchText)
        do {
            let matches = try await indexer.index.search(newQuery)
            guard !Task.isCancelled else { return }
            groups = LibrarySearch.combine(matches, query: newQuery, books: scope)
            errorMessage = nil
        } catch {
            guard !Task.isCancelled else { return }
            groups = LibrarySearch.combine([], query: newQuery, books: scope)
            errorMessage = "Book text could not be searched: \(error.localizedDescription)"
        }
        query = newQuery
        isSearching = false
    }
}

private struct BookResultRow: View {
    let book: Book

    var body: some View {
        HStack(spacing: 12) {
            CoverImageView(book: book, cornerRadius: 2)
                .frame(width: 32, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.headline).lineLimit(1)
                if let author = book.author {
                    Text(author).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

private struct HitRow: View {
    let hit: SearchHit
    let query: SearchQuery

    private var symbol: (name: String, label: String) {
        switch hit.kind {
        case .page: ("doc.text", "Page text")
        case .highlight: ("highlighter", "Highlight")
        case .note: ("note.text", "Note")
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol.name)
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .help(symbol.label)
                .accessibilityLabel(symbol.label)
            Text(markedText).lineLimit(3)
            Spacer(minLength: 12)
            Text("Page \(hit.pageIndex + 1)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private var markedText: AttributedString {
        var result = AttributedString()
        var position = hit.text.startIndex
        for range in query.ranges(in: hit.text, requiringAll: false) {
            result += AttributedString(hit.text[position..<range.lowerBound])
            var match = AttributedString(hit.text[range])
            match.inlinePresentationIntent = .stronglyEmphasized
            result += match
            position = range.upperBound
        }
        return result + AttributedString(hit.text[position...])
    }
}
