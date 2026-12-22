import SwiftUI

extension FocusedValues {
    @Entry var readerModel: ReaderModel?
    @Entry var showImporter: Binding<Bool>?
}

struct ShelfCommands: Commands {
    let launcher: LibraryLauncher

    @FocusedValue(\.readerModel) private var reader
    @FocusedValue(\.showImporter) private var showImporter
    @Environment(\.openWindow) private var openWindow

    private var companionEnabled: Bool {
        reader != nil && CompanionAvailability.isSupportedOS
    }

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

        CommandGroup(replacing: .importExport) {
            Button("Back Up Library…") { launcher.presentBackUp() }
                .disabled(launcher.container == nil || launcher.activity != nil)
            Button("Restore Library…") { launcher.presentRestore() }
                .disabled(launcher.activity != nil)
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
            Button(reader?.isFocusMode == true ? "Exit Focus Mode" : "Enter Focus Mode") { reader?.toggleFocusMode() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(reader == nil)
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

        if CompanionAvailability.isSupportedOS {
            CommandMenu("Companion") {
                Button("Show Reading Companion") { reader?.toggleCompanion() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(!companionEnabled)
                Divider()
                Button("Explain Selection") { reader?.askCompanion(.explain) }
                    .keyboardShortcut("e", modifiers: [.command, .control])
                    .disabled(!companionEnabled || reader?.hasSelection != true)
                Button("Define Selection") { reader?.askCompanion(.define) }
                    .disabled(!companionEnabled || reader?.hasSelection != true)
                Divider()
                Button("Summarize Page") { reader?.askCompanion(.summarizePage) }
                    .disabled(!companionEnabled)
                Button("Summarize Chapter") { reader?.askCompanion(.summarizeChapter) }
                    .disabled(!companionEnabled)
                Button("Recap Where I Left Off") { reader?.askCompanion(.recap) }
                    .disabled(!companionEnabled)
            }
        }

        CommandMenu("Go") {
            Button("Previous Page") { reader?.previousPage() }
                .keyboardShortcut("[")
                .disabled(reader == nil)
            Button("Next Page") { reader?.nextPage() }
                .keyboardShortcut("]")
                .disabled(reader == nil)
            Button("Go to Page…") {
                reader?.leaveFocusMode()
                reader?.showGoToPage = true
            }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(reader == nil)
        }
    }
}
