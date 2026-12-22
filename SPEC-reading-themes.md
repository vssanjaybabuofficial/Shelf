# Spec Delta: Reading Themes and Focus Mode

Status: implemented

## Objective
Make long and night-time reading easier on the eyes, and let the page fill the window. Implements the deferred "reading themes and focus mode" item in [SPEC.md](SPEC.md).

## Current Behavior
Pages always use the PDF's own colours. The sidebar, inspector and toolbar are hidden one at a time.

## New Behavior
1. **Themes.** Original, Sepia and Night, in View Options and Settings. The choice applies to every open book and is remembered.
2. **Night** swaps light and dark across the whole page, photos included, but keeps hues, so a yellow highlight stays yellow.
3. **Page turning.** The curl, the back of the page and the window background follow the theme.
4. **Focus mode.** ⇧⌘F hides the sidebar, inspector and toolbar. Esc or the same shortcut brings back what was open before.

## Design Note
PDFKit draws highlights and text selection in layers above its page tiles, so recolouring inside each page does not reach them. The theme is instead one colour filter over the scrolling viewport, and the page-curl pictures go through the same filter.

## Success Criteria
- White paper measures as sepia or near-black in the matching theme, and black text stays readable.
- The first and last curl frames match the live page in every theme.
- All five highlight colours can be told apart, and selected text is visible, in every theme.
- Switching theme while reading does not move the page or zoom.
- Covers and PDF files are unchanged, and Original looks exactly as it does today.
- Leaving focus mode restores the exact earlier layout.

## Boundaries
Inherits SPEC.md. If themes cannot be drawn correctly with the page curl, stop and review the options.

## Out of Scope (Deferred)
- Keeping photos natural in Night mode.
- Custom colours, and following the system appearance automatically.
