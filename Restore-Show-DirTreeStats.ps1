#Requires -Version 7.4
<#
.SYNOPSIS
Restores only profile/bootstrap edits recorded by Install-Show-DirTreeStats.ps1.
.DESCRIPTION
Refuses to overwrite subsequent edits. Verifies backup content before writing.
Retains immutable module files and backups, because another host profile may use
them. Does not execute either the current or restored profile. Open a new terminal
when restoration finishes to load your previous command version.
.EXAMPLE
& ./Restore-Show-DirTreeStats.ps1 -BackupManifest 'C:\...\install-backup.json' -WhatIf
.EXAMPLE
& ./Restore-Show-DirTreeStats.ps1 -BackupManifest 'C:\...\install-backup.json'
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BackupManifest)
$ErrorActionPreference = 'Stop'
function Get-FileDigest([string]$Path) {
    if ([IO.File]::Exists($Path)) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))).ToLowerInvariant() }
}
function Set-ExactFile([string]$Path, [byte[]]$Bytes) {
    $temporary = Join-Path ([IO.Path]::GetDirectoryName($Path)) ('.sdts-restore-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temporary, $Bytes)
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temporary, $Path, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $Path) }
    } finally { if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) } }
}
$BackupManifest = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($BackupManifest)
$record = [IO.File]::ReadAllText($BackupManifest) | ConvertFrom-Json -AsHashtable
if ($record.SchemaVersion -ne 1 -or $record.Tool -cne 'Show-DirTreeStats' -or -not $record.ProfilePath -or $null -eq $record.Files) { throw 'Unrecognized installation backup manifest.' }
$profileDirectory = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($record.ProfilePath))
$bootstrapPath = Join-Path $profileDirectory 'lazy/Show-DirTreeStats.ps1'
$backupDirectory = [IO.Path]::GetDirectoryName($BackupManifest)
$pathComparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
$restore = [Collections.Generic.List[object]]::new()
$retainedSharedBootstrap = $false
$seenPaths = [Collections.Generic.HashSet[string]]::new($(if ($IsWindows) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }))
foreach ($file in $record.Files) {
    $path = [IO.Path]::GetFullPath([string]$file.Path)
    if ((-not $path.Equals([IO.Path]::GetFullPath($record.ProfilePath), $pathComparison) -and -not $path.Equals($bootstrapPath, $pathComparison)) -or -not $seenPaths.Add($path)) { throw "Unexpected or duplicate target in backup manifest: $path" }
    if ($file.AfterHash -cnotmatch '^[a-f0-9]{64}$') { throw "Invalid replacement hash in backup manifest: $path" }
    $beforeBytes = $null
    if ($file.Existed) {
        $backupPath = [IO.Path]::GetFullPath([string]$file.BackupFile)
        if (-not [IO.Path]::GetDirectoryName($backupPath).Equals($backupDirectory, $pathComparison)) { throw "Backup file must be inside this transaction's backup directory: $backupPath" }
        if ($file.BeforeHash -cnotmatch '^[a-f0-9]{64}$' -or (Get-FileDigest $backupPath) -cne $file.BeforeHash) { throw "Missing or corrupted original backup: $backupPath" }
        $beforeBytes = [IO.File]::ReadAllBytes($backupPath)
    } elseif ($file.BeforeHash) { throw "Unexpected original hash for a newly created file: $path" }
    $currentHash = Get-FileDigest $path
    if ($currentHash -ceq $file.BeforeHash) { continue }
    if ($currentHash -cne $file.AfterHash) { throw "Restoration refused because '$path' changed after installation. Your edits were preserved; compare it with '$($file.BackupFile)' manually." }
    if ($path.Equals($bootstrapPath, $pathComparison)) {
        $importLine = ". '" + $bootstrapPath.Replace("'", "''") + "'"
        foreach ($candidate in (Get-ChildItem -LiteralPath $profileDirectory -File -Filter '*.ps1' -Force)) {
            if ($candidate.FullName.Equals([IO.Path]::GetFullPath($record.ProfilePath), $pathComparison)) { continue }
            try { $otherProfileText = [IO.File]::ReadAllText($candidate.FullName) }
            catch { $retainedSharedBootstrap = $true; break }
            if ($otherProfileText.Contains('# BEGIN Show-DirTreeStats managed import') -and ($otherProfileText.IndexOf($importLine, $pathComparison) -ge 0)) {
                $retainedSharedBootstrap = $true; break
            }
        }
        if ($retainedSharedBootstrap) { Write-Warning 'Retained the shared bootstrap because another profile references it (or could not be read).'; continue }
    }
    $restore.Add([pscustomobject]@{ Path = $path; Existed = [bool]$file.Existed; BeforeBytes = $beforeBytes; BeforeHash = $file.BeforeHash; AfterHash = $file.AfterHash; CurrentBytes = [IO.File]::ReadAllBytes($path) })
}
if ($restore.Count -eq 0) { Write-Host 'No applicable file changes remain; the transaction is already restored or its bootstrap is shared.'; return }
if (-not $PSCmdlet.ShouldProcess($record.ProfilePath, 'Restore this installation transaction after checking all file and backup hashes')) { return }
$completed = [Collections.Generic.List[object]]::new()
try {
    # Revert the importing profile before the bootstrap it references.
    for ($index = $restore.Count - 1; $index -ge 0; $index--) {
        $item = $restore[$index]
        if ((Get-FileDigest $item.Path) -cne $item.AfterHash) { throw "Concurrent edit detected before restoring $($item.Path)." }
        if ($item.Existed) { Set-ExactFile $item.Path $item.BeforeBytes }
        else { [IO.File]::Delete($item.Path) }
        $completed.Add($item)
        if ((Get-FileDigest $item.Path) -cne $item.BeforeHash) { throw "Restored-file verification failed: $($item.Path)." }
    }
} catch {
    $restoreFailure = $_
    for ($index = $completed.Count - 1; $index -ge 0; $index--) {
        $item = $completed[$index]
        try {
            if ((Get-FileDigest $item.Path) -ceq $item.BeforeHash) { Set-ExactFile $item.Path $item.CurrentBytes }
            else { Write-Warning "Preserved a concurrent edit during restoration rollback: $($item.Path)." }
        } catch { Write-Warning "Could not reverse an interrupted restoration of '$($item.Path)': $($_.Exception.Message)." }
    }
    throw $restoreFailure
}
Write-Host "Restored this transaction's profile/bootstrap edits. Module files and backups were retained."
Write-Host 'Open a new terminal to load the restored profile; this running session was not reloaded.'
[pscustomobject]@{ Restored = $true; ProfilePath = $record.ProfilePath; BackupManifest = $BackupManifest; RestoredFiles = $restore.Count; RetainedSharedBootstrap = $retainedSharedBootstrap }
