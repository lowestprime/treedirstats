#requires -Version 7.4
<#
.SYNOPSIS
Run all release gates in isolated processes with small temporary fixtures.
#>
[CmdletBinding()]
param([string]$SourceDirectory = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$powerShell = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
$cases = @(
    @{ Name = 'Core regressions, twice in fresh processes'; File = 'Test-Show-DirTreeStats.ps1'; Arguments = @('-FreshProcess') },
    @{ Name = 'Exports and terminal rendering'; File = 'tests/Test-Export-Visual.ps1'; Arguments = @() },
    @{ Name = 'Installer and byte-exact restore'; File = 'tests/Test-Show-DirTreeStats-Installer.ps1'; Arguments = @() },
    @{ Name = 'Installer concurrency and rollback faults'; File = 'tests/Test-Show-DirTreeStats-InstallerFaults.ps1'; Arguments = @() }
)
foreach ($case in $cases) {
    Write-Host "Testing: $($case.Name)" -ForegroundColor Cyan
    $arguments = @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', (Join-Path $SourceDirectory $case.File)) + $case.Arguments
    & $powerShell @arguments
    if ($LASTEXITCODE -ne 0) { throw "Release gate failed: $($case.Name) (exit $LASTEXITCODE)." }
}
Write-Host 'PASS: all release gates succeeded.' -ForegroundColor Green
