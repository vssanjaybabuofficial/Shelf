import AppKit
import PDFKit
import SwiftData
import SwiftUI

enum ReaderLayout: String, CaseIterable, Identifiable {
    case singlePage, twoUp, continuous, twoUpContinuous

    var id: Self { self }

    var label: String {
        switch self {
        case .singlePage: "Book: Single Page"
        case .twoUp: "Book: Two Pages"
        case .continuous: "Continuous Scroll"
        case .twoUpContinuous: "Two Pages, Scrolling"
        }
    }

    /// Book layouts turn pages with a curl animation and sound.
    var turnsPages: Bool { self == .singlePage || self == .twoUp }

    var symbol: String {
        switch self {
        case .continuous: "rectangle.split.1x2"
        case .singlePage: "rectangle.portrait"
        case .twoUpContinuous: "rectangle.split.2x2"
        case .twoUp: "book"
        }
    }

    var displayMode: PDFDisplayMode {
        switch self {
        case .continuous: .singlePageContinuous
        case .singlePage: .singlePage
        case .twoUpContinuous: .twoUpContinuous
        case .twoUp: .twoUp
        }
    }
}

enum InspectorMode: String, CaseIterable, Identifiable {
    case annotation, companion

    var id: Self { self }
}

/// A chapter start from the PDF outline.
struct ChapterStart: Equatable {
    let page: Int
    let title: String
}

struct OutlineItem: Identifiable {
    let id = UUID()
    let title: String
    let destination: PDFDestination?
    let children: [OutlineItem]?

    static func build(from document: PDFDocument?) -> [OutlineItem] {
        guard let root = document?.outlineRoot else { return [] }
        return items(under: root)
    }

    /// Page starts used to find "the current chapter". Top-level entries are used, plus the
    /// second level when the top level is too coarse (for example a few "Part" entries).
    static func chapterStarts(from document: PDFDocument?) -> [ChapterStart] {
        guard let document, let root = document.outlineRoot else { return [] }
        func starts(under node: PDFOutline) -> [ChapterStart] {
            (0..<node.numberOfChildren).compactMap { node.child(at: $0) }.compactMap { child in
                guard let page = child.destination?.page else { return nil }
                let index = document.index(for: page)
                return index == NSNotFound ? nil : ChapterStart(page: index, title: child.label ?? "")
            }
        }
        var result = starts(under: root)
        if result.count < 3 {
            for index in 0..<root.numberOfChildren {
                if let child = root.child(at: index) { result += starts(under: child) }
            }
        }
        var seen = Set<Int>()
        return result.sorted { $0.page < $1.page }.filter { seen.insert($0.page).inserted }
    }

    private static func items(under node: PDFOutline) -> [OutlineItem] {
        (0..<node.numberOfChildren).compactMap { node.child(at: $0) }.map { child in
            let kids = items(under: child)
            return OutlineItem(
                title: child.label ?? "Untitled",
                destination: child.destination,
                children: kids.isEmpty ? nil : kids
            )
        }
    }
}

/// State and behaviour for one open book.
@MainActor
@Observable
final class ReaderModel {
    let book: Book
    @ObservationIgnored let pdfView = ShelfPDFView()
    @ObservationIgnored let document: PDFDocument?
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private var rendered: [UUID: [PDFAnnotation]] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private(set) var didRestore = false

    let pageCount: Int
    let outline: [OutlineItem]
    let chapterStarts: [ChapterStart]
    @ObservationIgnored let companion = CompanionModel()
    var inspectorMode: InspectorMode = .annotation
    var currentPageIndex = 0
    var hasSelection = false
    var selectedAnnotationID: UUID?
    var showInspector = false
    var showGoToPage = false
    var searchText = ""
    var searchResults: [PDFSelection] = []
    var searchIndex = 0
    var searchFocusRequest = 0
    var goHomeRequest = 0
    var sidebarVisibility = NavigationSplitViewVisibility.automatic
    /// Set in focus mode: what was showing before, to bring back afterwards.
    private var layoutBeforeFocus: (sidebar: NavigationSplitViewVisibility, inspector: Bool, toolbar: Bool)?
    @ObservationIgnored private var toolbarObservation: NSKeyValueObservation?
    var isFocusMode: Bool { layoutBeforeFocus != nil }

    var layout: ReaderLayout {
        didSet {
            pdfView.displayMode = layout.displayMode
            UserDefaults.standard.set(layout.rawValue, forKey: "readerLayout")
        }
    }

    var lastColor: HighlightColor {
        didSet { UserDefaults.standard.set(lastColor.rawValue, forKey: "lastHighlightColor") }
    }

    init(book: Book, documentURL: URL, context: ModelContext) {
        self.book = book
        self.context = context
        let document = PDFDocument(url: documentURL)
        self.document = document
        self.pageCount = document?.pageCount ?? 0
        self.outline = OutlineItem.build(from: document)
        self.chapterStarts = OutlineItem.chapterStarts(from: document)
        self.layout = ReaderLayout(rawValue: UserDefaults.standard.string(forKey: "readerLayout") ?? "") ?? .singlePage
        self.lastColor = HighlightColor(rawValue: UserDefaults.standard.string(forKey: "lastHighlightColor") ?? "") ?? .yellow
        configureView()
        companion.reader = self
    }

    private var isBookAlive: Bool { book.modelContext != nil && !book.isDeleted }

    // MARK: Setup

    private func configureView() {
        pdfView.document = document
        pdfView.autoScales = true
        pdfView.displayMode = layout.displayMode
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = .underPageBackgroundColor
        // The curl snapshot draws pages without a shadow; keep the live view identical
        // so there is no jump when the animation hands over to the real page.
        pdfView.pageShadowsEnabled = false
        DispatchQueue.main.async { PageCurlOverlayView.prewarm() }
        pdfView.onAnnotationClick = { [weak self] annotation in
            guard let self, let id = AnnotationMapper.shelfID(of: annotation) else { return }
            self.select(annotationID: id)
        }
        pdfView.menuItemsProvider = { [weak self] hit in
            self?.contextMenuItems(for: hit) ?? []
        }

        pdfView.onEscape = { [weak self] in
            guard let self, self.isFocusMode else { return false }
            self.toggleFocusMode()
            return true
        }

        for annotation in book.annotations { render(annotation) }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .PDFViewPageChanged, object: pdfView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pageDidChange() }
        })
        observers.append(center.addObserver(forName: .PDFViewSelectionChanged, object: pdfView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.selectionDidChange() }
        })
    }

    /// Jump to the saved page and zoom. Called once the view is in a window.
    func restorePosition() {
        guard !didRestore, let document, document.pageCount > 0 else { return }
        didRestore = true
        if let zoom = book.zoom {
            pdfView.fitsPageToWindow = false
            pdfView.autoScales = false
            pdfView.scaleFactor = CGFloat(zoom)
        } else {
            pdfView.applyFit()
        }
        let index = min(max(book.lastPageIndex, 0), document.pageCount - 1)
        if let page = document.page(at: index) { pdfView.go(to: page) }
        currentPageIndex = index
        book.lastOpened = .now
        try? context.save()
    }

    func close() {
        toolbarObservation = nil
        companion.cancel()
        pdfView.finishTurn()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        guard isBookAlive else { return }
        book.zoom = pdfView.fitsPageToWindow ? nil : Double(pdfView.scaleFactor)
        try? context.save()
    }

    private func pageDidChange() {
        guard didRestore, let document, let page = pdfView.currentPage else { return }
        let index = document.index(for: page)
        guard index != NSNotFound else { return }
        currentPageIndex = index
        pdfView.applyFit()
        if isBookAlive {
            book.lastPageIndex = index
            book.lastOpened = .now
        }
    }

    private func selectionDidChange() {
        let text = pdfView.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        hasSelection = !text.isEmpty
    }

    // MARK: Focus mode

    /// Hides everything but the page, or brings back what was there.
    func toggleFocusMode() {
        let window = pdfView.window
        if let before = layoutBeforeFocus {
            layoutBeforeFocus = nil
            sidebarVisibility = before.sidebar
            showInspector = before.inspector
            toolbarObservation = nil
            window?.toolbar?.isVisible = before.toolbar
        } else {
            layoutBeforeFocus = (sidebarVisibility, showInspector, window?.toolbar?.isVisible ?? true)
            sidebarVisibility = .detailOnly
            showInspector = false
            // SwiftUI's toolbarVisibility has no effect on this window, and SwiftUI shows the
            // toolbar again whenever its items change (every page turn), so keep it hidden.
            toolbarObservation = window?.observe(\.toolbar?.isVisible, options: [.initial, .new]) { window, _ in
                MainActor.assumeIsolated {
                    if window.toolbar?.isVisible == true { window.toolbar?.isVisible = false }
                }
            }
            // Takes the keyboard from the hidden search field, so Esc and the arrows work.
            pdfView.window?.makeFirstResponder(pdfView)
        }
    }

    /// For commands that need the toolbar.
    func leaveFocusMode() {
        if isFocusMode { toggleFocusMode() }
    }

    // MARK: Navigation

    func go(toPage index: Int) {
        guard let page = document?.page(at: index) else { return }
        pdfView.turnPage { pdfView.go(to: page) }
    }

    func go(to destination: PDFDestination?) {
        guard let destination else { return }
        pdfView.turnPage { pdfView.go(to: destination) }
    }

    func nextPage() { pdfView.turnForward() }
    func previousPage() { pdfView.turnBackward() }

    func zoomIn() {
        pdfView.fitsPageToWindow = false
        pdfView.autoScales = false
        pdfView.zoomIn(nil)
    }

    func zoomOut() {
        pdfView.fitsPageToWindow = false
        pdfView.autoScales = false
        pdfView.zoomOut(nil)
    }

    /// Book layouts: whole page in the window. Scroll layouts: fit the width.
    func zoomToFit() { pdfView.fitsPageToWindow = true }

    // MARK: Search

    func performSearch() {
        guard let document else { return }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { clearSearch(); return }
        showSearchResults(document.findString(query, withOptions: [.caseInsensitive, .diacriticInsensitive]))
    }

    func clearSearch() {
        searchResults = []
        searchIndex = 0
        pdfView.highlightedSelections = nil
    }

    func nextResult() {
        guard !searchResults.isEmpty else { return }
        searchIndex = (searchIndex + 1) % searchResults.count
        showSearchResult()
    }

    func previousResult() {
        guard !searchResults.isEmpty else { return }
        searchIndex = (searchIndex - 1 + searchResults.count) % searchResults.count
        showSearchResult()
    }

    /// Goes to a library search result. A highlight or note is selected; page text is marked.
    func show(_ target: ReaderTarget) {
        guard let page = document?.page(at: target.pageIndex) else { return }
        pdfView.finishTurn()
        if let id = target.annotationID, let annotation = book.annotations.first(where: { $0.id == id }) {
            reveal(annotation)
            return
        }
        let text = page.string ?? ""
        let matches = SearchQuery(target.searchText).ranges(in: text).compactMap { page.selection(for: NSRange($0, in: text)) }
        pdfView.go(to: page)
        guard !matches.isEmpty else { return }
        searchText = target.searchText
        showSearchResults(matches)
    }

    private func showSearchResults(_ results: [PDFSelection]) {
        for result in results { result.color = NSColor.systemOrange.withAlphaComponent(0.5) }
        searchResults = results
        pdfView.highlightedSelections = results
        searchIndex = 0
        showSearchResult()
    }

    private func showSearchResult() {
        guard searchResults.indices.contains(searchIndex) else { return }
        pdfView.finishTurn()
        let selection = searchResults[searchIndex]
        pdfView.setCurrentSelection(selection, animate: true)
        pdfView.go(to: selection)
    }

    // MARK: Annotations

    var sortedAnnotations: [BookAnnotation] {
        book.annotations.sorted { ($0.pageIndex, -$0.topY) < ($1.pageIndex, -$1.topY) }
    }

    var selectedAnnotation: BookAnnotation? {
        guard let selectedAnnotationID else { return nil }
        return book.annotations.first { $0.id == selectedAnnotationID }
    }

    /// Turns the current text selection into stored annotations (one per page).
    func addMarkup(_ kind: MarkupKind, color: HighlightColor? = nil, openNote: Bool = false) {
        guard let document, let selection = pdfView.currentSelection else { return }
        let created = addMarkup(captures: AnnotationMapper.capture(selection, in: document), kind: kind, color: color)
        guard !created.isEmpty else { return }
        pdfView.clearSelection()
        hasSelection = false
        if openNote, let first = created.first { select(annotationID: first.id) }
    }

    /// Stores annotations for already-captured text (one per page). The note, if any,
    /// goes on the first one.
    @discardableResult
    func addMarkup(captures: [CapturedMarkup], kind: MarkupKind, color: HighlightColor? = nil, note: String? = nil) -> [BookAnnotation] {
        guard !captures.isEmpty, isBookAlive else { return [] }
        let color = color ?? lastColor
        lastColor = color

        var created: [BookAnnotation] = []
        for capture in captures {
            let annotation = BookAnnotation(
                kind: kind,
                color: color,
                pageIndex: capture.pageIndex,
                rects: capture.rects,
                quotedText: capture.text
            )
            if created.isEmpty, let note, !note.isEmpty { annotation.note = note }
            context.insert(annotation)
            annotation.book = book
            render(annotation)
            created.append(annotation)
        }
        try? context.save()
        return created
    }

    func select(annotationID: UUID) {
        selectedAnnotationID = annotationID
        inspectorMode = .annotation
        showInspector = true
    }

    // MARK: Companion

    func showCompanion() {
        guard CompanionAvailability.isSupportedOS else { return }
        inspectorMode = .companion
        showInspector = true
        companion.refreshAvailability()
    }

    func toggleCompanion() {
        if showInspector && inspectorMode == .companion {
            showInspector = false
        } else {
            showCompanion()
        }
    }

    /// Opens the companion and runs an action on it.
    func askCompanion(_ action: CompanionAction) {
        showCompanion()
        companion.run(action)
    }

    func reveal(_ annotation: BookAnnotation) {
        if let page = document?.page(at: annotation.pageIndex) {
            pdfView.turnPage {
                if let rect = annotation.rects.first {
                    pdfView.go(to: rect.insetBy(dx: 0, dy: -60), on: page)
                } else {
                    pdfView.go(to: page)
                }
            }
        }
        select(annotationID: annotation.id)
    }

    /// Redraws an annotation after its kind, colour or note changed.
    func refresh(_ annotation: BookAnnotation) {
        render(annotation)
        try? context.save()
    }

    func delete(_ annotation: BookAnnotation) {
        if selectedAnnotationID == annotation.id { selectedAnnotationID = nil }
        removeRendered(annotation.id)
        context.delete(annotation)
        try? context.save()
    }

    private func render(_ annotation: BookAnnotation) {
        removeRendered(annotation.id)
        guard let page = document?.page(at: annotation.pageIndex) else { return }
        let drawn = AnnotationMapper.pdfAnnotations(
            kind: annotation.kind,
            color: annotation.color,
            rects: annotation.rects,
            id: annotation.id,
            note: annotation.note
        )
        for item in drawn { page.addAnnotation(item) }
        rendered[annotation.id] = drawn
    }

    private func removeRendered(_ id: UUID) {
        for item in rendered[id] ?? [] { item.page?.removeAnnotation(item) }
        rendered[id] = nil
    }

    private func contextMenuItems(for hit: PDFAnnotation?) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if hasSelection {
            let highlight = NSMenuItem(title: "Highlight", action: nil, keyEquivalent: "")
            highlight.image = NSImage(systemSymbolName: "highlighter", accessibilityDescription: nil)
            let submenu = NSMenu()
            for color in HighlightColor.allCases {
                submenu.addItem(ClosureMenuItem(color.label, image: color.swatch) { [weak self] in
                    self?.addMarkup(.highlight, color: color)
                })
            }
            highlight.submenu = submenu
            items.append(highlight)
            items.append(ClosureMenuItem("Underline", image: NSImage(systemSymbolName: "underline", accessibilityDescription: nil)) { [weak self] in
                self?.addMarkup(.underline)
            })
            items.append(ClosureMenuItem("Strikethrough", image: NSImage(systemSymbolName: "strikethrough", accessibilityDescription: nil)) { [weak self] in
                self?.addMarkup(.strikeOut)
            })
            items.append(ClosureMenuItem("Highlight and Add Note", image: NSImage(systemSymbolName: "note.text.badge.plus", accessibilityDescription: nil)) { [weak self] in
                self?.addMarkup(.highlight, openNote: true)
            })
            if CompanionAvailability.isSupportedOS {
                items.append(.separator())
                items.append(ClosureMenuItem("Explain with Companion", image: NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)) { [weak self] in
                    self?.askCompanion(.explain)
                })
                items.append(ClosureMenuItem("Define with Companion", image: NSImage(systemSymbolName: "character.book.closed", accessibilityDescription: nil)) { [weak self] in
                    self?.askCompanion(.define)
                })
            }
        }
        if let hit, let id = AnnotationMapper.shelfID(of: hit),
           let annotation = book.annotations.first(where: { $0.id == id }) {
            items.append(ClosureMenuItem("Edit Annotation…") { [weak self] in self?.select(annotationID: id) })
            items.append(ClosureMenuItem("Delete Annotation") { [weak self] in self?.delete(annotation) })
        }
        return items
    }

    // MARK: Bookmarks

    var sortedBookmarks: [Bookmark] {
        book.bookmarks.sorted { $0.pageIndex < $1.pageIndex }
    }

    var isCurrentPageBookmarked: Bool {
        book.bookmarks.contains { $0.pageIndex == currentPageIndex }
    }

    func toggleBookmark() {
        if let existing = book.bookmarks.first(where: { $0.pageIndex == currentPageIndex }) {
            context.delete(existing)
        } else {
            let bookmark = Bookmark(pageIndex: currentPageIndex)
            context.insert(bookmark)
            bookmark.book = book
        }
        try? context.save()
    }

    func delete(_ bookmark: Bookmark) {
        context.delete(bookmark)
        try? context.save()
    }

    func save() { try? context.save() }
}
