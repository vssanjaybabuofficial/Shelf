# Spec Delta: Book-like page turning

Status: implemented

## Objective
Reading should feel like a physical book: pages turn with a page-curl animation and a paper sound.

## Current Behavior
See SPEC.md §Reader. Pages changed instantly, and the default layout was continuous scroll.

## New Behavior
- New **Book: Single Page** and **Book: Two Pages** layouts (Single Page is the new default). Turning a page curls the old page from its lower-right corner to reveal the next one, with a shadow and a paper-coloured back that shows the print faintly. Turning back plays the curl in reverse.
- What turns a page: ← / →, Page Up / Page Down, Space / ⇧Space, ↑ / ↓ when the whole page is visible, a trackpad swipe or scroll gesture (one page per gesture), mouse wheel notches, ⌘[ / ⌘], the toolbar, and jumps to bookmarks, table-of-contents entries, highlights or a page number.
- A paper page-turn sound plays on every turn. It is generated in code, with 3 variants.
- Settings (⌘,) and the View Options menu turn the animation and the sound on or off. Settings also has a volume slider. Reduce Motion turns off the curl.
- Continuous layouts keep normal scrolling, with no curl.
- **Fit to window:** in Book layouts the whole page, or the whole spread, is scaled to fit the window and refits on resize, so there is no vertical scrolling. Zooming in turns fitting off and scrolling then moves within the page. ⌘0 turns fitting back on.
- **Gestures:** horizontal swipes follow the fingers (right-to-left = next page) regardless of the natural-scrolling setting. Vertical scrolling follows the content (scroll down = next). Each gesture turns one page and inertia is ignored. Events are caught for the reader window before PDFView's internal scroll view takes them.
- **Home:** a toolbar button and ⇧⌘L go back to the library and close the reader. The position is saved.

- **Smooth animation:** each curl frame is rendered on the GPU directly into a Metal layer, and only over the page area. The page images are uploaded to the GPU once per turn, and the curl effect is warmed up when a book opens. Frames are shown in the same screen update as the page change, so nothing flashes at the start. At the end the last frame holds briefly and fades into the live page, which PDFView may still be drawing. Page shadows are off so the animated pages and the live page look identical.

## Success Criteria
- In a Book layout, → shows the curl and lands on the next page. ← curls back. At the first or last page nothing happens.
- Each turn plays the sound when it is enabled, and stays silent when it is disabled.
- Turning quickly never leaves a stuck overlay: a new turn finishes the current one first.
- Swiping right-to-left turns to the next page and plays the sound. The page fits the window with no scrolling. Home returns to the library.
- Unit tests cover:
  - the snapshot filling the whole bitmap
  - forward and backward page changes, and the overlay's lifecycle
  - no turning at the first page or in continuous layouts
  - the first and last animation frames matching the old and new page
  - the sound being deterministic, at the right level and length, and a valid WAV
  - the turn-direction rules for both natural-scrolling settings
  - the page fitting landscape and portrait windows, and the two-page spread fitting
  - zooming in turning fitting off
  - real scroll-wheel events and three-finger swipe events turning pages
  - continuous layouts still scrolling
  - GPU frames matching CPU frames (not flipped), and the overlay sitting exactly over the page

## Boundaries
No new dependencies and no audio files bundled.
