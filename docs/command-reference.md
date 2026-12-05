# Command reference — Show-DirTreeStats 3.1.0

`Show-DirTreeStats` is the single exported module command. The installer, restore, test, build, and publishing scripts are separate maintenance entry points.

```powershell
Show-DirTreeStats
Show-DirTreeStats --help
Get-Help Show-DirTreeStats -Full
Get-Help Show-DirTreeStats -Examples
Get-Help Show-DirTreeStats -Parameter '*'
Show-DirTreeStats -ShowConfig
```

The first two forms show the installed version and organized usage without scanning. `-ShowConfig` reports resolved defaults and their sources. Defaults below are built-ins, before saved settings or PowerShell parameter defaults are applied.

## Scan and coverage

| Parameter | Built-in default | Meaning |
|---|---|---|
| `-Path <string[]>` | No scan path | Literal directories; first positional argument; alias `-LiteralPath`. `.` means current directory. Explicit paths are required for scanning |
| `-Level <int>` | Unlimited | Maximum displayed/exported depth; root is 0. Does not limit recursive totals |
| `-ScanDepth <int>` | Unlimited | Maximum traversal depth; root is 0. Child subtrees beyond this boundary are counted as skipped and mark totals partial |
| `-ExcludeDirectory <string[]>` | Empty | Skip matching descendant directory basenames and their subtrees |
| `-ExcludeFile <string[]>` | Empty | Skip matching file basenames |
| `-FailOnError` | Off | Terminate on the first filesystem error; otherwise accumulate errors and report incomplete totals |
| `-ShowErrors` | Off | Emit up to 20 filesystem error samples on the warning stream |
| `-ShowProgress` | Off | Throttled counts and elapsed time; `-ShowP` remains a valid abbreviation |

Depths accept integers from 0 to 2,147,483,647. Unlimited is represented internally by the maximum value. `-ScanDepth 0` still examines root entries and counts immediate files; it does not enter child directories.

Exclusions use case-insensitive simple wildcard patterns: `*` and `?`, with backslash escaping; square brackets are literal. Match directory or file names, not paths. For example, `-ExcludeDirectory '.git','.venv*'`. Excluded roots are not automatically removed: explicit roots are intentional scan selections.

## Sorting and selection

| Parameter | Default | Values and semantics |
|---|---|---|
| `-SortBy <string>` | `Name` | `Name`, `Size`, `Files`, `Modified`, `Created`, `NewestFile`, `DirectSize`, `DirectFiles`, `None` |
| `-Order <string>` | `Auto` | `Ascending`, `Descending`, or `Auto`: Name ascending, numeric/date keys descending |
| `-Top <int>` | `0` (all) | Display/export the first N children **per parent**, after sorting; totals include omitted children; explicit roots remain |

`Size`/`Files` use recursive totals. `DirectSize`/`DirectFiles` use immediate files only. `Modified`/`Created` are the directory's own timestamps. `NewestFile` is the maximum last-write timestamp of counted files, including descendants. Missing newest-file timestamps sort last in either direction. `None` leaves filesystem enumeration order unchanged.

Sibling groups and explicitly selected roots use the same sort settings. Ties resolve by case-insensitive name, exact name, and path. `Top` does not perform a global ranking of unrelated directory levels.

```powershell
Show-DirTreeStats 'C:\projects','D:\archive' -Level 0 -SortBy Size
Show-DirTreeStats . -Level 1 -SortBy Modified -Order Ascending
Show-DirTreeStats . -Level 2 -SortBy Files -Top 10
```

## Terminal presentation

| Parameter | Default | Meaning |
|---|---|---|
| `-View Tree\|Table` | `Tree` | Hierarchical tree or indented table; table always shows headings |
| `-Header` | Off | Add aligned headings to the tree |
| `-Bar` | Off | Relative size bar and percentage of the containing directory |
| `-Units IEC\|SI` | `IEC` | Binary KiB/MiB/GiB (1024) or decimal kB/MB/GB (1000) |
| `-Color Auto\|Always\|Never` | `Auto` | Automatic terminal checks, explicit styling, or no added ANSI styling |
| `-Theme Ocean\|Sunset\|Mono` | `Ocean` | Terminal palette; does not change scan results |
| `-Icons Auto\|Unicode\|Nerd\|None` | `Auto` | Automatic/basic Unicode markers, Nerd Font folder glyphs, or no icons |
| `-Ascii` | Off | ASCII branches, bars, and ellipses; graphical icons disabled |
| `-Width <int>` | `0` | Automatic terminal width, or 40–4096 columns; fallback width is 120 |
| `-FullName` | Off | Disable display clipping; long lines may extend beyond the viewport |
| `-Summary` | Off | Counts, elapsed scan/initialization time, throughput, and policy omission totals |
| `-PassThru` | Off | Emit exact typed objects instead of formatted text |

Date columns appear when sorting by a date; table view uses modified time otherwise. Narrow terminal widths drop optional bar/date columns first. Terminal cell width is conservative for common CJK/emoji characters; exact rendering still depends on the font and host. Control/format characters in labels are shown visibly rather than interpreted by the terminal.

`-Color Auto` checks virtual-terminal support, output redirection, pipeline position, `NO_COLOR`, `TERM=dumb`, and `$PSStyle.OutputRendering`. Explicit `-Color Always` asks the command to emit styling; the host may still apply its own rendering policy. `-Icons Auto` adds Unicode icons only when color rendering is active. Use `-Color Never -Icons None` for simple captured output, or built-in exports for full report labels.

Summary text uses the information stream with `-PassThru` or `-ExportOnly`; otherwise it accompanies the text view. Color/summary/version banners never become `ResultRow` objects.

## Export files

| Parameter | Default | Meaning |
|---|---|---|
| `-ExportFormat <string[]>` | Empty | One or more `Markdown`, `Text`, `Csv`, `Json`; alias `-Export` |
| `-OutputDirectory <string>` | Current directory | Filesystem destination; can be saved as a default; created when necessary |
| `-OutputName <string>` | Generated | Portable filename stem, 1–110 characters, without extension or directory separators; not a saved default |
| `-ExportOnly` | Off | Save exports without emitting displayed rows or pipeline objects |

Generated stems use `dir-tree_{root}_by-{sort}_L{level}_{scan}_{UTC timestamp}`. Multiple roots use a descriptive root-count slug. An unlimited display uses `Lall`; an unlimited scan uses `full`. Requested formats share the basename and any collision suffix. A collision never authorizes overwriting an existing file.

Exports contain the selected directory rows, with totals from the same scan. Markdown/text labels are untruncated and contain no terminal styling. CSV/JSON preserve raw path/name fields; JSON escapes control characters using its normal serialization. CSV can retain unusual control or formula-like source names. Import untrusted name/path columns as text in spreadsheet software.

`-OutputName` and `-ExportOnly` require active export formats. Supplying `-OutputDirectory` on a scan also requires formats; use `-SaveDefaults -OutputDirectory ...` to save a destination separately. `-WhatIf` skips scanning and writing. `-Confirm` gates the export batch. Receipts use the information stream; `-InformationAction SilentlyContinue` suppresses them.

```powershell
Show-DirTreeStats . -Level 1 -Export Markdown,Text
Show-DirTreeStats . -Level 1 -Export Csv,Json -OutputDirectory ./reports -ExportOnly
Show-DirTreeStats . -Export Text -OutputName weekly-inventory -WhatIf
```

## Help, version, and configuration

| Parameter | Meaning |
|---|---|
| `-Help`, `-h`, `--help` | Versioned, organized usage; no scan or engine compilation |
| `-Version`, `--version` | Installed version; no scan or engine compilation |
| `-ShowConfig` | Effective defaults, their sources, version, settings path, and existence |
| `-SaveDefaults` | Save only supplied configurable settings; no scan |
| `-ResetDefaults` | Remove this tool's settings file and return built-ins; no scan |
| `-ConfigPath <string>` | Override settings location for this call; takes precedence over `DIRTREESTATS_CONFIG` |
| `-WhatIf`, `-Confirm` | Preview/gate configuration or export writes; `-WhatIf` also prevents scanning |

Only `--help` and `--version` use double-dash syntax. Use PowerShell `-Parameter` syntax for all other options. Prefix a literal directory name beginning with `--` with `./` to avoid its being treated as an option token.

Settings operations cannot be combined with a scan path or with one another. Configuration contains `SchemaVersion: 1` and a `Defaults` object; unknown keys and invalid values are rejected. The default locations are `%LOCALAPPDATA%\DirTreeStats\settings.json` on Windows and `$XDG_CONFIG_HOME/DirTreeStats/settings.json` or `~/.config/DirTreeStats/settings.json` elsewhere.

All scan/presentation settings in the tables can be saved except `Path` and `PassThru`. `ExportFormat` and `OutputDirectory` can be saved; `OutputName` and `ExportOnly` cannot. Help, version, configuration-operation flags, and common PowerShell parameters are not saved settings. Explicit values override saved values. Use `:$false` to override a saved switch and `@()` to clear saved exclusion/export arrays.

```powershell
Show-DirTreeStats -SaveDefaults -SortBy Modified -Level 1 -Header
Show-DirTreeStats -SaveDefaults -OutputDirectory 'C:\Reports\Trees'
Show-DirTreeStats -SaveDefaults -ExportFormat @()
Show-DirTreeStats . -Header:$false
Show-DirTreeStats -ShowConfig | Format-List
Show-DirTreeStats -ResetDefaults
```

## Structured result fields

`-PassThru`, CSV, and JSON expose the following fields. Presentation-only omitted-row markers are not records.

| Group | Fields | Meaning |
|---|---|---|
| Identity | `Version`, `Path`, `Name`, `RootPath`, `ParentPath`, `Depth` | Full identity and hierarchy. Root depth is zero; root parent is null |
| Immediate files | `DirectFiles`, `DirectBytes` | Included files immediately inside this directory |
| Recursive files | `TotalFiles`, `TotalBytes` | Included immediate and descendant files |
| Directories | `DirectDirectories`, `TotalDirectories` | Discovered non-excluded, non-link directory entries; recursive count excludes the root and includes discovered entries at a scan boundary |
| Directory dates | `LastWriteTimeUtc`, `CreationTimeUtc` | Own-directory timestamps |
| File date | `NewestFileTimeUtc` | Latest modified time among counted files; null if none |
| Errors/depth | `Incomplete`, `Truncated`, `ScanErrors`, `SkippedDirectories` | `Incomplete = errors or truncation`; `Truncated = skipped subtrees > 0` |
| Policy omissions | `ExcludedDirectories`, `ExcludedFiles`, `SkippedReparsePoints`, `HasExclusions` | `HasExclusions` is true when any filter/reparse count is nonzero |
| Linked root | `IsReparsePointRoot` | Explicitly selected root has the reparse-point attribute |
| Presentation | `OmittedChildren`, `PercentOfParent` | Children omitted by `Top`; bytes as percentage of the containing directory (zero for zero-byte parent) |
| Timing | `ScanStartedUtc`, `ScanCompletedUtc` | Whole-invocation scan observation interval |

Counts and bytes use 64-bit integers with checked arithmetic. Do not sum every row's `TotalBytes` to derive a grand total: ancestors already include descendants. Root totals are independent; overlapping roots count their shared paths independently.

## Accuracy policy

All included files contribute their logical length, irrespective of physical allocation or hard-link identity. Hidden/system entries are included. Every descendant reparse point is skipped, including reparse-backed files; explicit linked roots are permitted. Directory and file exclusions are counted, not enumerated recursively to estimate omitted content. `Level` and `Top` do not change totals; `ScanDepth` and exclusions do.

Created-time semantics depend on the platform. .NET may substitute the oldest available timestamp when creation time is unavailable, as documented for [`FileSystemEntry`](https://learn.microsoft.com/dotnet/api/system.io.enumeration.filesystementry). Filesystem enumeration reads live metadata, so additions, deletions, or modifications during a scan can affect the result. No scan result is a filesystem snapshot or a forensic completeness guarantee.

Errors and depth omissions propagate to ancestors. Filters/reparse skips propagate independently. To inspect the actual policy omissions without rescanning for each column, capture `-PassThru` once and inspect the root record.

```powershell
$root = Show-DirTreeStats . -Level 0 -PassThru
$root | Select-Object TotalFiles, TotalBytes, Incomplete, Truncated, ScanErrors,
    ExcludedDirectories, ExcludedFiles, SkippedReparsePoints
```

## Standard PowerShell streams

Common parameters such as `-ErrorAction`, `-WarningAction`, `-InformationAction`, `-Verbose`, and their variable counterparts retain their PowerShell meanings. Information/warning streams stay separate from success output unless you explicitly merge them, for example with `6>&1` or `*>&1`.

`-FailOnError` controls scanner behavior; `-ErrorAction Stop` cannot turn successfully reported partial results into a full scan. `-WarningAction SilentlyContinue` hides warnings but does not change `Incomplete` or restore omitted data.
