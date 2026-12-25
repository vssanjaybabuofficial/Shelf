# Shelf

A native macOS app for reading and organizing your PDF books. Import PDFs, get covers made automatically, sort books into your own sections, and highlight, underline and add notes as you read. Everything stays on your Mac.

[![Tests](https://github.com/vssanjaybabuofficial/Shelf/actions/workflows/tests.yml/badge.svg)](https://github.com/vssanjaybabuofficial/Shelf/actions/workflows/tests.yml) ![Platform](https://img.shields.io/badge/platform-macOS%2015%2B-lightgrey) ![Swift](https://img.shields.io/badge/Swift-6-orange) ![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20PDFKit-blue)

## Features

### Library
- **Import PDFs:** drag files onto the window or press ⌘O. Shelf copies each PDF into its own library, so moving or deleting the original doesn't break anything.
- **Automatic covers:** the first page of each book becomes its cover.
- **Custom covers:** pick any image, or drop one onto a book. You can switch back to the first page at any time.
- **Title and author** come from the PDF's metadata, or from the filename if it has none.
- **Views:** a grid of covers, or a sortable list. Sort by recently opened, title, author or date added.
- **Search everything:** titles, authors, the text of every page, highlights and notes. Click a result to open the book at that page.
- **Duplicate warning** when you import a PDF you already have.
- **Back up and restore** the whole library from the File menu. Restoring keeps your old library folder.
- **Reading progress** is shown on every book.

### Sections
- Create your own sections (Fiction, Work, To Read…), each with its own icon and colour.
- A book can be in **as many sections as you like**, like tags or playlists.
- Drag a book onto a section in the sidebar, or use the right-click menu.
- Built-in views: **All Books**, **Recently Read** and **Unsorted**.

### Reader
- Each book opens in its own window. Shelf remembers the page and zoom you left it at.
- **Pages turn like a real book.** In the *Book* layouts (single page or two pages), the page corner lifts and curls over to show the next page, with a shadow and a paper-coloured back where the print shows through faintly. Turning back plays the curl in reverse.
- **Page-turn sound:** a soft paper rustle, generated in code, with a few variations so it doesn't repeat exactly.
- **The whole page fits the window**, with no scrolling up and down, and it refits as you resize. In *Book: Two Pages* the whole spread fits.
- Turn pages by **swiping right-to-left** for the next page (left-to-right to go back), by swiping up or down, with the scroll wheel, ← / →, Space / ⇧Space, ⌘[ / ⌘], or the toolbar. Each gesture turns exactly one page, whatever your natural-scrolling setting. Jumping to a bookmark, a chapter or a page turns too.
- Zoom in to read small print. While zoomed, scrolling moves around the page. *Fit to Window* (⌘0) brings the whole page back.
- **Home button** (⇧⌘L) takes you back to the library. Your place is saved.
- Switch the animation and sound on or off, and set the volume, in **Settings (⌘,)** or from the View Options menu. Respects *Reduce Motion*.
- Book layouts plus continuous-scroll layouts.
- **Themes:** Original, Sepia and Night, in View Options or Settings. Highlights keep their colours.
- **Focus mode** (⇧⌘F) hides everything but the page. Press Esc to leave.
- Page thumbnails, the book's table of contents, find in book (⌘F / ⌘G), and go to page (⌥⌘G).

### Highlights and notes
- **Highlight** in 5 colours, **underline** or **strikethrough** any selected text.
- Attach a **note** to any highlight. Click a highlight to change its colour, style or note.
- A highlights panel lists every annotation in reading order. Click one to jump to it.
- **Bookmarks:** ⌘D bookmarks the current page, and bookmarks can be renamed.
- **Export** all highlights and notes for a book as a Markdown file (⇧⌘E).
- Annotations are stored in Shelf's database, so **your PDF files are never modified**.

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Import PDFs | ⌘O |
| Highlight / Underline / Strikethrough | ⇧⌘H / ⇧⌘U / ⇧⌘X |
| Highlight with note | ⇧⌘N |
| Toggle bookmark | ⌘D |
| Find in book / next / previous | ⌘F / ⌘G / ⇧⌘G |
| Go to page | ⌥⌘G |
| Focus mode / leave | ⇧⌘F / Esc |
| Turn page | ← / →, Space / ⇧Space, swipe, ⌘[ / ⌘] |
| Settings (page turn animation & sound) | ⌘, |
| Zoom in / out / fit | ⌘= / ⌘- / ⌘0 |
| Export highlights | ⇧⌘E |
| Back to library (Home) | ⇧⌘L |

## Building

Requirements: macOS 15+, Xcode 16+ (Swift 6), and [XcodeGen](https://github.com/yonaskolb/XcodeGen) if you change the project structure.

```bash
git clone <this repo> && cd Shelf
xcodegen generate            # only needed after adding/removing files
xcodebuild -project Shelf.xcodeproj -scheme Shelf -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Shelf.app
```

Or open `Shelf.xcodeproj` in Xcode and press ⌘R.

To install: copy `build/Build/Products/Release/Shelf.app` into `/Applications`.

### Tests

```bash
xcodebuild -project Shelf.xcodeproj -scheme Shelf -derivedDataPath build test
```

The unit tests (Swift Testing) cover:
- importing books and reading their metadata
- cover rendering, custom covers, and switching back to the first page
- section membership (one book in many sections)
- deleting books together with their annotations and bookmarks
- converting selected text into stored annotations
- Markdown export
- library search, indexing, backup and restore, and damaged databases
- reading themes and focus mode
- the page-curl snapshot, turn direction and animation frames, and the page-turn sound generator

## How it works

- **SwiftUI** for the interface, **SwiftData** for storage, **PDFKit** for showing pages and selecting text. There are no third-party dependencies.
- Library files live in `~/Library/Application Support/Shelf/`:
  - `Books/` holds the copied PDFs.
  - `Covers/` holds the cover images.
  - `Library.store` is the database.
  - `SearchIndex.sqlite` is the search index. It can be rebuilt, so it is not part of a backup.
- Highlights are saved as page rectangles in the database. They are drawn onto the page when a book is open and never written back into the PDF.
- **Page curl:** Shelf takes a picture of the visible pages before and after a turn. It then animates Core Image's page-curl-with-shadow effect between the two pictures in a layer that sits on top of the page and redraws on every screen refresh.
- **Page-turn sound:** made in code from shaped, filtered noise: a swoosh, a paper crinkle, and a soft flap as the page lands. No audio files are bundled.

```
Shelf/
  App/        App entry point and menu commands
  Models/     Book, ShelfSection, BookAnnotation, Bookmark
  Services/   Importing, covers, library changes, annotation conversion, Markdown export
  Views/      Library (sidebar, grid, list, sections) and Reader (PDF view, sidebar, inspector)
ShelfTests/   Unit tests
SPEC.md       Product spec (V1)
```

## Roadmap

Ideas for future versions: EPUB support, iCloud sync, freehand drawing, text recognition for scanned PDFs, reading statistics, highlight review, and sections inside sections.
