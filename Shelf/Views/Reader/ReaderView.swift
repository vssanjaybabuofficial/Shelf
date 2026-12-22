import SwiftData
import SwiftUI

/// Looks up the book for a reader window.
struct ReaderWindow: View {
    @Query private var books: [Book]

    init(bookID: UUID?) {
        let id = bookID ?? UUID()
        _books = Query(filter: #Predicate<Book> { $0.id == id })
    }

    var body: some View {
        if let book = books.first {
            ReaderContainer(book: book)
        } else {
            ContentUnavailableView(
                "Book Not Found",
                systemImage: "book.closed",
                description: Text("This book may have been removed from your library.")
            )
            .frame(minWidth: 400, minHeight: 300)
        }
    }
}

private struct ReaderContainer: View {
    let book: Book

    @Environment(\.modelContext) private var context
    @Environment(\.libraryPaths) private var paths
    @State private var model: ReaderModel?

    var body: some View {
        Group {
            if let model {
                ReaderView(model: model)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            if model == nil {
                model = ReaderModel(book: book, documentURL: paths.bookURL(for: book.fileName), context: context)
            }
        }
    }
}

struct ReaderView: View {
    @Bindable var model: ReaderModel
    @FocusState private var searchFocused: Bool
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(ReaderNavigator.self) private var navigator
    @AppStorage(ReaderPreferences.themeKey) private var theme: ReadingTheme = .original

    var body: some View {
        NavigationSplitView(columnVisibility: $model.sidebarVisibility) {
            ReaderSidebar(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 380)
        } detail: {
            Group {
                if model.document != nil {
                    PDFKitView(pdfView: model.pdfView)
                } else {
                    ContentUnavailableView(
                        "Can't Open This PDF",
                        systemImage: "exclamationmark.triangle",
                        description: Text("The file may be missing or damaged.")
                    )
                }
            }
            .inspector(isPresented: $model.showInspector) {
                ReaderInspector(model: model)
                    .inspectorColumnWidth(min: 260, ideal: 320, max: 460)
            }
        }
        .navigationTitle(model.book.title)
        .navigationSubtitle(model.pageCount > 0 ? "Page \(model.currentPageIndex + 1) of \(model.pageCount)" : "")
        .toolbar { ReaderToolbar(model: model, goHome: goHome) }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Find in Book")
        .searchFocused($searchFocused)
        .onSubmit(of: .search) { model.performSearch() }
        .onChange(of: model.searchText) { _, text in
            if text.isEmpty { model.clearSearch() }
        }
        .onChange(of: model.searchFocusRequest) {
            model.leaveFocusMode()
            // The field is back in the window on the next update.
            Task { searchFocused = true }
        }
        .onChange(of: theme, initial: true) { model.pdfView.theme = theme }
        .focusedSceneValue(\.readerModel, model)
        .task {
            // Let PDFView lay out before jumping to the saved page.
            try? await Task.sleep(for: .milliseconds(150))
            model.restorePosition()
            showRequestedTarget()
        }
        .onChange(of: navigator.targets[model.book.id]) { showRequestedTarget() }
        .onDisappear { model.close() }
        .onChange(of: model.goHomeRequest) { goHome() }
    }

    /// Follows a library search result. Before the saved position is restored the request waits.
    private func showRequestedTarget() {
        guard model.didRestore, let target = navigator.take(for: model.book.id) else { return }
        model.show(target)
    }

    /// Back to the library. The reading position is saved, so reopening resumes here.
    private func goHome() {
        model.close()
        openWindow(id: WindowID.library)
        dismissWindow()
    }
}

/// The trailing inspector: annotation editor, and on macOS 26+ the reading companion.
private struct ReaderInspector: View {
    @Bindable var model: ReaderModel

    var body: some View {
        if CompanionAvailability.isSupportedOS {
            VStack(spacing: 0) {
                Picker("Inspector", selection: $model.inspectorMode) {
                    Label("Annotation", systemImage: "highlighter").tag(InspectorMode.annotation)
                    Label("Companion", systemImage: "sparkles").tag(InspectorMode.companion)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(8)
                Divider()
                switch model.inspectorMode {
                case .annotation:
                    AnnotationInspector(model: model)
                case .companion:
                    CompanionPanel(reader: model)
                }
            }
        } else {
            AnnotationInspector(model: model)
        }
    }
}

private struct ReaderToolbar: ToolbarContent {
    @Bindable var model: ReaderModel
    let goHome: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button(action: goHome) {
                Label("Library", systemImage: "house")
            }
            .help("Back to Library (⇧⌘L)")

            Button { model.previousPage() } label: {
                Label("Previous Page", systemImage: "chevron.up")
            }
            .help("Previous page (⌘[)")
            .disabled(model.currentPageIndex == 0)

            Button { model.nextPage() } label: {
                Label("Next Page", systemImage: "chevron.down")
            }
            .help("Next page (⌘])")
            .disabled(model.currentPageIndex >= model.pageCount - 1)

            Button { model.showGoToPage = true } label: {
                Label("Go to Page", systemImage: "number")
            }
            .help("Go to page (⌥⌘G)")
            .popover(isPresented: $model.showGoToPage, arrowEdge: .bottom) {
                GoToPageView(model: model)
            }
        }

        if !model.searchResults.isEmpty {
            ToolbarItem(placement: .automatic) {
                HStack(spacing: 4) {
                    Text("\(model.searchIndex + 1) of \(model.searchResults.count)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    ControlGroup {
                        Button { model.previousResult() } label: { Image(systemName: "chevron.left") }
                            .help("Previous match (⇧⌘G)")
                        Button { model.nextResult() } label: { Image(systemName: "chevron.right") }
                            .help("Next match (⌘G)")
                    }
                }
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                ForEach(HighlightColor.allCases) { color in
                    Button { model.addMarkup(.highlight, color: color) } label: {
                        Label { Text(color.label) } icon: { Image(nsImage: color.swatch) }
                    }
                }
            } label: {
                Label("Highlight", systemImage: "highlighter")
            } primaryAction: {
                model.addMarkup(.highlight)
            }
            .disabled(!model.hasSelection)
            .help("Highlight selection in \(model.lastColor.label.lowercased()) (⇧⌘H) — hold for colours")

            Button { model.addMarkup(.underline) } label: {
                Label("Underline", systemImage: "underline")
            }
            .disabled(!model.hasSelection)
            .help("Underline selection (⇧⌘U)")

            Button { model.addMarkup(.strikeOut) } label: {
                Label("Strikethrough", systemImage: "strikethrough")
            }
            .disabled(!model.hasSelection)
            .help("Strike through selection (⇧⌘X)")

            Button { model.addMarkup(.highlight, openNote: true) } label: {
                Label("Add Note", systemImage: "note.text.badge.plus")
            }
            .disabled(!model.hasSelection)
            .help("Highlight and add a note (⇧⌘N)")

            Button { model.toggleBookmark() } label: {
                Label("Bookmark", systemImage: model.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
            }
            .help(model.isCurrentPageBookmarked ? "Remove bookmark (⌘D)" : "Bookmark this page (⌘D)")

            Menu {
                Picker("Layout", selection: $model.layout) {
                    ForEach(ReaderLayout.allCases) { layout in
                        Label(layout.label, systemImage: layout.symbol).tag(layout)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                ReadingThemePicker()
                    .pickerStyle(.inline)
                Button("Focus Mode") { model.toggleFocusMode() }
                Divider()
                PageTurnToggles()
                Divider()
                Button("Zoom In") { model.zoomIn() }
                Button("Zoom Out") { model.zoomOut() }
                Button("Fit to Window") { model.zoomToFit() }
            } label: {
                Label("View Options", systemImage: "doc.viewfinder")
            }
            .help("Page layout, theme and zoom")

            if CompanionAvailability.isSupportedOS {
                Button { model.toggleCompanion() } label: {
                    Label("Reading Companion", systemImage: "sparkles")
                }
                .help("Reading companion: explain, summarize and ask, privately on this Mac (⇧⌘A)")
            }

            Button {
                if model.showInspector && model.inspectorMode == .companion {
                    model.inspectorMode = .annotation
                } else {
                    model.showInspector.toggle()
                }
            } label: {
                Label("Annotation Inspector", systemImage: "sidebar.trailing")
            }
            .help("Show or hide the annotation inspector")
        }
    }
}

private struct GoToPageView: View {
    let model: ReaderModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text("Page")
            TextField("", text: $text)
                .frame(width: 60)
                .focused($focused)
                .onSubmit(go)
            Text("of \(model.pageCount)")
            Button("Go", action: go)
                .keyboardShortcut(.defaultAction)
        }
        .padding(12)
        .onAppear {
            text = "\(model.currentPageIndex + 1)"
            focused = true
        }
    }

    private func go() {
        guard let number = Int(text.trimmingCharacters(in: .whitespaces)),
              (1...max(model.pageCount, 1)).contains(number) else { return }
        model.go(toPage: number - 1)
        model.showGoToPage = false
    }
}

/// Used in View Options and Settings. Applies to every open book.
struct ReadingThemePicker: View {
    @AppStorage(ReaderPreferences.themeKey) private var theme: ReadingTheme = .original

    var body: some View {
        Picker("Theme", selection: $theme) {
            ForEach(ReadingTheme.allCases) { theme in
                Label(theme.label, systemImage: theme.symbol).tag(theme)
            }
        }
    }
}

/// Quick switches for the page-turn effect, mirrored in Settings.
private struct PageTurnToggles: View {
    @AppStorage(ReaderPreferences.animationKey) private var animates = true
    @AppStorage(ReaderPreferences.soundKey) private var playsSound = true

    var body: some View {
        Toggle("Page Turn Animation", isOn: $animates)
        Toggle("Page Turn Sound", isOn: $playsSound)
    }
}
