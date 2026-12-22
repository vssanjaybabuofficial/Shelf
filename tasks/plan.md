# Plan: library search, library safety and reading themes

Source specs: SPEC-library-search.md, SPEC-library-safety.md, SPEC-reading-themes.md. Approved 2026-12-17.

## Setup
- [x] **1. Specs.** Write `SPEC-library-search.md`, `SPEC-library-safety.md` and `SPEC-reading-themes.md`; copy this plan to `tasks/plan.md` and append tasks to `tasks/todo.md` (its old tasks are all done). Work on one branch per feature.

## A. Library search
- Page text goes in a separate, rebuildable SQLite FTS5 file, `SearchIndex.sqlite`. Highlights and notes are read live from the database. No model changes.
- [x] **2. Index and query.** Done when a word finds the right book, page and snippet, and odd input (quotes, `*`) is safe. Verify: new unit tests.
- [x] **3. Background indexing.** New and existing books are indexed off the main thread; it resumes after a quit, and deleting a book removes its text. Verify: import, resume and delete tests.
- [x] **4. Results in the library.** The search field shows matching books, then page text, highlights and notes grouped by book. Scanned books say "no searchable text". Verify: tests for grouping, manual check.
- [x] **5. Jump to result.** Clicking opens the book at that page with the match marked, even if it is already open. Verify: reader test, manual check.
- [ ] **Checkpoint A:** all tests pass, zero warnings, you try it.

## B. Library safety
- [x] **6. Versioned schema.** Today's models become schema V1 with a migration plan. Verify: a store made by the current build opens with everything intact. Tested on copies, never your real library.
- [x] **7. Recovery screen.** If the database won't open, show Restore, Show in Finder and Quit instead of crashing. Verify: corrupt-store test.
- [x] **8. Back up.** File > Back Up Library saves PDFs, covers and a consistent database copy. MCP settings and the search index are left out. Verify: backup opens and counts match.
- [x] **9. Restore.** Check the backup, then swap it in at next launch; the old library is kept aside, not deleted. Verify: round-trip and damaged-backup tests.
- [x] **10. Duplicate warning.** Importing an identical PDF offers Skip or Import Anyway, comparing size then SHA-256, so no new field. Verify: import tests.
- [ ] **Checkpoint B:** all tests pass, you do one backup and restore.

## C. Reading themes
- [x] **11. Theme trial (riskiest part).** Prove sepia and night can be drawn per page, with the page curl, highlights and text selection still right. If not, I stop and bring you options.
- [x] **12. Themes.** Original, Sepia and Night in View Options and Settings, remembered across launches. Covers and PDF files never change. Verify: pixel and curl tests.
- [x] **13. Focus mode.** One shortcut hides the sidebar, inspector and toolbar; Esc brings back what was open. Verify: state test, manual check.
- [x] **Checkpoint C:** full tests, update `SPEC.md` (V1.3) and `README.md`.

## Decisions
- Order is A, B, C.
- Night mode inverts the whole page, so photos look inverted too. Keeping photos natural would be a later addition.
- Backups are manual only for now; automatic backups would be a later addition.
