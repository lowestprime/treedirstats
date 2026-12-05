#Requires -Version 7.4
<#
.SYNOPSIS
Installs Show-DirTreeStats 3.1.0 without executing or replacing unrelated profile code.
.DESCRIPTION
Replaces the one existing top-level Show-DirTreeStats function (or this installer's
managed import block). A new profile gets an import block appended. Preserves all
other text, original encoding/BOM, and newline bytes. Validates a staged module
with a tiny fixture in a fresh PowerShell process before updating active files.
The current session is refreshed through the bootstrap, never the whole profile.
.PARAMETER ProfilePath
Profile to update. Defaults to the current user's current-host profile.
.PARAMETER SkipSessionRefresh
Install on disk only; load the command by opening a new terminal afterward.
.EXAMPLE
& ./Install-Show-DirTreeStats.ps1 -WhatIf
.EXAMPLE
& ./Install-Show-DirTreeStats.ps1
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [ValidateNotNullOrEmpty()]
    [string]$ProfilePath = [string]$global:PROFILE.CurrentUserCurrentHost,
    [switch]$SkipSessionRefresh
)

$ErrorActionPreference = 'Stop'
$releaseVersion = '3.1.0'
$beginMarker = '# BEGIN Show-DirTreeStats managed import'
$endMarker = '# END Show-DirTreeStats managed import'

function Get-ByteHash([byte[]]$Bytes) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}
function Get-PathHash([string]$Path) {
    if ([IO.File]::Exists($Path)) { Get-ByteHash ([IO.File]::ReadAllBytes($Path)) }
}
function Read-ProfileFile([string]$Path) {
    [byte[]]$bytes = [byte[]]::new(0)
    if ([IO.File]::Exists($Path)) { $bytes = [IO.File]::ReadAllBytes($Path) }
    $skip = 0
    $encoding = [Text.UTF8Encoding]::new($false, $true)
    if ($bytes.Length -ge 4 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254 -and $bytes[2] -eq 0 -and $bytes[3] -eq 0) {
        $encoding = [Text.UTF32Encoding]::new($false, $true, $true); $skip = 4
    } elseif ($bytes.Length -ge 4 -and $bytes[0] -eq 0 -and $bytes[1] -eq 0 -and $bytes[2] -eq 254 -and $bytes[3] -eq 255) {
        $encoding = [Text.UTF32Encoding]::new($true, $true, $true); $skip = 4
    } elseif ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) {
        $encoding = [Text.UTF8Encoding]::new($true, $true); $skip = 3
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254) {
        $encoding = [Text.UnicodeEncoding]::new($false, $true, $true); $skip = 2
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255) {
        $encoding = [Text.UnicodeEncoding]::new($true, $true, $true); $skip = 2
    }
    try { $content = $encoding.GetString($bytes, $skip, $bytes.Length - $skip) }
    catch { throw 'The profile is not valid UTF-8 or BOM-marked Unicode. Convert it to UTF-8 explicitly before installation; no files were changed.' }
    [pscustomobject]@{ Bytes = $bytes; Text = $content; Encoding = $encoding; Hash = Get-ByteHash $bytes }
}
function Assert-Parseable([string]$Text, [string]$Label, [ref]$Tokens) {
    $parseTokens = $null; $parseErrors = $null
    $ast = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$parseTokens, [ref]$parseErrors)
    if ($parseErrors.Count) { throw "PowerShell parse errors in ${Label}: $($parseErrors.Message -join '; ')" }
    if ($Tokens) { $Tokens.Value = $parseTokens }
    return $ast
}
function Get-ModuleInventory([string]$Directory) {
    $inventory = [ordered]@{}
    foreach ($file in (Get-ChildItem -LiteralPath $Directory -File -Recurse -Force | Sort-Object FullName)) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Module package contains a linked file: $($file.FullName)" }
        $relative = [IO.Path]::GetRelativePath($Directory, $file.FullName).Replace('\', '/')
        $inventory[$relative] = Get-PathHash $file.FullName
    }
    return $inventory
}
function Test-SameInventory($Left, $Right) {
    if ($Left.Count -ne $Right.Count) { return $false }
    foreach ($key in $Left.Keys) { if (-not $Right.Contains($key) -or $Left[$key] -cne $Right[$key]) { return $false } }
    return $true
}
function Write-AtomicBytes([string]$Path, [byte[]]$Bytes) {
    $temporary = Join-Path ([IO.Path]::GetDirectoryName($Path)) ('.sdts-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [IO.File]::WriteAllBytes($temporary, $Bytes)
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temporary, $Path, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $Path) }
    } finally { if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) } }
}
function Save-BackupManifest($Manifest, [string]$Path) {
    $json = ConvertTo-Json -InputObject $Manifest -Depth 8
    Write-AtomicBytes $Path ([Text.UTF8Encoding]::new($false).GetBytes($json + "`n"))
}

# Read-only preflight. In particular, -WhatIf creates no directories or backups.
$provider = $null; $drive = $null
$ProfilePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ProfilePath, [ref]$provider, [ref]$drive)
if ($provider.Name -ne 'FileSystem') { throw 'ProfilePath must name a file-system path.' }
if ([IO.Directory]::Exists($ProfilePath)) { throw 'ProfilePath names a directory; supply the profile script file.' }
$profileDirectory = [IO.Path]::GetDirectoryName($ProfilePath)
$moduleBase = Join-Path $profileDirectory 'DirTreeStats'
$installedModule = Join-Path $moduleBase $releaseVersion
$installedManifest = Join-Path $installedModule 'DirTreeStats.psd1'
$bootstrapPath = Join-Path $profileDirectory 'lazy/Show-DirTreeStats.ps1'
$sourceModule = Join-Path $PSScriptRoot 'DirTreeStats'
$sourceBootstrap = Join-Path $PSScriptRoot 'Show-DirTreeStats.ps1'
foreach ($required in @('DirTreeStats.psd1', 'DirTreeStats.psm1', 'DirTreeStats.Engine.cs')) {
    if (-not [IO.File]::Exists((Join-Path $sourceModule $required))) { throw "Incomplete release: missing DirTreeStats/$required. Extract the complete release ZIP first." }
}
if (-not [IO.File]::Exists($sourceBootstrap)) { throw 'Incomplete release: missing Show-DirTreeStats.ps1 bootstrap.' }
$moduleData = Import-PowerShellDataFile -LiteralPath (Join-Path $sourceModule 'DirTreeStats.psd1')
if ([string]$moduleData.ModuleVersion -ne $releaseVersion) { throw "This installer requires module version $releaseVersion." }
foreach ($scriptFile in (Get-ChildItem -LiteralPath $sourceModule -File -Recurse | Where-Object Extension -in '.ps1', '.psm1')) {
    $null = Assert-Parseable ([IO.File]::ReadAllText($scriptFile.FullName)) $scriptFile.Name
}
$null = Assert-Parseable ([IO.File]::ReadAllText($sourceBootstrap)) 'compatibility bootstrap'
$sourceInventory = Get-ModuleInventory $sourceModule
$moduleExisted = [IO.Directory]::Exists($installedModule)
if ($moduleExisted -and -not (Test-SameInventory $sourceInventory (Get-ModuleInventory $installedModule))) {
    throw "Version $releaseVersion already exists with different contents at '$installedModule'. Immutable release folders are not overwritten. Restore the matching release or use a new version."
}
$profileExisted = [IO.File]::Exists($ProfilePath)
$profile = Read-ProfileFile $ProfilePath
$profileTokens = $null
$ast = Assert-Parseable $profile.Text $ProfilePath ([ref]$profileTokens)
if ($profile.Text.Contains('# SIG # Begin signature block')) { throw 'The profile is signed. Updating it would invalidate its signature; install into an unsigned profile or re-sign it through your existing signing workflow.' }
$newline = if ($profile.Text.Contains("`r`n")) { "`r`n" } else { "`n" }
$escapedBootstrap = $bootstrapPath.Replace("'", "''")
$block = $beginMarker + $newline + ". '$escapedBootstrap'" + $newline + $endMarker
$allDefinitions = @($ast.FindAll({ param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
    $node.Name -imatch '^(?:(?:global|script|local|private):)?Show-DirTreeStats$'
}, $true))
# Only parser-confirmed comment tokens are ownership markers; strings are data.
$starts = @($profileTokens | Where-Object { $_.Kind -eq 'Comment' -and $_.Extent.StartColumnNumber -eq 1 -and $_.Text.TrimEnd() -ceq $beginMarker })
$ends = @($profileTokens | Where-Object { $_.Kind -eq 'Comment' -and $_.Extent.StartColumnNumber -eq 1 -and $_.Text.TrimEnd() -ceq $endMarker })
if ($starts.Count -or $ends.Count) {
    if ($starts.Count -ne 1 -or $ends.Count -ne 1 -or $ends[0].Extent.StartOffset -le $starts[0].Extent.StartOffset -or $allDefinitions.Count) {
        throw 'Ambiguous managed import markers or an additional Show-DirTreeStats function. No profile changes were made.'
    }
    $startOffset = $starts[0].Extent.StartOffset; $endOffset = $ends[0].Extent.EndOffset
    $newText = $profile.Text.Substring(0, $startOffset) + $block + $profile.Text.Substring($endOffset)
} elseif ($allDefinitions.Count -eq 1 -and $ast.EndBlock.Statements -contains $allDefinitions[0]) {
    $definition = $allDefinitions[0]
    $newText = $profile.Text.Substring(0, $definition.Extent.StartOffset) + $block + $profile.Text.Substring($definition.Extent.EndOffset)
} elseif ($allDefinitions.Count -eq 0) {
    $separator = if ($profile.Text.Length -and -not $profile.Text.EndsWith("`n")) { $newline } else { '' }
    $newText = $profile.Text + $separator + $block + $newline
} else {
    throw 'Expected exactly one top-level Show-DirTreeStats definition; nested or duplicate definitions require manual review. No profile changes were made.'
}
$null = Assert-Parseable $newText 'updated profile'
[byte[]]$newProfileBytes = $profile.Encoding.GetPreamble() + $profile.Encoding.GetBytes($newText)
[byte[]]$newBootstrapBytes = [IO.File]::ReadAllBytes($sourceBootstrap)
$changes = [Collections.Generic.List[object]]::new()
foreach ($item in @(
    [pscustomobject]@{ Path = $bootstrapPath; Bytes = $newBootstrapBytes },
    [pscustomobject]@{ Path = $ProfilePath; Bytes = $newProfileBytes }
)) {
    $beforeHash = Get-PathHash $item.Path; $afterHash = Get-ByteHash $item.Bytes
    if ($item.Path -eq $ProfilePath) {
        $expectedProfileHash = if ($profileExisted) { $profile.Hash } else { $null }
        if ($beforeHash -cne $expectedProfileHash) { throw 'The profile changed during preflight. Run the installer again; no files were written.' }
    }
    if ($beforeHash -cne $afterHash) {
        $changes.Add([pscustomobject]@{ Path = $item.Path; Existed = [IO.File]::Exists($item.Path); BeforeHash = $beforeHash; AfterHash = $afterHash; Bytes = $item.Bytes; BackupFile = $null })
    }
}
$changed = -not $moduleExisted -or $changes.Count -gt 0
$action = if ($changed) { 'Validate, back up, and install Show-DirTreeStats 3.1.0; replace only its managed profile entry' } else { 'Verify existing Show-DirTreeStats 3.1.0 installation and refresh the session if requested' }
if (-not $PSCmdlet.ShouldProcess($ProfilePath, $action)) { return }
$backupManifestPath = $null
$stage = $null
$committed = [Collections.Generic.List[object]]::new()
$transaction = $null
try {
    if ($changed) {
        [IO.Directory]::CreateDirectory($moduleBase) | Out-Null
        $stage = Join-Path $moduleBase ('.stage-' + $releaseVersion + '-' + [guid]::NewGuid().ToString('N'))
        [IO.Directory]::CreateDirectory($stage) | Out-Null
        $stageModule = Join-Path $stage 'DirTreeStats'
        [IO.Directory]::CreateDirectory($stageModule) | Out-Null
        foreach ($relative in $sourceInventory.Keys) {
            $destination = Join-Path $stageModule $relative
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destination)) | Out-Null
            [IO.File]::Copy((Join-Path $sourceModule $relative), $destination, $false)
        }
        if (-not (Test-SameInventory $sourceInventory (Get-ModuleInventory $stageModule))) { throw 'Module changed while staging. No active files were replaced.' }
        $verifyPath = Join-Path $stage 'Verify-Install.ps1'
        $verifier = @'
param([string]$ModulePath, [string]$WorkDirectory)
$ErrorActionPreference = 'Stop'
Import-Module -Name $ModulePath -Scope Global -Force
$command = Get-Command DirTreeStats\Show-DirTreeStats -ErrorAction Stop
if ($command.Module.Version -ne [version]'3.1.0') { throw 'Incorrect imported module version.' }
$fixture = Join-Path $WorkDirectory 'fixture'
$null = [IO.Directory]::CreateDirectory((Join-Path $fixture 'a/b'))
[IO.File]::WriteAllBytes((Join-Path $fixture 'root.bin'), [byte[]](1, 2, 3))
[IO.File]::WriteAllBytes((Join-Path $fixture 'a/child.bin'), [byte[]](1, 2, 3, 4, 5))
[IO.File]::WriteAllBytes((Join-Path $fixture 'a/b/deep.bin'), [byte[]](1, 2, 3, 4, 5, 6, 7))
$config = Join-Path $WorkDirectory 'isolated-config.json'
foreach ($run in 1..2) {
    $result = @(Show-DirTreeStats -Path $fixture -Level 0 -PassThru -ConfigPath $config -ErrorAction Stop)
    if ($result.Count -ne 1 -or $result[0].TotalFiles -ne 3 -or $result[0].TotalBytes -ne 15 -or $result[0].DirectFiles -ne 1 -or $result[0].DirectBytes -ne 3) {
        throw "Tiny-fixture verification failed on invocation $run."
    }
}
if (-not (Get-Command Show-DirTreeStats -ErrorAction Stop).Parameters.ContainsKey('PassThru')) { throw 'Command did not remain registered.' }
Write-Output 'PASS: isolated two-invocation, 3-file / 15-byte installation check.'
'@
        [IO.File]::WriteAllText($verifyPath, $verifier, [Text.UTF8Encoding]::new($false))
        $executable = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
        $startInfo = [Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = $executable; $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true; $startInfo.RedirectStandardError = $true
        foreach ($argument in @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $verifyPath, '-ModulePath', (Join-Path $stageModule 'DirTreeStats.psd1'), '-WorkDirectory', $stage)) { $startInfo.ArgumentList.Add($argument) }
        $process = [Diagnostics.Process]::new(); $process.StartInfo = $startInfo; $started = $false
        try {
            $started = $process.Start()
            if (-not $started) { throw 'Could not start an isolated PowerShell verifier.' }
            $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
            $deadline = [datetime]::UtcNow.AddSeconds(120)
            while (-not $process.WaitForExit(500)) { if ([datetime]::UtcNow -gt $deadline) { throw 'Installation verification exceeded its 120-second limit.' } }
            $outputText = $stdout.GetAwaiter().GetResult(); $errorText = $stderr.GetAwaiter().GetResult()
            if ($process.ExitCode -ne 0) { throw "Isolated module validation failed ($($process.ExitCode)). $errorText $outputText" }
            Write-Host $outputText.Trim()
        } finally {
            if ($started -and -not $process.HasExited) { $process.Kill($true); $process.WaitForExit() }
            $process.Dispose()
        }
        # Recheck every target before recording its original bytes.
        foreach ($change in $changes) { if ((Get-PathHash $change.Path) -cne $change.BeforeHash) { throw "Concurrent edit detected: $($change.Path). No active files were replaced." } }
        $backupDirectory = Join-Path $moduleBase ('backups/' + [datetime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        [IO.Directory]::CreateDirectory($backupDirectory) | Out-Null
        $recordedFiles = @()
        for ($index = 0; $index -lt $changes.Count; $index++) {
            $change = $changes[$index]
            if ($change.Existed) {
                $change.BackupFile = Join-Path $backupDirectory ("$index-" + [IO.Path]::GetFileName($change.Path) + '.bak')
                [IO.File]::Copy($change.Path, $change.BackupFile, $false)
                if ((Get-PathHash $change.BackupFile) -cne $change.BeforeHash) { throw "Concurrent edit detected during backup: $($change.Path)." }
            }
            $recordedFiles += [ordered]@{ Path = $change.Path; Existed = $change.Existed; BeforeHash = $change.BeforeHash; AfterHash = $change.AfterHash; BackupFile = $change.BackupFile }
        }
        $transaction = [ordered]@{ SchemaVersion = 1; Tool = 'Show-DirTreeStats'; Version = $releaseVersion; CreatedUtc = [datetime]::UtcNow.ToString('o'); State = 'Prepared'; ProfilePath = $ProfilePath; ModulePath = $installedManifest; Files = $recordedFiles }
        $backupManifestPath = Join-Path $backupDirectory 'install-backup.json'
        Save-BackupManifest $transaction $backupManifestPath
        if (-not $moduleExisted) {
            if ([IO.Directory]::Exists($installedModule)) { throw "Module target appeared during installation: $installedModule. Run the installer again to verify it." }
            [IO.Directory]::Move($stageModule, $installedModule)
        }
        foreach ($change in $changes) {
            if ((Get-PathHash $change.Path) -cne $change.BeforeHash) { throw "Concurrent edit detected before replacement: $($change.Path)." }
            [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($change.Path)) | Out-Null
            Write-AtomicBytes $change.Path $change.Bytes
            $committed.Add($change)
            if ((Get-PathHash $change.Path) -cne $change.AfterHash) { throw "Verification failed after replacing $($change.Path)." }
        }
        $transaction.State = 'Installed'
        Save-BackupManifest $transaction $backupManifestPath
    }
} catch {
    $installFailure = $_
    for ($rollbackIndex = $committed.Count - 1; $rollbackIndex -ge 0; $rollbackIndex--) {
        $change = $committed[$rollbackIndex]
        try {
            if ((Get-PathHash $change.Path) -cne $change.AfterHash) { Write-Warning "Rollback preserved a concurrent edit in '$($change.Path)'. Restore manually from '$backupManifestPath'."; continue }
            if ($change.Existed) { Write-AtomicBytes $change.Path ([IO.File]::ReadAllBytes($change.BackupFile)) }
            else { [IO.File]::Delete($change.Path) }
        } catch { Write-Warning "Rollback could not restore '$($change.Path)': $($_.Exception.Message). Backup: $backupManifestPath" }
    }
    if ($transaction -and $backupManifestPath) {
        try { $transaction.State = 'RolledBackOrInterrupted'; Save-BackupManifest $transaction $backupManifestPath } catch { Write-Warning "Could not update backup metadata: $backupManifestPath" }
    }
    throw $installFailure
} finally {
    if ($stage -and [IO.Directory]::Exists($stage)) { [IO.Directory]::Delete($stage, $true) }
}
$sessionRefreshed = $false
if (-not $SkipSessionRefresh) {
    try { & $bootstrapPath; $sessionRefreshed = $true }
    catch { Write-Warning "Files were installed, but current-session refresh failed: $($_.Exception.Message). Open a new terminal after resolving the import error." }
}
Write-Host $(if ($changed) { "Installed Show-DirTreeStats $releaseVersion." } else { "Show-DirTreeStats $releaseVersion is already installed; no files changed." })
if ($backupManifestPath) { Write-Host "Rollback manifest: $backupManifestPath" }
Write-Host $(if ($sessionRefreshed) { 'Ready: Show-DirTreeStats --help' } else { 'Open a new terminal using the selected profile, then run: Show-DirTreeStats --help' })
[pscustomobject]@{ Version = $releaseVersion; ProfilePath = $ProfilePath; ModulePath = $installedManifest; BackupManifest = $backupManifestPath; Changed = [bool]$changed; SessionRefreshed = $sessionRefreshed }
