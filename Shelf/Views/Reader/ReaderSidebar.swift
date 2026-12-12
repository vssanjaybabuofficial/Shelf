import SwiftUI

enum ReaderSidebarTab: String, CaseIterable, Identifiable {
    case thumbnails, contents, highlights, bookmarks

    var id: Self { self }

    var label: String {
        switch self {
        case .thumbnails: "Pages"
        case .contents: "Contents"
        case .highlights: "Highlights"
        case .bookmarks: "Bookmarks"
        }
    }

    var symbol: String {
        switch self {
        case .thumbnails: "doc.on.doc"
        case .contents: "list.bullet.indent"
        case .highlights: "highlighter"
        case .bookmarks: "bookmark"
        }
    }
}

struct ReaderSidebar: View {
    let model: ReaderModel
    @AppStorage("readerSidebarTab") private var tab: ReaderSidebarTab = .thumbnails

    var body: some View {
        VStack(spacing: 0) {
            Picker("Sidebar", selection: $tab) {
                ForEach(ReaderSidebarTab.allCases) { tab in
                    Image(systemName: tab.symbol)
                        .help(tab.label)
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            Divider()

            switch tab {
            case .thumbnails:
                PDFThumbnailsView(pdfView: model.pdfView)
            case .contents:
                OutlineList(model: model)
            case .highlights:
                HighlightsList(model: model)
            case .bookmarks:
                BookmarksList(model: model)
            }
        }
    }
}

private struct OutlineList: View {
    let model: ReaderModel

    var body: some View {
        if model.outline.isEmpty {
            ContentUnavailableView(
                "No Table of Contents",
                systemImage: "list.bullet.indent",
                description: Text("This PDF doesn't include an outline.")
            )
        } else {
            List(model.outline, children: \.children) { item in
                Text(item.title)
                    .lineLimit(2)
                    .contentShape(Rectangle())
                    .onTapGesture { model.go(to: item.destination) }
            }
        }
    }
}

private struct HighlightsList: View {
    let model: ReaderModel

    var body: some View {
        let items = model.sortedAnnotations
        if items.isEmpty {
            ContentUnavailableView(
                "No Highlights",
                systemImage: "highlighter",
                description: Text("Select text, then choose Highlight, Underline or Strikethrough.")
            )
        } else {
            List(items) { annotation in
                HighlightRow(annotation: annotation, isSelected: model.selectedAnnotationID == annotation.id)
                    .contentShape(Rectangle())
                    .onTapGesture { model.reveal(annotation) }
                    .contextMenu {
                        Button("Edit…") { model.reveal(annotation) }
                        Button("Copy Text") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(annotation.quotedText, forType: .string)
                        }
                        Divider()
                        Button("Delete", role: .destructive) { model.delete(annotation) }
                    }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    HighlightExporter.presentExport(for: model.book)
                } label: {
                    Label("Export as Markdown…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
        }
    }
}

private struct HighlightRow: View {
    let annotation: BookAnnotation
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(annotation.color.color)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: annotation.kind.symbol)
                    Text("Page \(annotation.pageIndex + 1)")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(annotation.quotedText.isEmpty ? "(no text)" : annotation.quotedText)
                    .font(.callout)
                    .lineLimit(4)
                    .strikethrough(annotation.kind == .strikeOut)
                    .underline(annotation.kind == .underline)
                if let note = annotation.note, !note.isEmpty {
                    Label(note, systemImage: "note.text")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background(isSelected ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct BookmarksList: View {
    let model: ReaderModel
    @State private var renaming: Bookmark?
    @State private var newLabel = ""

    var body: some View {
        let bookmarks = model.sortedBookmarks
        Group {
            if bookmarks.isEmpty {
                ContentUnavailableView(
                    "No Bookmarks",
                    systemImage: "bookmark",
                    description: Text("Press ⌘D to bookmark the current page.")
                )
            } else {
                List(bookmarks) { bookmark in
                    HStack {
                        Image(systemName: "bookmark.fill").foregroundStyle(.red)
                        VStack(alignment: .leading) {
                            Text(bookmark.label?.isEmpty == false ? bookmark.label! : "Page \(bookmark.pageIndex + 1)")
                            if bookmark.label?.isEmpty == false {
                                Text("Page \(bookmark.pageIndex + 1)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { model.go(toPage: bookmark.pageIndex) }
                    .contextMenu {
                        Button("Rename…") {
                            newLabel = bookmark.label ?? ""
                            renaming = bookmark
                        }
                        Button("Delete", role: .destructive) { model.delete(bookmark) }
                    }
                }
            }
        }
        .alert(
            "Rename Bookmark",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
        ) {
            TextField("Label", text: $newLabel)
            Button("Save") {
                renaming?.label = newLabel.trimmingCharacters(in: .whitespaces).isEmpty ? nil : newLabel
                model.save()
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }
}
