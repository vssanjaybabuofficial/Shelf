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

## Success Criteria
- In a Book layout, → shows the curl and lands on the next page. ← curls back. At the first or last page nothing happens.
- Each turn plays the sound when it is enabled, and stays silent when it is disabled.
- Turning quickly never leaves a stuck overlay: a new turn finishes the current one first.
- Unit tests cover:
  - the snapshot filling the whole bitmap
  - forward and backward page changes, and the overlay's lifecycle
  - no turning at the first page or in continuous layouts
  - the first and last animation frames matching the old and new page
  - the sound being deterministic, at the right level and length, and a valid WAV

## Boundaries
No new dependencies and no audio files bundled.
