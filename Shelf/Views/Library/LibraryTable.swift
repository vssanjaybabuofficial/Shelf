import SwiftUI

struct LibraryTable: View {
    let books: [Book]
    let actions: BookActions

    @State private var selection = Set<Book.ID>()

    var body: some View {
        Table(books, selection: $selection) {
            TableColumn("") { book in
                CoverImageView(book: book, cornerRadius: 2)
                    .frame(width: 26, height: 36)
                    .draggable(book.id.uuidString)
            }
            .width(34)
            TableColumn("Title") { book in
                Text(book.title).lineLimit(1)
            }
            TableColumn("Author") { book in
                Text(book.author ?? "—").foregroundStyle(.secondary)
            }
            TableColumn("Progress") { book in
                ProgressRow(book: book)
            }
            .width(min: 90, ideal: 120)
            TableColumn("Sections") { book in
                Text(book.sections.sorted { $0.sortOrder < $1.sortOrder }.map(\.name).joined(separator: ", "))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            TableColumn("Pages") { book in
                Text("\(book.pageCount)").monospacedDigit()
            }
            .width(50)
            TableColumn("Added") { book in
                Text(book.dateAdded, format: .dateTime.day().month(.abbreviated).year())
            }
            .width(min: 90, ideal: 100)
        }
        .contextMenu(forSelectionType: Book.ID.self) { ids in
            if let id = ids.first, let book = books.first(where: { $0.id == id }) {
                BookMenu(book: book, actions: actions)
            }
        } primaryAction: { ids in
            for id in ids {
                if let book = books.first(where: { $0.id == id }) { actions.open(book) }
            }
        }
    }
}
