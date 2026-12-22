# Spec: Shelf — macOS PDF Book Reader — V1.3

Status: implemented (V1.3): 144 unit tests green, zero warnings. V1.1 added the on-device Reading Companion; see [SPEC-ai-companion.md](SPEC-ai-companion.md). V1.2 added MCP servers and voice through MCP; see [SPEC-mcp-servers.md](SPEC-mcp-servers.md). V1.3 added library-wide search, library safety, and reading themes with focus mode; see [SPEC-library-search.md](SPEC-library-search.md), [SPEC-library-safety.md](SPEC-library-safety.md) and [SPEC-reading-themes.md](SPEC-reading-themes.md).

## Context
`/Users/sanjaybabu/Documents/Shelf` is empty. The user wants a native macOS app to build a personal PDF library: import PDFs, show the first page as the cover automatically (or let the user upload a custom cover), group books into user-defined sections, and read them with full highlighting and annotation. The toolchain is Xcode 27.2, Swift 6.4, and xcodegen (installed).

**Decisions confirmed by the user:** sections are many-to-many (they work like tags or playlists). PDFs are copied into the app's own library. Highlights are stored in the app database only; the original PDF is never modified. V1 includes colour highlights with notes, underline and strikethrough, bookmarks, and Markdown export.

## Objective / User stories
1. **Import:** drag PDFs onto the window, or use the ⌘O file picker (multiple files allowed). Each PDF is copied to `~/Library/Application Support/Shelf/Books/<uuid>.pdf`. The title comes from the PDF metadata, or from the filename if there is none.
2. **Auto cover:** page 1 is rendered to a PNG thumbnail at about 600px tall and cached as `Covers/<uuid>.png`.
3. **Manual cover:** from the right-click menu or the Info panel, the user can choose an image (PNG, JPEG or HEIC) or drag one onto the cover. "Reset to first page" brings the auto cover back.
4. **Library:** a grid of covers with title and progress bar. Search by title, author, page text, highlights and notes (see 13). Sort by recently opened, title, or date added. A list view is also available.
5. **Sections:** the sidebar has fixed entries (All Books, Recently Read, Unsorted) plus user sections. The user can create, rename, delete and reorder sections, and pick an SF Symbol and colour for each. Dragging a book onto a section adds it, and one book can be in several sections. Books can also be added or removed through the context menu.
6. **Reader:** a PDFKit view with single page, two-page or continuous modes, zoom, thumbnails and the PDF outline in the sidebar, find in book (⌘F), and go to page. The app remembers the last page and zoom for each book. Several books can be open in separate windows or tabs.
7. **Annotations:** select text, then pick Highlight (5 colours), Underline or Strikethrough. Each annotation can carry a note. Clicking an existing markup lets the user edit its colour or note, or delete it. A sidebar tab lists all highlights; clicking one jumps to it.
8. **Bookmarks:** ⌘D toggles a bookmark on the current page. A bookmarks tab lists them with optional labels.
9. **Export:** writes all highlights and notes for a book to a `.md` file, grouped by page, with the quote, the note and the colour.
10. **Delete book:** removes the files and all of the book's annotations, after a confirmation.
11. **Reading Companion (V1.1, macOS 26+):** a private, offline AI assistant built on Apple's on-device Foundation Models. It lives in the reader inspector and opens from the ✨ toolbar button or ⇧⌘A. It can:
    - **Explain** or **Define** the selected text (⌃⌘E or the right-click menu)
    - **Summarize** the current page
    - **Summarize** the current chapter, which is found from the outline. Long chapters are summarised chunk by chunk and the results combined.
    - **Recap where I left off**, using only the pages before the current page
    - answer follow-up **questions** about the surrounding pages

    Answers stream in and can be stopped or copied. An Explain or Define answer can be **saved as a note** on a highlight of the selection. Below macOS 26 the feature is hidden. If Apple Intelligence is off or unavailable, the panel explains why.
12. **MCP servers and voice (V1.2):** in Settings → MCP Servers, the reader can add, edit, test, enable and remove MCP servers.
    - A server is a **local command** run over stdio through the login shell, or a **remote URL** over Streamable HTTP with optional headers.
    - **Paste JSON Config…** imports the standard `{"mcpServers": {…}}` block.
    - Values marked secret go to the Keychain. Configs live in `mcp-servers.json` in the library folder.
    - On macOS 26 or later, the companion's Ask chat can call tools from servers marked "Use with Companion", up to 8 tools. "Ask before each tool call" (on by default) shows Allow Once, Always Allow or Deny before every call. Answers list the tools they used.
    - Settings → Voice picks a **Read aloud** tool and a **Dictate** tool from connected servers. This adds a speaker button to answers, which plays the tool's audio or the audio file it saved, and a microphone button in the question field, which records 16 kHz WAV, sends it to the tool and puts the transcript in the field.
    - Voice works on macOS 15 or later, without Apple Intelligence.
13. **Library search (V1.3):** the library search field also finds page text, highlights and notes, grouped by book with a snippet and page number. Clicking a result opens the book there and marks the match. Text is indexed on this Mac in the background. Books without searchable text are reported.
14. **Library safety (V1.3):** File > Back Up Library… and Restore Library…. A restore is checked first, applied at the next launch, and keeps the old library folder. A database that can't be opened shows a recovery screen and is left untouched. Importing an identical PDF offers Skip or Import Anyway.
15. **Reading themes and focus mode (V1.3):** Original, Sepia and Night for every open book, in View Options and Settings. Night swaps light and dark but keeps highlight hues; photos are inverted too. Focus mode (⇧⌘F) hides the sidebar, inspector and toolbar until Esc.

## Tech Stack
- Swift 6.4, SwiftUI app lifecycle, minimum macOS 15, Swift strict concurrency.
- **PDFKit** (`PDFView`, wrapped in `NSViewRepresentable`) for rendering, text selection, search and thumbnails.
- **FoundationModels**, on-device `SystemLanguageModel` only. It is weak-linked and gated with `#available(macOS 26, *)`. MCP tools are bridged to it as `Tool`s with runtime `DynamicGenerationSchema`s.
- **MCP** (Model Context Protocol) client written in-house: JSON-RPC 2.0 over stdio (`Process`) or Streamable HTTP (`URLSession`, SSE), protocol `2025-06-18`. **AVFoundation** plays tool audio and records dictation.
- **SwiftData** for persistence, with a versioned schema and migration plan.
- The **SQLite** built into macOS for the FTS5 search index, database checks and consistent backup copies.
- No third-party dependencies.
- The project is generated by **xcodegen** from `project.yml`, so no hand-edited `.pbxproj`.

## Data Model (SwiftData)
Schema V1 (`LibrarySchemaV1`). Any change to a stored property needs a new schema version and a migration stage.
```
Book:           id, title, author?, fileName, autoCoverFileName, customCoverFileName?,
                coverVersion, pageCount, lastPageIndex, zoom?, dateAdded, lastOpened?
                sections: [ShelfSection] (many-to-many), annotations, bookmarks (cascade)
ShelfSection:   id, name, symbol, colorName, sortOrder, books: [Book]
BookAnnotation: id, kindRaw(highlight|underline|strikeOut), colorRaw, pageIndex,
                rectsData (JSON [CGRect] in page space), quotedText, note?, createdAt
Bookmark:       id, pageIndex, label?, createdAt
```
`SearchIndex.sqlite` sits beside the database. It is a cache, rebuilt from the PDFs when missing or damaged.

At render time, annotations are turned into transient `PDFAnnotation` objects and added to the in-memory `PDFDocument`. They are never saved back to the file.

## Project Structure
```
Shelf/
  project.yml                 xcodegen spec
  Shelf/
    App/ShelfApp.swift        WindowGroup(library) + WindowGroup(for: Book.ID) reader
    Models/                   Book, Section, Annotation, Bookmark
    Services/
      LibraryStore.swift      import/copy/delete files, metadata
      CoverService.swift      render first page → PNG; custom cover import
      AnnotationMapper.swift  Annotation <-> PDFAnnotation
      HighlightExporter.swift Markdown export
      SQLiteDatabase.swift    small wrapper over the system SQLite
      Search/                 SearchQuery, SearchIndex (FTS5), LibraryIndexer, LibrarySearch
      Safety/                 LibraryLauncher, LibraryBackup, DuplicateFinder, FileDigest
      Companion/              CompanionContext (page ranges, chunking, prompts),
                              CompanionAvailability, CompanionEngine (on-device model)
      MCP/                    JSONValue, MCPClient (JSON-RPC), MCPTransport + SSEParser,
                              StdioTransport, HTTPTransport, MCPServerConfig (+ store,
                              Keychain secrets, JSON import), MCPServerManager,
                              MCPToolBridge (schema conversion, approval), MCPVoice
    Views/Library/            SidebarView, LibraryGridView, BookCard, SectionEditor
    Views/Reader/             ReaderView, PDFKitView (NSViewRepresentable),
                              ReaderSidebar (thumbs/outline/highlights/bookmarks),
                              AnnotationToolbar, NotePopover,
                              CompanionModel, CompanionPanel (reading companion)
    Views/Settings/           MCPSettingsView (servers, editor, import), VoiceSettingsView
    Resources/Assets.xcassets
  ShelfTests/                 unit tests (Swift Testing)
  SPEC.md, tasks/plan.md, tasks/todo.md
```

## Commands
```
Generate: cd /Users/sanjaybabu/Documents/Shelf && xcodegen generate
Build:    xcodebuild -project Shelf.xcodeproj -scheme Shelf -configuration Debug -derivedDataPath build build
Test:     xcodebuild -project Shelf.xcodeproj -scheme Shelf -derivedDataPath build test
Run:      open build/Build/Products/Debug/Shelf.app   (or ⌘R in Xcode)
```

## Code Style
Use small views and `@Observable` view models where state is not trivial. Services are value-free `struct`s or `actor`s, and file I/O stays off the main actor.
```swift
struct CoverService {
    func renderCover(from url: URL, height: CGFloat = 600) throws -> NSImage {
        guard let page = PDFDocument(url: url)?.page(at: 0) else { throw ShelfError.unreadablePDF }
        return page.thumbnail(of: CGSize(width: height * 0.7, height: height), for: .cropBox)
    }
}
```

## Testing Strategy
Unit tests use Swift Testing (`ShelfTests/`) and an in-memory SwiftData container. They cover:
- import copies the file and creates a `Book`
- the cover is generated from page 1
- a custom cover replaces the auto cover, and reset restores it
- the many-to-many section relationship
- annotation round-trip through `AnnotationMapper`
- the Markdown export format
- deleting a book cascades to its data
- companion page ranges (chapter and recap), chunking within budget, prompt construction, availability states
- MCP:
  - the JSON-RPC client against a mock transport: handshake, pagination, text/audio/error results, timeout, pings
  - SSE parsing
  - stdio framing and environment, with a missing command
  - HTTP transport with a `URLProtocol` stub: JSON and SSE replies, session id, errors
  - the config store keeping secrets out of the file, and the JSON importer
  - the server manager and the companion tool cap
  - tool naming, approval flow, and JSON Schema → `GenerationSchema`
  - voice argument detection and audio-file detection
- search queries, index, resumable indexing, result grouping and jumps
- opening older, damaged and truncated databases; backup round trips, bad backups, failed swaps; duplicates
- themes: contrast, highlight separation, and the live page matching the page curl; focus mode restoring the layout

UI behaviour is checked manually against the success criteria below.

## Boundaries
- **Always:** run the build and tests after each task, never modify the original or imported PDF bytes, and keep file I/O off the main thread.
- **Ask first:** adding any third-party package, changing the data model after V1 ships, App Sandbox or entitlement changes beyond user-selected file read access.
- **Never:** upload or sync anything over the network, *except* to remote MCP servers the user explicitly adds and enables. Nothing is sent by default, there is no telemetry, and MCP secrets live in the Keychain. Never delete user files outside the app's library folder. The companion's language model is only the on-device model, never `PrivateCloudComputeLanguageModel` or any other network-backed model; MCP adds tools, not models.

## Success Criteria
- Importing 3 PDFs by drag and drop shows 3 cards, each with its first page as the cover, within about 2 seconds each.
- Setting a custom cover persists across relaunch, and resetting restores the page-1 cover.
- A book added to the sections "Fiction" and "To Read" appears in both. Deleting a section does not delete the book.
- Opening a book resumes at its last page. Highlight, underline, strikethrough and notes persist across relaunch and show in the highlights list.
- Bookmarks toggle with ⌘D and are listed. Clicking one navigates to its page.
- Exporting produces a valid `.md` file with every highlight and note.
- All unit tests pass, and the build has zero warnings under Swift 6 strict concurrency.
- On macOS 26 or later with Apple Intelligence on:
  - Explain streams an answer for a selection
  - Summarize Chapter finishes for chapters longer than the context window
  - Recap covers only earlier pages
  - Save as Note persists across relaunch and appears in the export
  - Stop cancels a response
- With Apple Intelligence off, the panel shows the reason. On macOS 15 the companion UI doesn't appear.
- A local MCP server pasted as JSON connects, and Test Connection lists its tools. A remote server with a bearer header connects and keeps its session id.
- `mcp-servers.json` contains no secret values.
- With approval on, a companion tool call waits for the reader. Deny sends nothing.
- The read-aloud tool's audio plays, and the dictation tool's transcript lands in the question field.
- Quitting Shelf leaves no MCP server process running. With no servers configured, Shelf makes no network requests.

## Out of Scope (Deferred to V2)
- EPUB and other formats, because V1 is PDF only.
- iCloud sync and iOS companion app, because they need a sync design.
- Writing annotations into the PDF itself, because the user chose database-only storage.
- Freehand drawing and ink.
- OCR for scanned PDFs.
- Automatic backups, and merging a backup into an existing library.
- Keeping photos natural in the Night theme.
- Nested sections.
- Daily highlight review with spaced repetition, which resurfaces highlights and notes so you remember them. It needs review-state fields.
- Reading sessions, statistics and streaks (time per book, pages per day, time left).
- Read aloud with sentence-level tracking.
- Asking the companion questions across the whole library. It can build on the search index.
- Open With, Spotlight and Shortcuts support.

## Open Questions
None blocking. Defaults: minimum macOS 15, app name "Shelf", 5 highlight colours (yellow, green, blue, pink, purple).

---

## Implementation approach (after spec approval)
Each step ends with a successful build. Save this spec to `Shelf/SPEC.md` and the task list to `tasks/todo.md`.
1. **Scaffold:** `project.yml`, the app entry point, the SwiftData models, an empty library window. The project generates and builds.
2. **Import + covers:** `LibraryStore`, `CoverService`, drag and drop and ⌘O, grid of cards, plus tests.
3. **Custom cover:** image picker and drop onto the cover, plus reset.
4. **Sections:** sidebar CRUD, drag a book onto a section, filtering, context menus, plus relationship tests.
5. **Reader:** `PDFKitView`, a reader window per book, resume position, display modes, find, thumbnails and outline sidebar.
6. **Annotations:** selection toolbar, `AnnotationMapper`, note popover, edit and delete, highlights sidebar, plus tests.
7. **Bookmarks + export:** ⌘D, bookmarks tab, `HighlightExporter` with `NSSavePanel`, plus tests.
8. **Polish:** search and sort, list view, delete book, empty states, keyboard shortcuts, app icon.

## Verification
- Run `xcodegen generate && xcodebuild ... test`. All tests should be green.
- Launch the app and walk through every Success Criteria item by hand with 2–3 real PDFs, quitting and relaunching to check persistence.
- Look inside `~/Library/Application Support/Shelf/` to confirm the copied PDFs and cover PNGs are there.
