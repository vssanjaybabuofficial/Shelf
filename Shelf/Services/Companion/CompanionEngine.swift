import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A user-facing companion failure.
enum CompanionError: LocalizedError, Equatable {
    case noSelection
    case noText
    case nothingToRecap
    case message(String)

    var errorDescription: String? {
        switch self {
        case .noSelection: "Select some text on the page first."
        case .noText: "This page has no selectable text. It may be a scanned image."
        case .nothingToRecap: "You're at the start of the book, so there's nothing to recap yet."
        case .message(let text): text
        }
    }

    /// A readable message for any error thrown while generating.
    static func describe(_ error: Error) -> String {
        if let error = error as? CompanionError { return error.errorDescription ?? "" }
        #if canImport(FoundationModels)
        if #available(macOS 26, *), let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize:
                return "That's too much text for the on-device model. Try a shorter selection or a single page."
            case .guardrailViolation, .refusal:
                return "The on-device model declined to answer this request."
            case .unsupportedLanguageOrLocale:
                return "This language isn't supported by the on-device model yet."
            case .assetsUnavailable:
                return CompanionAvailability.modelNotReady.message
            case .rateLimited, .concurrentRequests:
                return "The on-device model is busy. Try again in a moment."
            default:
                return error.localizedDescription
            }
        }
        if #available(macOS 26, *), let error = error as? LanguageModelSession.ToolCallError {
            return "A tool failed: \(error.underlyingError.localizedDescription)"
        }
        #endif
        return error.localizedDescription
    }
}

#if canImport(FoundationModels)
/// Talks to Apple's on-device language model. Only `SystemLanguageModel.default` is used:
/// book text never leaves the Mac (no Private Cloud Compute, no network).
@available(macOS 26, *)
@MainActor
final class CompanionEngine {
    private let model = SystemLanguageModel.default
    private var chat: LanguageModelSession?
    private var chatContextKey: String?

    /// One-off request in a fresh session, streaming the growing answer to `onPartial`.
    func respond(to prompt: String, onPartial: @escaping (String) -> Void) async throws -> String {
        try await stream(newSession(), prompt: prompt, onPartial: onPartial)
    }

    /// Summarises text that may be longer than the context window: each chunk is summarised
    /// on its own, then the partial summaries are combined (streamed) into one.
    func summarize(
        chunks: [String],
        scope: String,
        onStatus: @escaping (String) -> Void,
        onPartial: @escaping (String) -> Void
    ) async throws -> String {
        guard !chunks.isEmpty else { throw CompanionError.noText }
        if chunks.count == 1 {
            return try await respond(to: CompanionPrompt.summarizeSection(text: chunks[0], scope: scope), onPartial: onPartial)
        }
        var partials: [String] = []
        for (offset, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            onStatus("Reading part \(offset + 1) of \(chunks.count)…")
            let prompt = CompanionPrompt.summarizeChunk(text: chunk, part: offset + 1, of: chunks.count)
            let response = try await newSession().respond(to: prompt)
            partials.append(response.content)
        }
        onStatus("Writing summary…")
        return try await respond(to: CompanionPrompt.combine(summaries: partials, scope: scope), onPartial: onPartial)
    }

    /// Multi-turn question answering grounded in `context`. The conversation continues while
    /// the context (identified by `contextKey`) and the available tools stay the same, and restarts when either changes.
    func ask(
        _ question: String,
        context: String,
        contextKey: String,
        tools bindings: [CompanionToolBinding] = [],
        onPartial: @escaping (String) -> Void
    ) async throws -> String {
        let tools: [any Tool] = bindings.compactMap { try? MCPModelTool($0) }
        let contextKey = ([contextKey] + tools.map(\.name)).joined(separator: "|")
        if let chat, chatContextKey == contextKey {
            do {
                return try await stream(chat, prompt: question, onPartial: onPartial)
            } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
                // The conversation outgrew the window: start over with just the book text.
            }
        }
        let session = newSession(tools: tools)
        chat = session
        chatContextKey = contextKey
        return try await stream(session, prompt: CompanionPrompt.ask(question: question, context: context), onPartial: onPartial)
    }

    func resetChat() {
        chat = nil
        chatContextKey = nil
    }

    private func newSession(tools: [any Tool] = []) -> LanguageModelSession {
        let instructions = tools.isEmpty
            ? CompanionPrompt.instructions
            : CompanionPrompt.instructions + "\n\n" + CompanionPrompt.toolGuidance
        return LanguageModelSession(model: model, tools: tools, instructions: instructions)
    }

    private func stream(_ session: LanguageModelSession, prompt: String, onPartial: @escaping (String) -> Void) async throws -> String {
        var latest = ""
        for try await snapshot in session.streamResponse(to: prompt) {
            try Task.checkCancellation()
            latest = snapshot.content
            onPartial(latest)
        }
        return latest
    }
}
#endif
