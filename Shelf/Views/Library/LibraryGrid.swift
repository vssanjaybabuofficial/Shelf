import SwiftUI

struct LibraryGrid: View {
    let books: [Book]
    let actions: BookActions

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 28, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 32) {
                ForEach(books) { book in
                    BookCard(book: book, actions: actions)
                }
            }
            .padding(28)
        }
    }
}

struct BookCard: View {
    let book: Book
    let actions: BookActions

    @State private var isDropTargeted = false
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImageView(book: book)
                .shadow(color: .black.opacity(isHovering ? 0.35 : 0.2), radius: isHovering ? 8 : 4, y: 3)
                .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 220, alignment: .bottom)
                .overlay {
                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.accentColor, lineWidth: 3)
                    }
                }
                .scaleEffect(isHovering ? 1.02 : 1)
                .animation(.easeOut(duration: 0.15), value: isHovering)
                .dropDestination(for: URL.self) { urls, _ in
                    actions.handleDrop(book, urls)
                } isTargeted: { isDropTargeted = $0 }

            Text(book.title)
                .font(.headline)
                .lineLimit(2)
                .help(book.title)
            if let author = book.author {
                Text(author)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ProgressRow(book: book)
            if !book.sections.isEmpty {
                HStack(spacing: 4) {
                    ForEach(book.sections.sorted { $0.sortOrder < $1.sortOrder }) { section in
                        Circle()
                            .fill(section.palette.color)
                            .frame(width: 7, height: 7)
                            .help(section.name)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture(count: 2) { actions.open(book) }
        .draggable(book.id.uuidString) {
            CoverImageView(book: book).frame(width: 60, height: 90)
        }
        .contextMenu { BookMenu(book: book, actions: actions) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Open") { actions.open(book) }
    }
}

struct ProgressRow: View {
    let book: Book

    var body: some View {
        if book.lastOpened == nil {
            Text("New")
                .font(.caption2.bold())
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.18), in: Capsule())
                .foregroundStyle(Color.accentColor)
        } else {
            HStack(spacing: 6) {
                ProgressView(value: book.progress)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                Text(book.progress, format: .percent.precision(.fractionLength(0)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

/// Context menu shared by the grid, the list and the info sheet.
struct BookMenu: View {
    let book: Book
    let actions: BookActions

    var body: some View {
        Button("Open") { actions.open(book) }
        Menu("Sections") {
            ForEach(actions.sections) { section in
                Toggle(section.name, isOn: Binding(
                    get: { book.sections.contains { $0.id == section.id } },
                    set: { actions.setMembership(book, section, $0) }
                ))
            }
            if !actions.sections.isEmpty { Divider() }
            Button("New Section…") { actions.newSection() }
        }
        Divider()
        Button("Change Cover…") { actions.chooseCover(book) }
        Button("Use First Page as Cover") { actions.resetCover(book) }
            .disabled(!book.hasCustomCover)
        Button("Get Info…") { actions.showInfo(book) }
        Button("Export Highlights…") { actions.exportHighlights(book) }
            .disabled(book.annotations.isEmpty)
        Divider()
        Button("Remove from Library…", role: .destructive) { actions.delete(book) }
    }
}
