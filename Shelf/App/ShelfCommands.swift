import SwiftUI

extension FocusedValues {
    @Entry var readerModel: ReaderModel?
    @Entry var showImporter: Binding<Bool>?
}

struct ShelfCommands: Commands {
    @FocusedValue(\.readerModel) private var reader
    @FocusedValue(\.showImporter) private var showImporter
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Import PDFs…") { showImporter?.wrappedValue = true }
                .keyboardShortcut("o")
                .disabled(showImporter == nil)
            Button(reader == nil ? "Show Library" : "Back to Library") {
                if let reader {
                    reader.goHomeRequest += 1
                } else {
                    openWindow(id: WindowID.library)
                }
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .textEditing) {
            Button("Find in Book…") { reader?.searchFocusRequest += 1 }
                .keyboardShortcut("f")
                .disabled(reader == nil)
            Button("Find Next") { reader?.nextResult() }
                .keyboardShortcut("g")
                .disabled(reader == nil)
            Button("Find Previous") { reader?.previousResult() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(reader == nil)
        }

        CommandGroup(after: .sidebar) {
            Divider()
            Button("Zoom In") { reader?.zoomIn() }
                .keyboardShortcut("=")
                .disabled(reader == nil)
            Button("Zoom Out") { reader?.zoomOut() }
                .keyboardShortcut("-")
                .disabled(reader == nil)
            Button("Fit to Window") { reader?.zoomToFit() }
                .keyboardShortcut("0")
                .disabled(reader == nil)
        }

        CommandMenu("Annotate") {
            Button("Highlight") { reader?.addMarkup(.highlight) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(reader == nil)
            Button("Underline") { reader?.addMarkup(.underline) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(reader == nil)
            Button("Strikethrough") { reader?.addMarkup(.strikeOut) }
                .keyboardShortcut("x", modifiers: [.command, .shift])
                .disabled(reader == nil)
            Button("Highlight and Add Note") { reader?.addMarkup(.highlight, openNote: true) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(reader == nil)
            Divider()
            Button("Toggle Bookmark") { reader?.toggleBookmark() }
                .keyboardShortcut("d")
                .disabled(reader == nil)
            Divider()
            Button("Export Highlights…") {
                if let reader { HighlightExporter.presentExport(for: reader.book) }
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(reader == nil)
        }

        CommandMenu("Go") {
            Button("Previous Page") { reader?.previousPage() }
                .keyboardShortcut("[")
                .disabled(reader == nil)
            Button("Next Page") { reader?.nextPage() }
                .keyboardShortcut("]")
                .disabled(reader == nil)
            Button("Go to Page…") { reader?.showGoToPage = true }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(reader == nil)
        }
    }
}
