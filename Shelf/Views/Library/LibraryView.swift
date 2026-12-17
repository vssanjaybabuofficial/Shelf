import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum SidebarSelection: Hashable {
    case all, recent, unsorted
    case section(UUID)
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case recent, title, author, dateAdded
    var id: Self { self }
    var label: String {
        switch self {
        case .recent: "Recently Opened"
        case .title: "Title"
        case .author: "Author"
        case .dateAdded: "Date Added"
        }
    }
}

enum LibraryLayout: String, CaseIterable {
    case grid, list
}

/// Actions a book card, table row or menu can trigger.
@MainActor
struct BookActions {
    var sections: [ShelfSection]
    var open: (Book) -> Void
    var showInfo: (Book) -> Void
    var chooseCover: (Book) -> Void
    var resetCover: (Book) -> Void
    var exportHighlights: (Book) -> Void
    var delete: (Book) -> Void
    var setMembership: (Book, ShelfSection, Bool) -> Void
    var handleDrop: (Book, [URL]) -> Bool
    var newSection: () -> Void
}

struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.libraryPaths) private var paths
    @Environment(\.openWindow) private var openWindow
    @Environment(LibraryIndexer.self) private var indexer
    @Environment(LibraryLauncher.self) private var launcher
    @Environment(ReaderNavigator.self) private var navigator

    @Query(sort: \ShelfSection.sortOrder) private var sections: [ShelfSection]
    @Query private var books: [Book]

    @State private var selection: SidebarSelection? = .all
    @State private var searchText = ""
    @AppStorage("librarySort") private var sort: LibrarySort = .recent
    @AppStorage("libraryLayout") private var layout: LibraryLayout = .grid

    @State private var showImporter = false
    @State private var importCount = 0
    @State private var errorMessages: [String] = []
    @State private var isDropTargeted = false
    @State private var infoBook: Book?
    @State private var bookToDelete: Book?
    @State private var sectionDraft: SectionDraft?
    @State private var duplicates: [DuplicateImport] = []
    /// The section that was showing when the duplicates were dropped.
    @State private var duplicatesSection: ShelfSection?

    private var store: LibraryStore { LibraryStore(context: context, paths: paths) }

    private var currentSection: ShelfSection? {
        guard case .section(let id) = selection else { return nil }
        return sections.first { $0.id == id }
    }

    private var query: String { searchText.trimmingCharacters(in: .whitespaces) }

    /// Every book in the sidebar selection, before searching.
    private var booksInSelection: [Book] {
        switch selection ?? .all {
        case .all: books
        case .recent: books.filter { $0.lastOpened != nil }
        case .unsorted: books.filter { $0.sections.isEmpty }
        case .section(let id): books.filter { $0.sections.contains { $0.id == id } }
        }
    }

    private var visibleBooks: [Book] {
        var result = booksInSelection
        if !query.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || ($0.author?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }

        let effectiveSort = selection == .recent ? .recent : sort
        switch effectiveSort {
        case .recent:
            result.sort { ($0.lastOpened ?? $0.dateAdded) > ($1.lastOpened ?? $1.dateAdded) }
        case .title:
            result.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .author:
            result.sort { ($0.author ?? "~").localizedStandardCompare($1.author ?? "~") == .orderedAscending }
        case .dateAdded:
            result.sort { $0.dateAdded > $1.dateAdded }
        }
        return result
    }

    private var title: String {
        switch selection ?? .all {
        case .all: "All Books"
        case .recent: "Recently Read"
        case .unsorted: "Unsorted"
        case .section: currentSection?.name ?? "Section"
        }
    }

    private var actions: BookActions {
        BookActions(
            sections: sections,
            open: { openWindow(id: WindowID.reader, value: $0.id) },
            showInfo: { infoBook = $0 },
            chooseCover: chooseCover,
            resetCover: { store.resetCover(for: $0) },
            exportHighlights: { HighlightExporter.presentExport(for: $0) },
            delete: { bookToDelete = $0 },
            setMembership: { store.setMembership(of: $0, in: $1, isMember: $2) },
            handleDrop: handleDrop,
            newSection: { sectionDraft = SectionDraft() }
        )
    }

    var body: some View {
        NavigationSplitView {
            LibrarySidebar(
                selection: $selection,
                sections: sections,
                books: books,
                sectionDraft: $sectionDraft
            )
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 320)
        } detail: {
            detail
                .navigationTitle(title)
                .navigationSubtitle("\(visibleBooks.count) book\(visibleBooks.count == 1 ? "" : "s")")
                .dropDestination(for: URL.self) { urls, _ in
                    importBooks(urls)
                    return true
                } isTargeted: { isDropTargeted = $0 }
                .overlay {
                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search books, text and notes")
        .onChange(of: Set(books.map(\.id)), initial: true) {
            indexer.sync(Dictionary(uniqueKeysWithValues: books.map { ($0.id, paths.bookURL(for: $0.fileName)) }))
        }
        .toolbar { toolbar }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importBooks(urls) }
        }
        .focusedSceneValue(\.showImporter, $showImporter)
        .sheet(item: $infoBook) { book in
            BookInfoSheet(book: book, actions: actions)
        }
        .sheet(item: $sectionDraft) { draft in
            SectionEditor(draft: draft)
        }
        .confirmationDialog(
            "Remove “\(bookToDelete?.title ?? "")” from your library?",
            isPresented: Binding(get: { bookToDelete != nil }, set: { if !$0 { bookToDelete = nil } }),
            presenting: bookToDelete
        ) { book in
            Button("Remove Book", role: .destructive) { store.delete(book) }
        } message: { _ in
            Text("Shelf's copy of the PDF, its cover, highlights and bookmarks will be deleted. The original file you imported is not affected.")
        }
        .onAppear(perform: showLaunchNotice)
        .sheet(isPresented: .constant(launcher.activity != nil)) {
            ProgressView(launcher.activity ?? "").padding(40).interactiveDismissDisabled()
        }
        .alert(
            duplicates.count == 1 ? "This book is already in your library" : "\(duplicates.count) books are already in your library",
            isPresented: Binding(get: { !duplicates.isEmpty }, set: { if !$0 { duplicates = [] } }),
            presenting: duplicates
        ) { items in
            Button(items.count == 1 ? "Skip" : "Skip Duplicates", role: .cancel) { duplicates = [] }
            Button("Import Anyway") {
                addBooks(items.map(\.url), to: duplicatesSection)
                duplicates = []
            }
        } message: { items in
            Text(duplicateMessage(items))
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { !errorMessages.isEmpty }, set: { if !$0 { errorMessages = [] } })
        ) {
            Button("OK") { errorMessages = [] }
        } message: {
            Text(errorMessages.joined(separator: "\n"))
        }
    }

    @ViewBuilder
    private var detail: some View {
        if books.isEmpty {
            ContentUnavailableView {
                Label("Your Shelf Is Empty", systemImage: "books.vertical")
            } description: {
                Text("Drag PDF files here, or import them to start your library.")
            } actions: {
                Button("Import PDFs…") { showImporter = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if !query.isEmpty {
            LibrarySearchResults(
                searchText: query,
                titleMatches: visibleBooks,
                scope: booksInSelection,
                actions: actions,
                openHit: openHit
            )
        } else if visibleBooks.isEmpty {
            ContentUnavailableView {
                Label("No Books Here", systemImage: "tray")
            } description: {
                Text(emptyDescription)
            }
        } else if layout == .grid {
            LibraryGrid(books: visibleBooks, actions: actions)
        } else {
            LibraryTable(books: visibleBooks, actions: actions)
        }
    }

    private var emptyDescription: String {
        switch selection ?? .all {
        case .recent: "Books you open will appear here."
        case .unsorted: "Every book belongs to at least one section."
        default: "Drag books onto this section in the sidebar, or drop PDFs here to import them straight into it."
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            if importCount > 0 {
                ProgressView().controlSize(.small).help("Importing…")
            }
        }
        ToolbarItem(placement: .automatic) {
            Picker("Layout", selection: $layout) {
                Label("Grid", systemImage: "square.grid.2x2").tag(LibraryLayout.grid)
                Label("List", systemImage: "list.bullet").tag(LibraryLayout.list)
            }
            .pickerStyle(.segmented)
            .help("Switch between grid and list")
        }
        ToolbarItem(placement: .automatic) {
            Menu {
                Picker("Sort By", selection: $sort) {
                    ForEach(LibrarySort.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .help("Sort books")
        }
        ToolbarItem(placement: .primaryAction) {
            Button { showImporter = true } label: {
                Label("Import PDFs", systemImage: "plus")
            }
            .help("Import PDFs (⌘O)")
        }
    }

    // MARK: Actions

    private func openHit(_ book: Book, _ hit: SearchHit) {
        navigator.request(ReaderTarget(pageIndex: hit.pageIndex, searchText: query, annotationID: hit.annotationID), in: book.id)
        openWindow(id: WindowID.reader, value: book.id)
    }

    private func importBooks(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let section = currentSection
        importCount += 1
        Task {
            let check = await store.findDuplicates(in: urls)
            importCount -= 1
            addBooks(check.new, to: section)
            if !check.duplicates.isEmpty {
                duplicates += check.duplicates
                duplicatesSection = section
            }
        }
    }

    private func showLaunchNotice() {
        guard let notice = launcher.notice else { return }
        launcher.notice = nil
        errorMessages = [notice]
    }

    private func duplicateMessage(_ items: [DuplicateImport]) -> String {
        let lines = items.prefix(5).map { "“\($0.url.lastPathComponent)” is the same file as “\($0.existingTitle)”." }
        return (lines + (items.count > 5 ? ["And \(items.count - 5) more."] : [])).joined(separator: "\n")
    }

    private func addBooks(_ urls: [URL], to section: ShelfSection?) {
        guard !urls.isEmpty else { return }
        importCount += 1
        Task {
            let result = await store.importPDFs(at: urls, into: section)
            importCount -= 1
            if !result.failures.isEmpty { errorMessages = result.failures }
        }
    }

    private func chooseCover(for book: Book) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a cover image for “\(book.title)”"
        panel.prompt = "Use as Cover"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.setCustomCover(for: book, imageURL: url)
        } catch {
            errorMessages = [error.localizedDescription]
        }
    }

    /// Images dropped on a card become its cover; PDFs are imported.
    private func handleDrop(on book: Book, urls: [URL]) -> Bool {
        if let image = urls.first(where: { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }) {
            do {
                try store.setCustomCover(for: book, imageURL: image)
            } catch {
                errorMessages = [error.localizedDescription]
            }
            return true
        }
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        importBooks(pdfs)
        return !pdfs.isEmpty
    }
}
