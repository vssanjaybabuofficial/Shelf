import SwiftData
import SwiftUI

/// Values being edited for a new or existing section.
struct SectionDraft: Identifiable {
    let id = UUID()
    var section: ShelfSection?
    var name: String
    var symbol: String
    var color: PaletteColor

    init(section: ShelfSection? = nil) {
        self.section = section
        name = section?.name ?? ""
        symbol = section?.symbol ?? "folder"
        color = section?.palette ?? .blue
    }
}

struct SectionEditor: View {
    @State var draft: SectionDraft

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.libraryPaths) private var paths

    static let symbols = [
        "folder", "books.vertical", "book", "book.closed", "bookmark", "star",
        "heart", "flame", "lightbulb", "graduationcap", "briefcase", "brain.head.profile",
        "atom", "function", "chart.bar", "dollarsign.circle", "globe", "leaf",
        "music.note", "paintpalette", "theatermasks", "hammer", "cpu", "cross.case",
        "fork.knife", "airplane", "moon.stars", "sparkles", "person.2", "clock",
    ]

    private var trimmedName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.section == nil ? "New Section" : "Edit Section")
                .font(.title2.bold())

            HStack(spacing: 12) {
                Image(systemName: draft.symbol)
                    .font(.title)
                    .foregroundStyle(draft.color.color)
                    .frame(width: 44, height: 44)
                    .background(draft.color.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                TextField("Section name", text: $draft.name)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
                    .onSubmit(save)
            }

            Text("Colour").font(.headline)
            HStack(spacing: 8) {
                ForEach(PaletteColor.allCases) { color in
                    Button { draft.color = color } label: {
                        Circle()
                            .fill(color.color)
                            .frame(width: 22, height: 22)
                            .overlay {
                                if draft.color == color {
                                    Circle().strokeBorder(.primary, lineWidth: 2).padding(-3)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .help(color.rawValue.capitalized)
                }
            }

            Text("Icon").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 10), spacing: 6) {
                ForEach(Self.symbols, id: \.self) { symbol in
                    Button { draft.symbol = symbol } label: {
                        Image(systemName: symbol)
                            .frame(width: 32, height: 32)
                            .background(
                                draft.symbol == symbol ? draft.color.color.opacity(0.25) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(draft.section == nil ? "Create" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 440)
    }

    private func save() {
        guard !trimmedName.isEmpty else { return }
        if let section = draft.section {
            section.name = trimmedName
            section.symbol = draft.symbol
            section.palette = draft.color
            try? context.save()
        } else {
            LibraryStore(context: context, paths: paths)
                .createSection(name: trimmedName, symbol: draft.symbol, color: draft.color)
        }
        dismiss()
    }
}
