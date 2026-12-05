#Requires -Version 7.4
# Show-DirTreeStats 3.1.0 compatibility bootstrap. Import is cheap; scans initialize the engine.
# Installed location: <profile directory>/lazy/Show-DirTreeStats.ps1.
& {
    param([string]$BootstrapDirectory)
    $manifest = Join-Path $BootstrapDirectory 'DirTreeStats/DirTreeStats.psd1'
    if (-not [IO.File]::Exists($manifest)) {
        $manifest = Join-Path (Split-Path -Parent $BootstrapDirectory) 'DirTreeStats/3.1.0/DirTreeStats.psd1'
    }
    if (-not [IO.File]::Exists($manifest)) {
        throw "Show-DirTreeStats 3.1.0 module not found: $manifest. Run Install-Show-DirTreeStats.ps1 from the complete release folder."
    }
    Microsoft.PowerShell.Core\Import-Module -Name $manifest -Scope Global -Force -ErrorAction Stop
} $PSScriptRoot
