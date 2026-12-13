# Spec Delta: Reading Companion (on-device AI)

Status: implemented

## Objective
Add a private, offline AI reading companion to the reader. It is built on Apple's Foundation Models framework (`SystemLanguageModel`, the on-device model). Readers can understand difficult passages, catch up on a chapter, and pick up where they left off, without anything leaving the Mac. Other PDF readers (Preview, Skim, PDF Expert) don't offer this.

## Current Behavior
The reader ([SPEC.md](SPEC.md) user stories 6–9) renders the PDF and supports highlights with notes, bookmarks and export. It has no help for understanding or summarising the content.

## New Behavior
1. **Explain / Define selection:** select text, then choose *Explain* or *Define* from the right-click menu, the Companion menu (⌃⌘E) or the Companion panel. The answer streams in and uses the surrounding page text as context.
2. **Summarize page:** gives a short summary of the current page.
3. **Summarize chapter:** the chapter is found from the PDF outline. It runs from the outline entry at or before the current page up to the next entry. If the PDF has no outline, the current page and the next 9 pages are used. Text that is too long for the model's context is summarised chunk by chunk, and the chunk summaries are then combined.
4. **Recap where I left off:** a short "story so far" built from the pages before the current page. It is limited to the current chapter, or to the last 15 pages if the chapter is longer.
5. **Ask about this book:** a question field for free-form, multi-turn questions, grounded in the text of the current chapter.
6. **Save as Note / Copy:** any answer can be copied to the clipboard. An Explain or Define answer can be saved as a highlight on the original selection, with the answer as its note. That annotation uses the existing model, so it shows in the highlights list and in the Markdown export.
7. **Companion panel:** the reader's inspector gets a segmented switch between *Annotation* and *Companion*. The toolbar ✨ button or ⇧⌘A opens the Companion.
8. **Unavailable states:** on macOS earlier than 26 the feature is hidden entirely. If the device is not eligible, Apple Intelligence is turned off, or the model is not ready yet, the panel says so clearly. Pages with no text layer show a "no selectable text" message.

## Success Criteria
- On macOS 26 or later with Apple Intelligence on, Explain streams an answer for a selected sentence in a few seconds.
- Summarize Chapter finishes for a chapter longer than the context window (chunked summarisation), and the result is a single combined summary.
- Recap uses only pages before the current page.
- Save as Note creates a highlight whose note is the answer. It persists across relaunch and appears in the Markdown export.
- Stop cancels a response that is still generating.
- With Apple Intelligence off, the panel shows the reason and nothing crashes. On macOS 15 the app still launches, and no Companion UI appears.
- Unit tests cover chapter and recap ranges, chunking, prompt construction and the availability messages. All existing tests stay green, and the build has zero warnings.
- **Must not change:** imported PDFs are never modified, and the data model is unchanged.

## Boundaries (deltas only)
- **Always:** use `SystemLanguageModel.default`, the on-device model, and gate every Foundation Models API with `#available(macOS 26, *)`.
- **Never:** use `PrivateCloudComputeLanguageModel` or any other network-backed model, or send book text anywhere off the device.
- Deployment target stays at macOS 15.
