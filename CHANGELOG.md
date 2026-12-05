# Changelog

## 3.1.0 — 2026-12-04

First public release of TreeDirStats.

### Added

- Ocean, Sunset, and Mono terminal palettes, semantic size/status colors, and Auto/Unicode/Nerd/None directory icons.
- Markdown, text, CSV, and JSON export formats generated from one scan, with current/saved/explicit output destinations.
- Portable custom output stems and descriptive generated filenames with UTC timestamps; grouped collision suffixes keep multi-format reports together.
- Complete text/Markdown labels independent of terminal clipping; Markdown-safe labels and explicit report scope.
- Export `-WhatIf`/`-Confirm`, information-stream receipts, and `-ExportOnly` for report-oriented workflows.
- Public command reference, release builder, checksums, and Windows/Ubuntu continuous integration.

### Preserved from development version 3.0.0

- Persistent module registration that survives repeated invocations and caller script scopes.
- Iterative compiled metadata scanning, deterministic sibling/root sorting, own-directory and newest-file date sorts.
- Independent display/scan depth, per-parent Top limits, explicit exclusions, progress, and typed pipeline records.
- Distinct partial and filtered status, UTC metadata, logical byte accounting, and no following of descendant reparse points.
- Validated JSON defaults, versioned help, targeted profile installation, and hash-checked restoration.

### Reliability

- Validate output options before scanning; stage export content and refuse overwriting existing reports.
- Keep write failures distinct from filename collisions and clean up owned temporary output.
- Preserve raw data in machine-readable exports; visibly escape control characters in human-readable reports.
- Keep export result suppression and information/warning streams consistent with PowerShell pipelines.
