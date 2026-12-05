#requires -Version 7.4
<#
.SYNOPSIS
Build complete, reproducible release ZIPs and SHA-256 manifests from public files.
.DESCRIPTION
No dependencies are downloaded. Does not install a profile or publish to GitHub.
ZIP entries have stable ordering and timestamps; sources are copied without text conversion.
.PARAMETER SourceCommit
Optional exact 40-character Git commit to record in RELEASE-METADATA.json.
#>
[CmdletBinding()]
param(
    [string]$SourceDirectory = (Split-Path -Parent $PSScriptRoot),
    [string]$OutputDirectory,
    [ValidatePattern('^[a-fA-F0-9]{40}$')][string]$SourceCommit
)
$ErrorActionPreference = 'Stop'
$SourceDirectory = [IO.Path]::GetFullPath($SourceDirectory)
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $SourceDirectory 'dist' }
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
$files = @(& (Join-Path $SourceDirectory 'scripts/Get-ReleaseFiles.ps1') -SourceDirectory $SourceDirectory)
$manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $SourceDirectory 'DirTreeStats/DirTreeStats.psd1')
$version = [version]$manifest.ModuleVersion
if ($version.Build -lt 0 -or $version.Revision -ge 0) { throw 'Release versions must contain exactly major.minor.patch.' }
$utf8 = [Text.UTF8Encoding]::new($false)
$entries = [Collections.Generic.SortedDictionary[string,byte[]]]::new([StringComparer]::Ordinal)
foreach ($file in $files) { $entries.Add($file, [IO.File]::ReadAllBytes((Join-Path $SourceDirectory $file))) }
$metadata = [ordered]@{ Product = 'TreeDirStats'; Version = $version.ToString(); SourceCommit = $SourceCommit; Repository = 'https://github.com/lowestprime/treedirstats' }
$entries.Add('RELEASE-METADATA.json', $utf8.GetBytes(($metadata | ConvertTo-Json -Compress) + "`n"))
$hashLines = foreach ($entry in $entries.GetEnumerator()) {
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($entry.Value)).ToLowerInvariant()
    "$hash  $($entry.Key)"
}
$entries.Add('SHA256SUMS.txt', $utf8.GetBytes(($hashLines -join "`n") + "`n"))
$null = [IO.Directory]::CreateDirectory($OutputDirectory)
$packages = @(
    @{ Name = "Show-DirTreeStats-$version.zip"; Prefix = '' },
    @{ Name = "treedirstats-v$version-source.zip"; Prefix = 'treedirstats/' }
)
$artifacts = [Collections.Generic.List[object]]::new()
foreach ($package in $packages) {
    $destination = Join-Path $OutputDirectory $package.Name
    $temporary = Join-Path $OutputDirectory ('.build-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        $stream = [IO.File]::Open($temporary, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $archive = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create, $true, $utf8)
            try {
                foreach ($entry in $entries.GetEnumerator()) {
                    $item = $archive.CreateEntry($package.Prefix + $entry.Key, [IO.Compression.CompressionLevel]::Optimal)
                    $item.LastWriteTime = [DateTimeOffset]::new(1980, 1, 1, 0, 0, 0, [TimeSpan]::Zero)
                    $item.ExternalAttributes = 0
                    $entryStream = $item.Open()
                    try { $entryStream.Write($entry.Value, 0, $entry.Value.Length) } finally { $entryStream.Dispose() }
                }
            } finally { $archive.Dispose() }
            $stream.Flush($true)
        } finally { $stream.Dispose() }
        # A ZIP is not delivered until it can be reopened and every entry verified.
        $check = [IO.Compression.ZipFile]::OpenRead($temporary)
        try {
            if ($check.Entries.Count -ne $entries.Count) { throw 'Archive entry count mismatch.' }
            foreach ($entry in $check.Entries) {
                $relative = $entry.FullName.Substring($package.Prefix.Length)
                if (-not $entries.ContainsKey($relative)) { throw "Unexpected archive entry: $relative" }
                $entryStream = $entry.Open()
                try { $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($entryStream)) }
                finally { $entryStream.Dispose() }
                $expected = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($entries[$relative]))
                if ($actual -cne $expected) { throw "Archive content mismatch: $relative" }
            }
        } finally { $check.Dispose() }
        [IO.File]::Move($temporary, $destination, $true)
        $digest = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash.ToLowerInvariant()
        $artifacts.Add([pscustomobject]@{ Name = $package.Name; Path = $destination; SHA256 = $digest; Bytes = [IO.FileInfo]::new($destination).Length; Entries = $entries.Count })
    } finally { if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) } }
}
$checksumPath = Join-Path $OutputDirectory 'SHA256SUMS.txt'
$checksumTemp = Join-Path $OutputDirectory ('.checksum-' + [guid]::NewGuid().ToString('N') + '.tmp')
try {
    [IO.File]::WriteAllText($checksumTemp, (($artifacts | ForEach-Object { "$($_.SHA256)  $($_.Name)" }) -join "`n") + "`n", $utf8)
    [IO.File]::Move($checksumTemp, $checksumPath, $true)
} finally { if ([IO.File]::Exists($checksumTemp)) { [IO.File]::Delete($checksumTemp) } }
$artifacts.Add([pscustomobject]@{ Name = 'SHA256SUMS.txt'; Path = $checksumPath; SHA256 = (Get-FileHash -LiteralPath $checksumPath -Algorithm SHA256).Hash.ToLowerInvariant(); Bytes = [IO.FileInfo]::new($checksumPath).Length; Entries = 0 })
$artifacts
