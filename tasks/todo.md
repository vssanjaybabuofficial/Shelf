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

# V1.1 — Reading Companion (SPEC-ai-companion.md, branch feat/ai-reading-companion)

- [x] 1. Delta spec, SPEC.md backlog, task list
- [x] 2. CompanionContext + CompanionAvailability (pure logic) with tests
  - Verify: CompanionContextTests green
- [x] 3. CompanionEngine: on-device LanguageModelSession, streaming, chunked summaries, cancellation
  - Verify: build passes with zero warnings
- [x] 4. CompanionModel + CompanionPanel, inspector mode switch, toolbar ✨ and Companion menu
  - Verify: manual — panel opens with ⇧⌘A, actions stream
- [x] 5. Explain/Define in context menu, Save as Note, Copy
  - Verify: manual — saved note persists across relaunch and appears in export
- [x] 6. Fold delta into SPEC.md (V1.1), final build + tests, push branch

# V1.2 — MCP Servers + voice via MCP (SPEC-mcp-servers.md, branch feat/mcp-servers)

- [x] 1. Delta spec, SPEC.md pointer, task list
- [x] 2. JSONValue, MCPClient (JSON-RPC), MCPTransport, SSEParser with mock-transport tests
- [x] 3. StdioTransport + HTTPTransport with tests
- [x] 4. MCPServerConfig, MCPConfigStore (Keychain secrets), JSON importer, MCPServerManager
- [x] 5. Settings TabView: MCP Servers tab (list, editor, paste JSON, test connection)
- [x] 6. JSONSchemaConverter, MCPModelTool, ToolApproval, companion Ask with tools
- [x] 7. Voice: VoiceArgumentResolver, Voice settings, read aloud + dictate buttons, mic usage string
- [x] 8. Fold delta into SPEC.md (V1.2), final build + tests

# V1.3 — Search, safety, themes (details and checks in tasks/plan.md)

- [x] 1. Specs, plan and task list
- [x] 2. Search index and query
- [x] 3. Background indexing
- [x] 4. Results in the library
- [x] 5. Jump to result
- [ ] Checkpoint A: tests green, zero warnings, user review
- [ ] 6. Versioned schema
- [ ] 7. Recovery screen
- [ ] 8. Back up
- [ ] 9. Restore
- [ ] 10. Duplicate warning
- [ ] Checkpoint B: tests green, user does one backup and restore
- [ ] 11. Theme trial
- [ ] 12. Themes
- [ ] 13. Focus mode
- [ ] Checkpoint C: full tests, SPEC.md V1.3, README.md
