#Requires -Version 7.4
param([string]$ReleaseDirectory = (Join-Path $PSScriptRoot '..'))
$ErrorActionPreference = 'Stop'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('sdts-install-faults-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($testRoot)
$process = $null; $readonlyDirectory = $null; $originalMode = $null
function Hash([string]$Path) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))) }
try {
    $package = Join-Path $testRoot 'package'
    # Copy only the installation payload; Git metadata can be read-only on Windows.
    foreach ($relative in @('Install-Show-DirTreeStats.ps1', 'Show-DirTreeStats.ps1',
            'DirTreeStats/DirTreeStats.psd1', 'DirTreeStats/DirTreeStats.psm1', 'DirTreeStats/DirTreeStats.Engine.cs')) {
        $destination = Join-Path $package $relative
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
        [IO.File]::Copy((Join-Path $ReleaseDirectory $relative), $destination, $false)
    }
    $sourceModule = Join-Path $package 'DirTreeStats/DirTreeStats.psm1'
    $originalModule = [IO.File]::ReadAllText($sourceModule)
    # Slow only the isolated copied package so the race is deterministic.
    [IO.File]::WriteAllText($sourceModule, "Start-Sleep -Seconds 2`n" + $originalModule)
    $directory = Join-Path $testRoot 'concurrent'
    $null = [IO.Directory]::CreateDirectory($directory)
    $profile = Join-Path $directory 'profile.ps1'
    $original = 'function Show-DirTreeStats { "old" }'
    [IO.File]::WriteAllText($profile, $original)
    $si = [Diagnostics.ProcessStartInfo]::new()
    $si.FileName = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
    $si.UseShellExecute = $false; $si.RedirectStandardOutput = $true; $si.RedirectStandardError = $true
    foreach ($arg in @('-NoLogo','-NoProfile','-NonInteractive','-File',(Join-Path $package 'Install-Show-DirTreeStats.ps1'),'-ProfilePath',$profile,'-SkipSessionRefresh')) { $si.ArgumentList.Add($arg) }
    $process = [Diagnostics.Process]::new(); $process.StartInfo = $si; $null = $process.Start()
    $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
    $deadline = [datetime]::UtcNow.AddSeconds(30)
    do {
        $verify = @(Get-ChildItem -Path (Join-Path $directory 'DirTreeStats') -Directory -Force -Filter '.stage-*' -ErrorAction SilentlyContinue | Where-Object { [IO.File]::Exists((Join-Path $_.FullName 'Verify-Install.ps1')) })
        if ($process.HasExited) { throw ('Installer exited before race fixture was prepared: ' + $stderr.GetAwaiter().GetResult()) }
        if ([datetime]::UtcNow -gt $deadline) { throw 'Timed out waiting for isolated stage.' }
        if (-not $verify.Count) { Start-Sleep -Milliseconds 50 }
    } until ($verify.Count)
    $edited = $original + "`n# independently edited while validation runs"
    [IO.File]::WriteAllText($profile, $edited)
    while (-not $process.WaitForExit(500)) { if ([datetime]::UtcNow -gt $deadline) { throw 'Installer did not finish concurrency fixture.' } }
    $out = $stdout.GetAwaiter().GetResult(); $err = $stderr.GetAwaiter().GetResult()
    if ($process.ExitCode -eq 0 -or $err -notmatch 'Concurrent edit detected') { throw "Installer missed concurrent edit. $out $err" }
    if ([IO.File]::ReadAllText($profile) -cne $edited) { throw 'Concurrent edit was overwritten.' }
    if ([IO.File]::Exists((Join-Path $directory 'lazy/Show-DirTreeStats.ps1'))) { throw 'Bootstrap committed despite detected edit.' }
    if (@(Get-ChildItem -LiteralPath (Join-Path $directory 'DirTreeStats') -Force).Count) { throw 'Staging residue remains after concurrent-edit rejection.' }
    Write-Host 'PASS: actual concurrent profile edit during isolated validation was detected and preserved; no active files committed.'
    $process.Dispose(); $process = $null
    [IO.File]::WriteAllText($sourceModule, $originalModule)
    if (-not $IsWindows) {
        # Allow staging/bootstrap writes but deny the profile's final atomic write.
        $readonlyDirectory = Join-Path $testRoot 'commit-failure'
        $null = [IO.Directory]::CreateDirectory((Join-Path $readonlyDirectory 'lazy'))
        $null = [IO.Directory]::CreateDirectory((Join-Path $readonlyDirectory 'DirTreeStats'))
        $profile = Join-Path $readonlyDirectory 'profile.ps1'
        [IO.File]::WriteAllText($profile, $original)
        $originalMode = [IO.File]::GetUnixFileMode($readonlyDirectory)
        [IO.File]::SetUnixFileMode($readonlyDirectory, [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserExecute)
        try { & (Join-Path $package 'Install-Show-DirTreeStats.ps1') -ProfilePath $profile -SkipSessionRefresh; throw 'Expected commit failure did not occur.' }
        catch { if ($_.Exception.Message -notmatch 'denied|permission') { throw } }
        if ([IO.File]::ReadAllText($profile) -cne $original) { throw 'Profile changed after write denial.' }
        if ([IO.File]::Exists((Join-Path $readonlyDirectory 'lazy/Show-DirTreeStats.ps1'))) { throw 'Committed bootstrap was not rolled back after profile write failure.' }
        $records = @(Get-ChildItem -LiteralPath (Join-Path $readonlyDirectory 'DirTreeStats/backups') -Filter 'install-backup.json' -Recurse)
        if ($records.Count -ne 1) { throw 'Failed commit did not preserve its backup record.' }
        $record = Get-Content -LiteralPath $records[0].FullName -Raw | ConvertFrom-Json
        if ($record.State -ne 'RolledBackOrInterrupted') { throw 'Failed commit state not recorded.' }
        Write-Host 'PASS: induced profile write failure rolls back already committed bootstrap and preserves original profile/backup.'
        [IO.File]::SetUnixFileMode($readonlyDirectory, $originalMode)
        $readonlyDirectory = $null
    }
} finally {
    if ($process) { if (-not $process.HasExited) { $process.Kill($true); $process.WaitForExit() }; $process.Dispose() }
    if ($readonlyDirectory -and $null -ne $originalMode) { [IO.File]::SetUnixFileMode($readonlyDirectory, $originalMode) }
    if ([IO.Directory]::Exists($testRoot)) { [IO.Directory]::Delete($testRoot, $true) }
}
