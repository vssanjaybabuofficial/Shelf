import Foundation

/// Pure helpers that decide which book text the companion sees and how it is split
/// to fit the on-device model's small context window. No Foundation Models types here,
/// so everything is unit-testable on any macOS version.
enum CompanionContext {
    /// Characters of book text per request. The on-device model has a ~4K-token window
    /// (roughly 3–4 characters per token), and instructions plus the answer need room too.
    static let defaultBudget = 6_000
    /// Pages treated as a "chapter" when the PDF has no outline.
    static let fallbackChapterLength = 10
    /// Most pages a recap looks back over.
    static let recapMaxPages = 15
    /// Most chunks summarised for one chapter, to bound the time a summary takes.
    static let maxChunks = 8

    /// The chapter (from the outline's page starts) that contains `page`.
    static func chapterRange(containing page: Int, outlinePageStarts: [Int], pageCount: Int) -> ClosedRange<Int> {
        let last = max(pageCount - 1, 0)
        let page = min(max(page, 0), last)
        let starts = Array(Set(outlinePageStarts.filter { (0...last).contains($0) })).sorted()

        guard !starts.isEmpty else {
            return page...min(page + fallbackChapterLength - 1, last)
        }
        guard let start = starts.last(where: { $0 <= page }) else {
            // Front matter before the first outline entry.
            return 0...(starts[0] - 1)
        }
        let end = starts.first(where: { $0 > start }).map { $0 - 1 } ?? last
        return start...end
    }

    /// Pages before `currentPage` worth recapping: the current chapter so far, or, at a
    /// chapter's first page, the pages just before it. Nil on the first page of the book.
    static func recapRange(currentPage: Int, chapterStart: Int, maxPages: Int = recapMaxPages) -> ClosedRange<Int>? {
        guard currentPage > 0 else { return nil }
        let windowStart = max(0, currentPage - maxPages)
        let lower = chapterStart < currentPage ? max(chapterStart, windowStart) : windowStart
        return lower...(currentPage - 1)
    }

    /// Labels each page's text so answers can refer to page numbers. Blank pages are skipped.
    static func joinPages(_ pages: [(index: Int, text: String)]) -> String {
        pages.compactMap { page in
            let text = page.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : "[Page \(page.index + 1)]\n\(text)"
        }
        .joined(separator: "\n\n")
    }

    /// Splits text into pieces of at most `budget` characters, breaking at paragraphs,
    /// then sentences, and only as a last resort in the middle of a sentence.
    static func chunk(_ text: String, budget: Int = defaultBudget) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, budget > 0 else { return [] }
        guard trimmed.count > budget else { return [trimmed] }

        var chunks: [String] = []
        var current = ""
        func append(_ unit: String, separator: String) {
            if current.isEmpty {
                current = unit
            } else if current.count + separator.count + unit.count <= budget {
                current += separator + unit
            } else {
                chunks.append(current)
                current = unit
            }
        }

        for paragraph in trimmed.components(separatedBy: "\n\n") {
            let paragraph = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !paragraph.isEmpty else { continue }
            if paragraph.count <= budget {
                append(paragraph, separator: "\n\n")
                continue
            }
            for (offset, sentence) in sentences(in: paragraph).enumerated() {
                for piece in hardSplit(sentence, budget: budget) {
                    append(piece, separator: offset == 0 ? "\n\n" : " ")
                }
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Shortens text to about `budget` characters, marking the cut with an ellipsis.
    static func clip(_ text: String, budget: Int = defaultBudget) -> String {
        guard text.count > budget else { return text }
        return String(text.prefix(budget)) + "…"
    }

    private static func sentences(in text: String) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { substring, _, _, _ in
            let sentence = substring?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !sentence.isEmpty { result.append(sentence) }
        }
        return result.isEmpty ? [text] : result
    }

    private static func hardSplit(_ text: String, budget: Int) -> [String] {
        guard text.count > budget else { return [text] }
        var pieces: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            pieces.append(String(rest.prefix(budget)))
            rest = rest.dropFirst(budget)
        }
        return pieces
    }
}

/// The instructions and prompts sent to the on-device model.
enum CompanionPrompt {
    static let instructions = """
        You are a reading companion inside a book reader app. Help the reader understand \
        the book they are reading. Base your answers on the provided book text; if the text \
        does not contain the answer, say so briefly instead of inventing details. Be clear \
        and concise. Use plain prose or short bullet points. Do not repeat the question.
        """

    /// Added to the instructions when the reader has MCP tools enabled for the companion.
    static let toolGuidance = """
        You also have tools from services the reader connected. Use a tool only when the reader \
        asks for something the book text cannot provide or asks you to do something, such as \
        reading text aloud or looking something up. Answer questions about the book from the book \
        text, without tools. After using a tool, tell the reader briefly what it did.
        """

    static func explain(selection: String, context: String) -> String {
        """
        Explain this passage from the book in simple terms, in 2 to 4 sentences:
        "\(CompanionContext.clip(selection, budget: 1_500))"

        Surrounding text for context:
        \(CompanionContext.clip(context, budget: CompanionContext.defaultBudget - 1_500))
        """
    }

    static func define(term: String, context: String) -> String {
        """
        Define "\(CompanionContext.clip(term, budget: 300))" as it is used in this book, in 1 to 3 sentences. \
        Give the general meaning first, then what it means here if that differs.

        Surrounding text:
        \(CompanionContext.clip(context, budget: CompanionContext.defaultBudget - 300))
        """
    }

    static func summarizePage(text: String) -> String {
        """
        Summarize this page of the book in 3 to 5 short bullet points:

        \(CompanionContext.clip(text))
        """
    }

    static func summarizeSection(text: String, scope: String) -> String {
        """
        Summarize \(scope): a one-sentence overview, then 4 to 6 short bullet points in reading order.

        \(CompanionContext.clip(text))
        """
    }

    static func summarizeChunk(text: String, part: Int, of total: Int) -> String {
        """
        This is part \(part) of \(total) of a chapter. Summarize its key points in 3 to 5 short bullet points:

        \(CompanionContext.clip(text))
        """
    }

    static func combine(summaries: [String], scope: String) -> String {
        let joined = summaries.map { "- " + $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\n")
        return """
            These are notes on consecutive parts of \(scope). Combine them into one summary of \(scope): \
            a one-sentence overview, then 4 to 6 bullet points in reading order.

            \(CompanionContext.clip(joined))
            """
    }

    static func recap(text: String) -> String {
        """
        The reader is coming back to this book. Write a short "previously" recap of the pages \
        below, so they can pick up where they left off: 3 to 5 sentences covering the key \
        events, ideas or arguments, ending with where the text left off.

        \(CompanionContext.clip(text))
        """
    }

    static func ask(question: String, context: String) -> String {
        """
        Book text the reader is currently reading:
        \(CompanionContext.clip(context, budget: CompanionContext.defaultBudget - 500))

        Reader's question: \(CompanionContext.clip(question, budget: 500))
        """
    }
}
