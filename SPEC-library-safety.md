# Spec Delta: Library Safety

Status: built, awaiting review (Checkpoint B)

## Objective
Highlights and notes exist only in Shelf's database. Protect them with backup and restore, safe upgrades and a recovery path, and stop accidental duplicate imports.

## Current Behavior
See [SPEC.md](SPEC.md). The database opens without a versioned schema, the app crashes if it cannot open, there is no backup, and importing the same PDF twice creates two books.

## New Behavior
1. **Versioned schema.** Today's models become schema V1, with a migration plan for later versions. No fields change.
2. **Recovery screen.** If the database cannot open, Shelf shows the reason with Restore from Backup, Show in Finder and Quit. It never deletes or resets the database.
3. **Back up.** File > Back Up Library… writes one backup containing the PDFs, covers, a consistent copy of the database and a manifest (format version, date, counts). The search index is left out because it can be rebuilt. MCP settings are left out because they name commands that run on the Mac.
4. **Restore.** File > Restore Library… checks the backup, confirms, and swaps it in at the next launch. The old library folder is kept aside, never deleted. MCP settings stay as they are.
5. **Duplicates.** Importing a PDF identical to one in the library offers Skip or Import Anyway. Files are compared by size, then SHA-256, so no new field is needed.

## Success Criteria
- A store written by the unversioned build opens with all books, sections, highlights and bookmarks.
- A damaged store shows the recovery screen and is left untouched.
- Back up then restore gives the same counts and the same PDF bytes.
- A damaged, incomplete or newer-format backup is refused, and the current library is unchanged.
- If a restore fails partway, the previous library is put back.
- A renamed copy of an imported PDF is detected; a different PDF of the same size is not.

## Boundaries
Inherits SPEC.md. Tests and manual checks use temporary libraries, never the real one.

## Out of Scope (Deferred)
- Automatic or scheduled backups.
- Merging a backup into an existing library.
