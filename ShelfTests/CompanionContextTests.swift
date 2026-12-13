import Foundation
import Testing
@testable import Shelf

struct CompanionContextTests {
    // MARK: Chapter range

    @Test func chapterRangeUsesOutlineEntries() {
        let starts = [0, 10, 25]
        #expect(CompanionContext.chapterRange(containing: 12, outlinePageStarts: starts, pageCount: 40) == 10...24)
        #expect(CompanionContext.chapterRange(containing: 10, outlinePageStarts: starts, pageCount: 40) == 10...24)
        #expect(CompanionContext.chapterRange(containing: 3, outlinePageStarts: starts, pageCount: 40) == 0...9)
    }

    @Test func lastChapterRunsToTheEnd() {
        #expect(CompanionContext.chapterRange(containing: 30, outlinePageStarts: [0, 10, 25], pageCount: 40) == 25...39)
    }

    @Test func pagesBeforeFirstEntryFormTheirOwnChapter() {
        #expect(CompanionContext.chapterRange(containing: 2, outlinePageStarts: [5, 20], pageCount: 30) == 0...4)
    }

    @Test func outlineIsSortedDeduplicatedAndClamped() {
        let starts = [25, 10, 10, 0, 99, -3]
        #expect(CompanionContext.chapterRange(containing: 26, outlinePageStarts: starts, pageCount: 40) == 25...39)
        #expect(CompanionContext.chapterRange(containing: 11, outlinePageStarts: starts, pageCount: 40) == 10...24)
    }

    @Test func noOutlineFallsBackToTenPages() {
        #expect(CompanionContext.chapterRange(containing: 4, outlinePageStarts: [], pageCount: 100) == 4...13)
        #expect(CompanionContext.chapterRange(containing: 95, outlinePageStarts: [], pageCount: 100) == 95...99)
    }

    // MARK: Recap range

    @Test func recapCoversPagesBeforeCurrentWithinChapter() {
        #expect(CompanionContext.recapRange(currentPage: 14, chapterStart: 10) == 10...13)
    }

    @Test func recapIsCappedToMaxPages() {
        #expect(CompanionContext.recapRange(currentPage: 60, chapterStart: 10, maxPages: 15) == 45...59)
    }

    @Test func recapAtChapterStartLooksBackIntoPreviousPages() {
        #expect(CompanionContext.recapRange(currentPage: 20, chapterStart: 20, maxPages: 15) == 5...19)
        #expect(CompanionContext.recapRange(currentPage: 3, chapterStart: 3, maxPages: 15) == 0...2)
    }

    @Test func recapOnFirstPageIsNil() {
        #expect(CompanionContext.recapRange(currentPage: 0, chapterStart: 0) == nil)
    }

    // MARK: Chunking

    @Test func shortTextIsOneChunk() {
        #expect(CompanionContext.chunk("Hello world.", budget: 100) == ["Hello world."])
        #expect(CompanionContext.chunk("   \n ", budget: 100).isEmpty)
    }

    @Test func chunksRespectBudgetAndKeepAllText() {
        let paragraph = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 12)
        let text = (0..<8).map { "Paragraph \($0). " + paragraph }.joined(separator: "\n\n")
        let chunks = CompanionContext.chunk(text, budget: 700)

        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.count <= 700 })
        let squash: (String) -> String = { $0.filter { !$0.isWhitespace } }
        #expect(squash(chunks.joined()) == squash(text))
    }

    @Test func hugeUnbrokenTextIsHardSplit() {
        let text = String(repeating: "x", count: 2_500)
        let chunks = CompanionContext.chunk(text, budget: 1_000)
        #expect(chunks.map(\.count) == [1_000, 1_000, 500])
    }

    @Test func clipTrimsToBudget() {
        #expect(CompanionContext.clip("short", budget: 100) == "short")
        let clipped = CompanionContext.clip(String(repeating: "a", count: 500), budget: 100)
        #expect(clipped.count <= 101)
        #expect(clipped.hasSuffix("…"))
    }

    // MARK: Page text

    @Test func pageTextIsLabelledAndSkipsBlankPages() {
        let text = CompanionContext.joinPages([(0, "First page."), (1, "  \n"), (2, "Third page.")])
        #expect(text == "[Page 1]\nFirst page.\n\n[Page 3]\nThird page.")
    }

    // MARK: Prompts

    @Test func promptsContainTheirInputs() {
        #expect(CompanionPrompt.explain(selection: "entropy", context: "ctx text").contains("entropy"))
        #expect(CompanionPrompt.explain(selection: "entropy", context: "ctx text").contains("ctx text"))
        #expect(CompanionPrompt.define(term: "ephemeral", context: "ctx").contains("ephemeral"))
        #expect(CompanionPrompt.summarizePage(text: "PAGE BODY").contains("PAGE BODY"))
        #expect(CompanionPrompt.summarizeSection(text: "SECTION", scope: "chapter 2").contains("Summarize chapter 2"))
        #expect(CompanionPrompt.summarizeChunk(text: "CHUNK", part: 2, of: 3).contains("part 2 of 3"))
        #expect(CompanionPrompt.combine(summaries: ["one", "two"], scope: "this chapter").contains("- two"))
        #expect(CompanionPrompt.recap(text: "EARLIER").contains("EARLIER"))
        #expect(CompanionPrompt.ask(question: "Who is Ahab?", context: "BOOK").contains("Who is Ahab?"))
    }

    @Test func promptContextIsClippedToBudget() {
        let huge = String(repeating: "word ", count: 10_000)
        #expect(CompanionPrompt.explain(selection: "x", context: huge).count < CompanionContext.defaultBudget + 600)
        #expect(CompanionPrompt.ask(question: "q", context: huge).count < CompanionContext.defaultBudget + 600)
    }

    // MARK: Availability

    @Test func onlyAvailableStateIsUsable() {
        let all: [CompanionAvailability] = [.available, .unsupportedOS, .deviceNotEligible, .intelligenceOff, .modelNotReady]
        #expect(all.filter(\.isAvailable) == [.available])
        let unavailable = all.dropFirst()
        #expect(unavailable.allSatisfy { !$0.title.isEmpty && !$0.message.isEmpty })
        #expect(Set(unavailable.map(\.message)).count == unavailable.count)
    }
}
