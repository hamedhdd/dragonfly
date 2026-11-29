# Folder Export

After a meeting is settled, Dragonfly writes it as a single Markdown file into a user-selected folder so a notes vault (Obsidian, Logseq), synced directory, or local automation can pick it up immediately. Every platform follows the same filename and frontmatter contract verified by unit tests.

## File Format

`<frontmatter><Markdown body>`: the YAML frontmatter below followed directly by the platform's standard Markdown export body.

```yaml
---
dragonfly: 1
id: "<record id>"
title: "<name>"
started: "<yyyy-MM-ddTHH:mm:ss±hh:mm>"
ended: "<yyyy-MM-ddTHH:mm:ss±hh:mm>"
minutes: <int>
languages: ["<code>", ...]
source: "meeting" | "file"
notes: "final" | "draft" | "none"
tags: ["dragonfly"]
---
```

- Keys appear in this exact order, with `\n` line endings and no trailing spaces. `dragonfly` is the schema version (`1`).
- Every string uses JSON-style double quotes: `\` -> `\\`, `"` -> `\"`, `\n`, `\r`, `\t` escaped as such, characters below `U+0020` escaped as `\u00XX` (lowercase hex), and everything else (including `/` and non-ASCII Unicode) written verbatim. Lists are `[` items joined by `, ` `]`; empty lists are `[]`.
- Timestamps use device local time with numeric UTC offset (`+03:30`, `+00:00`, never `Z`) and no fractional seconds.
- `minutes`: whole minutes of `ended - started`, rounded down.
- `languages`: distinct `srcLang` codes from transcript lines, sorted by Unicode code point.
- `source`: `"file"` when imported from a recording or video (`sourceFile` set), otherwise `"meeting"`.
- `notes`: `"none"` when notes are missing or empty, `"final"` when finalized (`notes.final`), otherwise `"draft"`.
- `name` (also used in the filename): the record's custom title when renamed, else the generated notes title, else the imported filename without extension, else empty. Never a localized generic placeholder title.

## File Name

`<yyyy-MM-dd HHmm>[ <safe name>].md`, using start time in local time. The safe name is normalized by:

1. Replacing `/ \ : * ? " < > | # ^ [ ]` and any character below `U+0020` with a space.
2. Collapsing whitespace runs to a single space and trimming leading/trailing spaces and dots.
3. Truncating to at most 120 UTF-8 bytes on a valid code-point boundary, then trimming trailing spaces and dots again.

An empty safe name yields only the timestamp: `2026-11-28 1400.md`.

Colliding filenames (another record in the index or a pre-existing file Dragonfly did not create) append ` 2`, ` 3`, ... before `.md`. Dragonfly never overwrites files it did not create.

## Write Lifecycle

- A meeting exports once it settles: recording has stopped, it is not currently importing, it has transcript lines, and no final notes pass is running or queued. Without cloud notes, the transcript alone is written (`notes: "none"`) and rewritten if notes are generated later.
- Written records update automatically after subsequent edits (rename, speaker names, regenerated notes); unchanged bytes are not rewritten. Renaming moves the existing file.
- Deleting a record inside Dragonfly leaves the exported Markdown file untouched.
- Pending exports persist in the index and retry at launch, window focus, and next change. Writes run sequentially off the UI thread using atomic write-and-rename where supported.
- "Export previous meetings" queues all settled unexported records and halts cleanly on the first permission error.

## Index File

Stored alongside session records (`FolderExport.json`): records the target folder path, mapped filename per record ID, and pending queue. Selecting a new folder starts a fresh index while keeping previously exported files intact.

## Error Handling

- **Permission denied** (macOS privacy, Windows Controlled Folder Access, revoked Android storage grant): displayed inline in Settings and on the affected record, plus at most one post-meeting system notification until resolved.
- **Folder missing** (unplugged drive or deleted leaf directory): Dragonfly recreates only the final directory when its parent exists; otherwise it surfaces a quiet status message and automatically exports once the folder returns.
