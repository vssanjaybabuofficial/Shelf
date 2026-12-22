import Foundation

/// What the reader typed, split into words. Every word must match; the last one matches as a prefix.
struct SearchQuery: Equatable, Sendable {
    let words: [String]

    init(_ text: String) {
        words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// One character would match nearly every page.
    var canSearchContent: Bool { words.reduce(0) { $0 + $1.count } >= 2 }

    /// FTS5 expression. Words are quoted, so `AND`, `*` and friends are never operators.
    var ftsExpression: String {
        words.map { "\"\($0)\"" }.joined(separator: " ") + (words.isEmpty ? "" : "*")
    }

    /// Where the words occur in `text`, in order, using the same rules as the index.
    /// Empty unless all occur; pass `requiringAll: false` for a snippet that may show only some.
    func ranges(in text: String, requiringAll: Bool = true) -> [Range<String.Index>] {
        guard !words.isEmpty else { return [] }
        var found: [Range<String.Index>] = []
        for offset in words.indices {
            let matches = matches(ofWordAt: offset, in: text)
            if matches.isEmpty, requiringAll { return [] }
            found += matches
        }
        var result: [Range<String.Index>] = []
        for range in found.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.lowerBound >= (result.last?.upperBound ?? text.startIndex) {
            result.append(range)
        }
        return result
    }

    /// A line of text around the first match, cut at word boundaries.
    func snippet(of text: String, before: Int = 50, after: Int = 130) -> String {
        let firsts = words.indices.compactMap { matches(ofWordAt: $0, in: text, limit: 1).first }
        guard let match = firsts.min(by: { $0.lowerBound < $1.lowerBound }) else {
            return Self.oneLine(text.prefix(before + after))
        }
        var start = text.index(match.lowerBound, offsetBy: -before, limitedBy: text.startIndex) ?? text.startIndex
        var end = text.index(match.upperBound, offsetBy: after, limitedBy: text.endIndex) ?? text.endIndex
        if start > text.startIndex, let space = text[start..<match.lowerBound].firstIndex(where: \.isWhitespace) { start = space }
        if end < text.endIndex, let space = text[match.upperBound..<end].lastIndex(where: \.isWhitespace) { end = space }
        return (start > text.startIndex ? "…" : "") + Self.oneLine(text[start..<end]) + (end < text.endIndex ? "…" : "")
    }

    private func matches(ofWordAt offset: Int, in text: String, limit: Int = .max) -> [Range<String.Index>] {
        let isPrefix = offset == words.count - 1
        var matches: [Range<String.Index>] = []
        var start = text.startIndex
        while matches.count < limit, start < text.endIndex,
              let range = text.range(of: words[offset], options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex) {
            let startsWord = range.lowerBound == text.startIndex || !Self.isWordCharacter(text[text.index(before: range.lowerBound)])
            let endsWord = range.upperBound == text.endIndex || !Self.isWordCharacter(text[range.upperBound])
            if startsWord, isPrefix || endsWord { matches.append(range) }
            start = range.upperBound > range.lowerBound ? range.upperBound : text.index(after: range.lowerBound)
        }
        return matches
    }

    private static func oneLine(_ text: Substring) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func isWordCharacter(_ character: Character) -> Bool { character.isLetter || character.isNumber }
}
