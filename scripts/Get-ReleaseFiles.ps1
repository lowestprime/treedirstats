#requires -Version 7.4
# Explicit public-source inventory. New files must be deliberately added here.
[CmdletBinding()]
param([string]$SourceDirectory = (Split-Path -Parent $PSScriptRoot))
$files = @(
    '.gitattributes', '.gitignore', '.github/workflows/ci.yml',
    'DirTreeStats/DirTreeStats.psd1', 'DirTreeStats/DirTreeStats.psm1', 'DirTreeStats/DirTreeStats.Engine.cs',
    'Install-Show-DirTreeStats.ps1', 'Restore-Show-DirTreeStats.ps1', 'Show-DirTreeStats.ps1',
    'Test-Show-DirTreeStats.ps1', 'Publish-Treedirstats.ps1',
    'docs/command-reference.md', 'docs/Generate-Preview.ps1', 'docs/terminal-preview.svg',
    'README.md', 'CHANGELOG.md', 'RELEASE_NOTES.md', 'LICENSE', 'CONTRIBUTING.md', 'SECURITY.md', 'PUBLISHING.md',
    'tests/Test-Export-Visual.ps1', 'tests/Test-Show-DirTreeStats-Installer.ps1',
    'tests/Test-Show-DirTreeStats-InstallerFaults.ps1', 'tests/Benchmark-Show-DirTreeStats.ps1',
    'tests/fixtures/Show-DirTreeStats.v2.ps1',
    'scripts/Get-ReleaseFiles.ps1', 'scripts/Build-Release.ps1', 'scripts/Test-Release.ps1',
    'scripts/GitHub-ReleaseHelpers.ps1', 'scripts/Publish-GitHubRelease.ps1'
)
foreach ($relative in $files) {
    $path = Join-Path $SourceDirectory $relative
    if (-not [IO.File]::Exists($path)) { throw "Required release file is missing: $relative" }
    if (([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Release sources must be regular files: $relative" }
}
[Array]::Sort($files, [StringComparer]::Ordinal)
$files
