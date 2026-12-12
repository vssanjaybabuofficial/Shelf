import SwiftData
import SwiftUI

struct BookInfoSheet: View {
    @Bindable var book: Book
    let actions: BookActions

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 8) {
                    CoverImageView(book: book)
                        .frame(width: 150, height: 220)
                        .shadow(radius: 4, y: 2)
                        .overlay {
                            if isDropTargeted {
                                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
                            }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            actions.handleDrop(book, urls)
                        } isTargeted: { isDropTargeted = $0 }
                    Button("Change Cover…") { actions.chooseCover(book) }
                    Button("Use First Page") { actions.resetCover(book) }
                        .disabled(!book.hasCustomCover)
                    Text("Tip: drop an image on the cover")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Form {
                    TextField("Title", text: $book.title)
                    TextField("Author", text: Binding(
                        get: { book.author ?? "" },
                        set: { book.author = $0.isEmpty ? nil : $0 }
                    ))
                    LabeledContent("Pages", value: "\(book.pageCount)")
                    LabeledContent("Added", value: book.dateAdded.formatted(date: .abbreviated, time: .shortened))
                    if let opened = book.lastOpened {
                        LabeledContent("Last opened", value: opened.formatted(.relative(presentation: .named)))
                    }
                    LabeledContent("Annotations", value: "\(book.annotations.count)")
                    LabeledContent("Bookmarks", value: "\(book.bookmarks.count)")
                }
                .formStyle(.columns)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Sections").font(.headline)
                if actions.sections.isEmpty {
                    Text("No sections yet.").foregroundStyle(.secondary)
                } else {
                    FlowingToggles(book: book, actions: actions)
                }
            }

            HStack {
                Button("Remove from Library…", role: .destructive) {
                    dismiss()
                    actions.delete(book)
                }
                Spacer()
                Button("Open Book") {
                    dismiss()
                    actions.open(book)
                }
                Button("Done") {
                    try? context.save()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}

/// Section membership checkboxes, wrapped into rows.
private struct FlowingToggles: View {
    let book: Book
    let actions: BookActions

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading) {
            ForEach(actions.sections) { section in
                Toggle(isOn: Binding(
                    get: { book.sections.contains { $0.id == section.id } },
                    set: { actions.setMembership(book, section, $0) }
                )) {
                    Label(section.name, systemImage: section.symbol)
                        .foregroundStyle(section.palette.color)
                }
                .toggleStyle(.checkbox)
            }
        }
    }
}
