import SwiftUI

/// The reading companion, shown in the reader's inspector.
struct CompanionPanel: View {
    let reader: ReaderModel
    private var model: CompanionModel { reader.companion }

    var body: some View {
        Group {
            if model.availability.isAvailable {
                conversation
            } else {
                ContentUnavailableView {
                    Label(model.availability.title, systemImage: model.availability.systemImage)
                } description: {
                    Text(model.availability.message)
                } actions: {
                    if model.availability != .unsupportedOS {
                        Button("Check Again") { model.refreshAvailability() }
                    }
                }
            }
        }
        .onAppear { model.refreshAvailability() }
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            QuickActions(reader: reader)
                .padding(10)
            Divider()
            MessageList(model: model)
            if let request = model.approval.pending {
                Divider()
                ToolApprovalCard(request: request, approval: model.approval)
                    .padding(10)
            }
            Divider()
            QuestionField(model: model)
                .padding(10)
        }
    }
}

private struct QuickActions: View {
    let reader: ReaderModel

    var body: some View {
        let model = reader.companion
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 8) {
                ActionButton(action: .explain, help: "Explain the selected text (⌃⌘E)") { model.run(.explain) }
                    .disabled(!reader.hasSelection)
                ActionButton(action: .define, help: "Define the selected word or phrase") { model.run(.define) }
                    .disabled(!reader.hasSelection)
                ActionButton(action: .summarizePage, help: "Summarize the current page") { model.run(.summarizePage) }
                ActionButton(action: .summarizeChapter, help: "Summarize the chapter you're in") { model.run(.summarizeChapter) }
            }
            ActionButton(action: .recap, title: "Recap Where I Left Off", help: "A short recap of the pages before this one") {
                model.run(.recap)
            }
        }
        .disabled(model.isResponding)
    }
}

private struct ActionButton: View {
    let action: CompanionAction
    var title: String?
    let help: String
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Label(title ?? action.title, systemImage: action.symbol)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.regular)
        .help(help)
    }
}

private struct MessageList: View {
    let model: CompanionModel

    var body: some View {
        if model.messages.isEmpty {
            ContentUnavailableView {
                Label("Reading Companion", systemImage: "sparkles")
            } description: {
                Text("Select text to explain it, summarize what you're reading, or ask a question. Everything runs privately on this Mac.")
            }
            .frame(maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(model.messages) { message in
                            MessageView(message: message, model: model)
                                .id(message.id)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: model.messages.last?.text) {
                    if let last = model.messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: model.messages.count) {
                    if let last = model.messages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    Spacer()
                    Button("Clear", systemImage: "trash") { model.clear() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Clear the conversation")
                        .disabled(model.isResponding)
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
            }
        }
    }
}

private struct MessageView: View {
    let message: CompanionMessage
    let model: CompanionModel

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 24)
                VStack(alignment: .trailing, spacing: 2) {
                    Label(message.action.title, systemImage: message.action.symbol)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(message.text)
                        .font(.callout)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(6)
                }
                .padding(8)
                .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 6) {
                if message.text.isEmpty && message.isStreaming {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(message.status ?? "Thinking…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(Self.render(message.text))
                        .font(.callout)
                        .foregroundStyle(message.isError ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !message.toolsUsed.isEmpty {
                    Label(message.toolsUsed.joined(separator: ", "), systemImage: "wrench.and.screwdriver")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .help("Tools the companion used for this answer")
                }
                if !message.isStreaming && !message.isError && !message.text.isEmpty {
                    HStack(spacing: 12) {
                        Button("Copy", systemImage: "doc.on.doc") { model.copy(message) }
                        if message.canSaveAsNote {
                            Button("Save as Note", systemImage: "note.text.badge.plus") { model.saveAsNote(message) }
                                .help("Highlight the selection and keep this answer as its note")
                        } else if message.savedAnnotationID != nil {
                            Label("Saved to Highlights", systemImage: "checkmark")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    /// Renders inline Markdown (bold, italics) while keeping line breaks and bullets.
    static func render(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

private struct QuestionField: View {
    @Bindable var model: CompanionModel

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask about this book…", text: $model.question, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .onSubmit { model.ask() }
                .disabled(model.isResponding)
            if model.isResponding {
                Button { model.cancel() } label: {
                    Image(systemName: "stop.circle.fill").font(.title2)
                }
                .buttonStyle(.borderless)
                .help("Stop")
            } else {
                Button { model.ask() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .buttonStyle(.borderless)
                .disabled(model.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Ask")
            }
        }
    }
}

/// Asks the reader whether the companion may call an MCP tool.
private struct ToolApprovalCard: View {
    let request: ToolApprovalRequest
    let approval: ToolApproval

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Use **\(request.toolName)** from \(request.serverName)?")
            } icon: {
                Image(systemName: "wrench.and.screwdriver.fill").foregroundStyle(.tint)
            }
            .font(.callout)
            Text(request.argumentsPreview)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(6)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            if request.isRemote {
                Label("This is sent to a remote server.", systemImage: "globe")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Deny", role: .cancel) { approval.resolve(request, .deny) }
                Spacer()
                Button("Always Allow") { approval.resolve(request, .alwaysAllow) }
                    .help("Allow \(request.serverName) without asking until Shelf quits")
                Button("Allow Once") { approval.resolve(request, .allowOnce) }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.tint.opacity(0.5)))
    }
}
