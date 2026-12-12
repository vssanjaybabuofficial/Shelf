# Shelf V1 — Task List (from SPEC.md)

- [x] 1. Scaffold — project.yml, app entry, SwiftData models, empty library window
  - Verify: `xcodegen generate && xcodebuild ... build` succeeds
- [x] 2. Import + auto covers — LibraryStore, CoverService, drag-drop + ⌘O, cover grid
  - Verify: LibraryStoreTests (import, title fallback, cover from page 1, non-PDF rejected)
- [x] 3. Custom cover — choose image / drop image on card, reset to first page
  - Verify: LibraryStoreTests.customCoverReplacesAndResetRestores
- [x] 4. Sections — sidebar CRUD, reorder, drag book → section, filtering, context menus
  - Verify: section many-to-many + delete-keeps-books tests; manual drag test
- [x] 5. Reader — PDFKit window per book, resume page/zoom, layouts, find, thumbnails, outline
  - Verify: manual — reopen resumes at last page
- [x] 6. Annotations — highlight (5 colours) / underline / strike, notes, inspector, highlights list
  - Verify: AnnotationMapperTests; manual relaunch persistence
- [x] 7. Bookmarks + export — ⌘D, bookmarks tab, Markdown export
  - Verify: HighlightExporterTests; open exported .md
- [x] 8. Polish — search/sort, list view, delete book, empty states, shortcuts, app icon
  - Verify: full Success Criteria walkthrough in SPEC.md
