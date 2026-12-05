# TreeDirStats v3.1.0

The first public release brings `Show-DirTreeStats` to a versioned PowerShell module with sorted directory trees, exact logical byte/file totals, configurable defaults, semantic color themes, and exports from a single scan.

## What you can do

- Sort explicitly selected roots and children by **size, file count, name, modified date, created date, newest descendant file, or immediate-file totals**.
- Choose Ocean, Sunset, or Mono colors; add Unicode or Nerd Font icons, aligned columns, and relative-size bars.
- Export **Markdown, text, CSV, and JSON** to the current folder, a saved destination, or an explicitly chosen directory. Human-readable names include scan settings and UTC capture time. Existing reports are never overwritten.
- Keep terminal clipping separate from complete report labels. Preserve exact fields with `-PassThru`, CSV, and JSON.
- Configure defaults through validated JSON and inspect all options using bare `Show-DirTreeStats`, `--help`, or `Get-Help`.
- Install with a targeted profile update, a tiny fresh-process validation, backups, and hash-checked restoration.

## Download and install

Choose **`Show-DirTreeStats-3.1.0.zip`** for installation. It contains the module, installer, restoration tool, documentation, and tests at the ZIP root. **`treedirstats-v3.1.0-source.zip`** contains the same public source under a `treedirstats/` directory. **`SHA256SUMS.txt`** lists both ZIP checksums; each archive also contains an internal file manifest.

Requires **PowerShell 7.4+ (`pwsh`)**. Extract the ZIP into its own folder and run:

```powershell
& ./Install-Show-DirTreeStats.ps1 -WhatIf
$installation = & ./Install-Show-DirTreeStats.ps1
Show-DirTreeStats --help
Show-DirTreeStats . -Level 1 -SortBy Size -Header -Bar -Export Markdown,Text
```

The installer refreshes the command in the current session without rerunning the full profile. Open another terminal to verify startup registration. Existing 3.0.0 JSON preferences are retained.

## Accuracy and scope

`-Level` and `-Top` control displayed/exported rows; **`-ScanDepth` and exclusions change coverage**. Partial and filtered results are explicitly labeled. Bytes are logical file lengths, not disk allocation or reclaimable space. Descendant reparse points are skipped; live scans are not atomic filesystem snapshots.

CSV/JSON preserve raw names; human-readable reports escape control characters and contain no terminal styling. A CSV path that resembles a spreadsheet formula remains data and should be imported as text.

The repository includes Windows/Ubuntu CI for the regression, export/visual, installer, and fault suites. Check the workflow for the release commit for platform results. No performance multiplier is claimed for an arbitrary filesystem.

See the [README](https://github.com/lowestprime/treedirstats#readme) for configuration, all workflows, and restoration.
