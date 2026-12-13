import AppKit
import PDFKit
import SwiftUI

enum CompanionAction: String, Sendable {
    case explain, define, summarizePage, summarizeChapter, recap, ask

    var title: String {
        switch self {
        case .explain: "Explain"
        case .define: "Define"
        case .summarizePage: "Summarize Page"
        case .summarizeChapter: "Summarize Chapter"
        case .recap: "Recap"
        case .ask: "Ask"
        }
    }

    var symbol: String {
        switch self {
        case .explain: "text.bubble"
        case .define: "character.book.closed"
        case .summarizePage: "doc.plaintext"
        case .summarizeChapter: "list.bullet.rectangle"
        case .recap: "arrow.counterclockwise"
        case .ask: "questionmark.bubble"
        }
    }
}

struct CompanionMessage: Identifiable {
    enum Role { case user, assistant }

    let id = UUID()
    let role: Role
    let action: CompanionAction
    var text: String
    /// Progress shown while a long request runs ("Reading part 2 of 5…").
    var status: String?
    var isStreaming = false
    var isError = false
    /// The selection an Explain / Define answer is about, so it can become a highlight.
    var anchor: [CapturedMarkup] = []
    var savedAnnotationID: UUID?
    /// MCP tools the companion used (or the reader declined) while writing this answer.
    var toolsUsed: [String] = []

    var canSaveAsNote: Bool {
        role == .assistant && !anchor.isEmpty && !isStreaming && !isError && !text.isEmpty && savedAnnotationID == nil
    }
}

/// The reading companion's conversation for one open book.
@MainActor
@Observable
final class CompanionModel {
    @ObservationIgnored weak var reader: ReaderModel?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var engineStorage: AnyObject?
    @ObservationIgnored private var currentReplyID: UUID?
    /// Pending “may the companion use this tool?” questions.
    @ObservationIgnored let approval = ToolApproval()

    private(set) var messages: [CompanionMessage] = []
    private(set) var isResponding = false
    private(set) var availability: CompanionAvailability = .current
    var question = ""

    func refreshAvailability() {
        availability = .current
    }

    // MARK: Actions

    func run(_ action: CompanionAction) {
        guard let reader, !isResponding else { return }
        refreshAvailability()
        guard availability.isAvailable else { return }

        switch action {
        case .explain, .define:
            guard let document = reader.document,
                  let selection = reader.pdfView.currentSelection,
                  let quote = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty
            else { return fail(action, .noSelection) }
            let anchor = AnnotationMapper.capture(selection, in: document)
            let pages = anchor.map(\.pageIndex)
            let context = pageText(min(pages.min() ?? reader.currentPageIndex, reader.currentPageIndex)...max(pages.max() ?? reader.currentPageIndex, reader.currentPageIndex))
            let prompt = action == .explain
                ? CompanionPrompt.explain(selection: quote, context: context)
                : CompanionPrompt.define(term: quote, context: context)
            start(action, request: "“\(CompanionContext.clip(quote, budget: 280))”", anchor: anchor) { engine, _, partial in
                try await engine.respond(to: prompt, onPartial: partial)
            }

        case .summarizePage:
            let page = reader.currentPageIndex
            let text = pageText(page...page)
            guard !text.isEmpty else { return fail(action, .noText) }
            start(action, request: "Summarize page \(page + 1)") { engine, _, partial in
                try await engine.respond(to: CompanionPrompt.summarizePage(text: text), onPartial: partial)
            }

        case .summarizeChapter:
            let range = chapterRange(for: reader)
            let text = pageText(range)
            guard !text.isEmpty else { return fail(action, .noText) }
            let chunks = Array(CompanionContext.chunk(text).prefix(CompanionContext.maxChunks))
            let scope = scopeName(for: range, reader: reader)
            start(action, request: "Summarize \(scope)") { engine, status, partial in
                try await engine.summarize(chunks: chunks, scope: scope, onStatus: status, onPartial: partial)
            }

        case .recap:
            let chapter = chapterRange(for: reader)
            guard let range = CompanionContext.recapRange(currentPage: reader.currentPageIndex, chapterStart: chapter.lowerBound)
            else { return fail(action, .nothingToRecap) }
            // The most recent pages matter most, so keep the end of the text if it is too long.
            let text = String(pageText(range).suffix(CompanionContext.defaultBudget))
            guard !text.isEmpty else { return fail(action, .noText) }
            let pages = range.count == 1 ? "page \(range.lowerBound + 1)" : "pages \(range.lowerBound + 1)–\(range.upperBound + 1)"
            start(action, request: "Recap \(pages)") { engine, _, partial in
                try await engine.respond(to: CompanionPrompt.recap(text: text), onPartial: partial)
            }

        case .ask:
            ask()
        }
    }

    func ask() {
        guard let reader, !isResponding else { return }
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        refreshAvailability()
        guard availability.isAvailable else { return }
        self.question = ""

        // Ground answers in the pages around the reader, within the current chapter.
        let chapter = chapterRange(for: reader)
        let page = reader.currentPageIndex
        let range = max(chapter.lowerBound, page - 3)...min(chapter.upperBound, page + 3)
        let context = pageText(range)
        guard !context.isEmpty else { return fail(.ask, .noText, request: question) }
        let key = "\(range.lowerBound)-\(range.upperBound)"
        start(.ask, request: question) { [weak self] engine, status, partial in
            let tools = await self?.companionToolBindings(status: status) ?? []
            return try await engine.ask(question, context: context, contextKey: key, tools: tools, onPartial: partial)
        }
    }

    func cancel() {
        task?.cancel()
        approval.denyAll()
    }

    func clear() {
        cancel()
        messages.removeAll()
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { (engineStorage as? CompanionEngine)?.resetChat() }
        #endif
    }

    func copy(_ message: CompanionMessage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.text, forType: .string)
    }

    func saveAsNote(_ message: CompanionMessage) {
        guard message.canSaveAsNote, let reader,
              let index = messages.firstIndex(where: { $0.id == message.id }) else { return }
        let created = reader.addMarkup(captures: message.anchor, kind: .highlight, note: message.text)
        messages[index].savedAnnotationID = created.first?.id
    }

    // MARK: Running a request

    private func start(
        _ action: CompanionAction,
        request: String,
        anchor: [CapturedMarkup] = [],
        work: @escaping @MainActor (CompanionEngineProxy, @escaping (String) -> Void, @escaping (String) -> Void) async throws -> String
    ) {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { return }
        let engine: CompanionEngine
        if let existing = engineStorage as? CompanionEngine {
            engine = existing
        } else {
            engine = CompanionEngine()
            engineStorage = engine
        }

        messages.append(CompanionMessage(role: .user, action: action, text: request))
        var reply = CompanionMessage(role: .assistant, action: action, text: "", isStreaming: true)
        reply.anchor = anchor
        let id = reply.id
        messages.append(reply)
        isResponding = true
        currentReplyID = id

        task = Task { [weak self] in
            do {
                let final = try await work(
                    CompanionEngineProxy(engine),
                    { status in self?.update(id) { $0.status = status } },
                    { partial in self?.update(id) { $0.text = partial; $0.status = nil } }
                )
                self?.update(id) { $0.text = final }
            } catch is CancellationError {
                self?.update(id) { if $0.text.isEmpty { $0.text = "Stopped." ; $0.isError = true } }
            } catch {
                self?.update(id) { $0.text = CompanionError.describe(error); $0.isError = true }
            }
            self?.update(id) { $0.isStreaming = false; $0.status = nil }
            self?.isResponding = false
            self?.currentReplyID = nil
            self?.task = nil
        }
        #endif
    }

    private func update(_ id: UUID, _ change: (inout CompanionMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private func fail(_ action: CompanionAction, _ error: CompanionError, request: String? = nil) {
        messages.append(CompanionMessage(role: .user, action: action, text: request ?? action.title))
        messages.append(CompanionMessage(role: .assistant, action: action, text: error.errorDescription ?? "", isError: true))
    }

    // MARK: MCP tools

    /// Tools from MCP servers enabled for the companion, ready to hand to the model.
    private func companionToolBindings(status: (String) -> Void) async -> [CompanionToolBinding] {
        let manager = MCPServerManager.shared
        guard manager.servers.contains(where: { $0.isEnabled && $0.useWithCompanion }) else { return [] }
        status("Connecting to MCP servers…")
        var taken = Set<String>()
        return await manager.companionTools().map { server, tool in
            let name = MCPToolNaming.modelName(server: server.name, tool: tool.name, taken: taken)
            taken.insert(name)
            let reference = MCPToolReference(serverID: server.id, toolName: tool.name)
            let label = "\(server.name) › \(tool.displayName)"
            return CompanionToolBinding(modelName: name, description: tool.description, inputSchema: tool.inputSchema) { [weak self] arguments in
                guard let self else { throw CancellationError() }
                return await self.performToolCall(reference, server: server, label: label, arguments: arguments)
            }
        }
    }

    private func performToolCall(_ reference: MCPToolReference, server: MCPServerConfig, label: String, arguments: JSONValue) async -> String {
        let replyID = currentReplyID
        guard await approval.authorize(server: server, toolName: reference.toolName, arguments: arguments) else {
            if let replyID { update(replyID) { $0.toolsUsed.append("Declined \(label)") } }
            return "The reader declined this tool call, so nothing was sent. Answer without it."
        }
        if let replyID {
            update(replyID) {
                $0.toolsUsed.append(label)
                $0.status = "Using \(label)…"
            }
        }
        do {
            let result = try await MCPServerManager.shared.call(reference, arguments: arguments)
            var text = result.text
            if let audio = result.audio {
                MCPAudioPlayer.shared.play(audio)
                if text.isEmpty { text = "The tool returned audio, which is now playing for the reader." }
            } else if let file = MCPAudioPlayer.audioFile(in: result) {
                MCPAudioPlayer.shared.play(file: file)
            }
            if text.isEmpty { text = "The tool finished and returned no text." }
            text = CompanionContext.clip(text, budget: 2_000)
            return result.isError ? "The tool reported an error: \(text)" : text
        } catch {
            return "The tool couldn't be reached: \(error.localizedDescription)"
        }
    }

    // MARK: Book text

    private func pageText(_ range: ClosedRange<Int>) -> String {
        guard let document = reader?.document, document.pageCount > 0 else { return "" }
        let clamped = max(range.lowerBound, 0)...min(range.upperBound, document.pageCount - 1)
        guard !clamped.isEmpty else { return "" }
        return CompanionContext.joinPages(clamped.map { ($0, document.page(at: $0)?.string ?? "") })
    }

    private func chapterRange(for reader: ReaderModel) -> ClosedRange<Int> {
        CompanionContext.chapterRange(
            containing: reader.currentPageIndex,
            outlinePageStarts: reader.chapterStarts.map(\.page),
            pageCount: reader.pageCount
        )
    }

    private func scopeName(for range: ClosedRange<Int>, reader: ReaderModel) -> String {
        if let title = reader.chapterStarts.first(where: { $0.page == range.lowerBound })?.title, !title.isEmpty {
            return "the chapter “\(title)”"
        }
        return "pages \(range.lowerBound + 1)–\(range.upperBound + 1)"
    }
}

/// Lets request closures be written once while the engine type itself stays behind
/// a macOS 26 availability check.
@MainActor
struct CompanionEngineProxy {
    private let base: AnyObject

    init(_ base: AnyObject) { self.base = base }

    func respond(to prompt: String, onPartial: @escaping (String) -> Void) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), let engine = base as? CompanionEngine {
            return try await engine.respond(to: prompt, onPartial: onPartial)
        }
        #endif
        throw CompanionError.message(CompanionAvailability.unsupportedOS.message)
    }

    func summarize(chunks: [String], scope: String, onStatus: @escaping (String) -> Void, onPartial: @escaping (String) -> Void) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), let engine = base as? CompanionEngine {
            return try await engine.summarize(chunks: chunks, scope: scope, onStatus: onStatus, onPartial: onPartial)
        }
        #endif
        throw CompanionError.message(CompanionAvailability.unsupportedOS.message)
    }

    func ask(
        _ question: String,
        context: String,
        contextKey: String,
        tools: [CompanionToolBinding] = [],
        onPartial: @escaping (String) -> Void
    ) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), let engine = base as? CompanionEngine {
            return try await engine.ask(question, context: context, contextKey: contextKey, tools: tools, onPartial: onPartial)
        }
        #endif
        throw CompanionError.message(CompanionAvailability.unsupportedOS.message)
    }
}
