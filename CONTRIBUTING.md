# Contributing

Use a small synthetic directory tree to reproduce an issue. Include the PowerShell version, operating system, exact command, effective settings (`-ShowConfig` with private paths removed), and expected/observed counts. Keep private inventories, credentials, and unrelated profile content out of public reports.

## Run the release checks

From the repository root in PowerShell 7.4+:

```powershell
pwsh -NoProfile -File ./scripts/Test-Release.ps1
```

The component suites are:

```powershell
pwsh -NoProfile -File ./Test-Show-DirTreeStats.ps1 -FreshProcess
pwsh -NoProfile -File ./tests/Test-Export-Visual.ps1
pwsh -NoProfile -File ./tests/Test-Show-DirTreeStats-Installer.ps1
pwsh -NoProfile -File ./tests/Test-Show-DirTreeStats-InstallerFaults.ps1
```

Tests must isolate configuration and use temporary fixtures. Installer tests must target synthetic profiles. Report skipped platform capabilities explicitly; a skipped test is not a passed test.

## Compatibility expectations

- Preserve the distinction between `Level`, `Top`, and `ScanDepth` and between `Incomplete` and `HasExclusions`.
- Never silently present unscanned or unreadable content as a complete total.
- Keep `-PassThru` success output free of display strings. Respect PowerShell information, warning, and error streams.
- Do not add persistent caches, parallel traversal, external utilities, or file-content reads without evidence for the changed behavior and costs.
- Preserve safe terminal/report rendering without altering raw object values.
- Update `--help`, comment-based `Get-Help`, the command reference, and examples when changing user-facing options.
- Retain isolated first/second invocation and fresh-process registration coverage.
- Use a new version for a published code change; installed version folders and release assets are immutable.

Build release archives with `./scripts/Build-Release.ps1`. The build packages explicit project paths and produces SHA-256 manifests. Do not add captured user scans or local credentials to a release. See [PUBLISHING.md](PUBLISHING.md) for the maintainer workflow.
