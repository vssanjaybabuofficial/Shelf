import SwiftData
import SwiftUI

struct LibrarySidebar: View {
    @Binding var selection: SidebarSelection?
    let sections: [ShelfSection]
    let books: [Book]
    @Binding var sectionDraft: SectionDraft?

    @Environment(\.modelContext) private var context
    @Environment(\.libraryPaths) private var paths
    @State private var sectionToDelete: ShelfSection?
    @State private var dropTargetID: UUID?

    private var store: LibraryStore { LibraryStore(context: context, paths: paths) }

    var body: some View {
        List(selection: $selection) {
            Section("Library") {
                Label("All Books", systemImage: "books.vertical")
                    .badge(books.count)
                    .tag(SidebarSelection.all)
                Label("Recently Read", systemImage: "clock")
                    .tag(SidebarSelection.recent)
                Label("Unsorted", systemImage: "tray")
                    .badge(books.filter { $0.sections.isEmpty }.count)
                    .tag(SidebarSelection.unsorted)
            }

            Section("Sections") {
                ForEach(sections) { section in
                    sectionRow(section)
                }
                .onMove(perform: move)

                if sections.isEmpty {
                    Text("Create sections to group your books — a book can live in as many as you like.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { sectionDraft = SectionDraft() } label: {
                    Label("New Section", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .padding(10)
        }
        .confirmationDialog(
            "Delete the section “\(sectionToDelete?.name ?? "")”?",
            isPresented: Binding(get: { sectionToDelete != nil }, set: { if !$0 { sectionToDelete = nil } }),
            presenting: sectionToDelete
        ) { section in
            Button("Delete Section", role: .destructive) {
                if selection == .section(section.id) { selection = .all }
                store.delete(section)
            }
        } message: { _ in
            Text("The books stay in your library.")
        }
    }

    private func sectionRow(_ section: ShelfSection) -> some View {
        Label {
            Text(section.name)
        } icon: {
            Image(systemName: section.symbol)
                .foregroundStyle(section.palette.color)
        }
        .badge(section.books.count)
        .tag(SidebarSelection.section(section.id))
        .listRowBackground(
            dropTargetID == section.id
                ? RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.25))
                : nil
        )
        .dropDestination(for: String.self) { items, _ in
            addBooks(withIDs: items, to: section)
        } isTargeted: { targeted in
            dropTargetID = targeted ? section.id : (dropTargetID == section.id ? nil : dropTargetID)
        }
        .contextMenu {
            Button("Edit Section…") { sectionDraft = SectionDraft(section: section) }
            Divider()
            Button("Delete Section…", role: .destructive) { sectionToDelete = section }
        }
    }

    private func addBooks(withIDs ids: [String], to section: ShelfSection) -> Bool {
        let uuids = Set(ids.compactMap(UUID.init(uuidString:)))
        let matches = books.filter { uuids.contains($0.id) }
        for book in matches { store.setMembership(of: book, in: section, isMember: true) }
        return !matches.isEmpty
    }

    private func move(from source: IndexSet, to destination: Int) {
        var reordered = sections
        reordered.move(fromOffsets: source, toOffset: destination)
        store.reorder(reordered)
    }
}
