import SwiftUI

struct AnnotationInspector: View {
    let model: ReaderModel

    var body: some View {
        if let annotation = model.selectedAnnotation {
            AnnotationEditor(annotation: annotation, model: model)
                .id(annotation.id)
        } else {
            ContentUnavailableView(
                "No Annotation Selected",
                systemImage: "highlighter",
                description: Text("Click a highlight on the page or in the sidebar to change its colour, style or note.")
            )
        }
    }
}

private struct AnnotationEditor: View {
    @Bindable var annotation: BookAnnotation
    let model: ReaderModel
    @State private var note = ""

    var body: some View {
        Form {
            Section("Quote") {
                Text(annotation.quotedText.isEmpty ? "(no text)" : annotation.quotedText)
                    .textSelection(.enabled)
                    .italic()
                LabeledContent("Page", value: "\(annotation.pageIndex + 1)")
                LabeledContent("Created", value: annotation.createdAt.formatted(date: .abbreviated, time: .shortened))
            }

            Section("Style") {
                Picker("Type", selection: Binding(
                    get: { annotation.kind },
                    set: { annotation.kind = $0; model.refresh(annotation) }
                )) {
                    ForEach(MarkupKind.allCases) { kind in
                        Label(kind.label, systemImage: kind.symbol).tag(kind)
                    }
                }

                LabeledContent("Colour") {
                    HStack(spacing: 8) {
                        ForEach(HighlightColor.allCases) { color in
                            Button {
                                annotation.color = color
                                model.lastColor = color
                                model.refresh(annotation)
                            } label: {
                                Circle()
                                    .fill(color.color)
                                    .frame(width: 20, height: 20)
                                    .overlay {
                                        if annotation.color == color {
                                            Circle().strokeBorder(.primary, lineWidth: 2).padding(-3)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .help(color.label)
                        }
                    }
                }
            }

            Section("Note") {
                TextEditor(text: $note)
                    .font(.body)
                    .frame(minHeight: 140)
                    .scrollContentBackground(.hidden)
            }

            Section {
                Button("Copy Quote") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(annotation.quotedText, forType: .string)
                }
                Button("Delete Annotation", role: .destructive) {
                    model.delete(annotation)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { note = annotation.note ?? "" }
        .onChange(of: note) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            annotation.note = trimmed.isEmpty ? nil : newValue
            model.refresh(annotation)
        }
    }
}
