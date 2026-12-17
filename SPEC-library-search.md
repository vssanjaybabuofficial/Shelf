# Spec Delta: Library-wide Search

Status: built, awaiting review (Checkpoint A)

## Objective
Find a passage, highlight or note without remembering which book it is in. Implements the deferred "library-wide full-text search" item in [SPEC.md](SPEC.md).

## Current Behavior
The library search field matches titles and authors only. Text search (⌘F) works inside one open book.

## New Behavior
1. **Index.** The text of every page is stored in `SearchIndex.sqlite` in the library folder, using the SQLite FTS5 engine built into macOS. The file is a cache: if it is missing, damaged or from another version, Shelf rebuilds it. SwiftData models do not change.
2. **Background indexing.** New and existing books are indexed on this Mac, off the main thread. Progress is saved as it goes, so quitting resumes from the same place. Deleting a book removes its text.
3. **Results.** Typing in the library search field shows matching books (title or author) first. Page text, highlights and notes follow, grouped by book, with a snippet and page number. Results stay within the sidebar selection.
4. **Matching.** Every word must appear on the page. Case and accents are ignored, and the last word matches as a prefix. Content search starts at 2 characters. Punctuation and search operators have no special meaning.
5. **Scanned books.** Results say how many books have no searchable text, and how many are still being indexed.
6. **Jump.** Clicking a result opens the book at that page with the matches marked. If the book is already open, its window comes forward and jumps. Clicking a highlight or note selects it.

## Success Criteria
- A word that appears in one book returns that book, page and a snippet containing the word.
- Queries such as `"`, `*`, `AND` and `foo"bar` never cause an error.
- An interrupted index resumes without duplicate pages.
- After a book is deleted, its text is no longer found.
- A damaged index file is replaced, and the library still opens.
- Clicking a result works whether or not the book is already open.
- Unchanged: PDFs are not modified, no network requests, no new packages, existing tests stay green with zero warnings.

## Boundaries
Inherits SPEC.md. The index is the only new file, and it never holds anything that cannot be rebuilt.

## Out of Scope (Deferred)
- OCR for scanned pages: a separate feature.
- Search by meaning: keyword search comes first.
- Word splitting for Chinese, Japanese and Thai: the built-in tokenizer treats a run of text as one word.
- Words hyphenated across lines: joining them would also damage real hyphenated words.
