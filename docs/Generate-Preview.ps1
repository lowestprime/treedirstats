#Requires -Version 7.4
<#
.SYNOPSIS
Rebuilds the README's terminal preview from actual output over a synthetic fixture.
#>
[CmdletBinding()]
param([string]$OutputPath = (Join-Path $PSScriptRoot 'terminal-preview.svg'))
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repository 'DirTreeStats/DirTreeStats.psd1') -Force
$work = Join-Path ([IO.Path]::GetTempPath()) ('dts-preview-' + [guid]::NewGuid().ToString('N'))
$fixture = Join-Path $work 'example-project'
$originalDefaults = $PSDefaultParameterValues
$PSDefaultParameterValues = @{}
try {
    foreach ($path in @('data','src/lib','docs','cache')) {
        $null = [IO.Directory]::CreateDirectory((Join-Path $fixture $path))
    }
    foreach ($entry in @(
        @{ Path='README.txt'; Bytes=1024 },
        @{ Path='data/recordings.bin'; Bytes=655360 },
        @{ Path='src/main.ps1'; Bytes=262144 },
        @{ Path='src/lib/helper.ps1'; Bytes=65536 },
        @{ Path='docs/manual.md'; Bytes=32768 },
        @{ Path='cache/skipped.tmp'; Bytes=8 }
    )) {
        [IO.File]::WriteAllBytes((Join-Path $fixture $entry.Path), [byte[]]::new($entry.Bytes))
    }
    $lines = @(Show-DirTreeStats $fixture -Level 1 -SortBy Size -Order Auto -Header -Bar `
        -Theme Ocean -Icons Unicode -Color Always -Width 106 -ExcludeDirectory cache `
        -ConfigPath (Join-Path $work 'isolated-config.json'))
    $rows = @(Show-DirTreeStats $fixture -Level 0 -PassThru -ExcludeDirectory cache `
        -ConfigPath (Join-Path $work 'isolated-config.json'))
    if ($rows.Count -ne 1 -or $rows[0].TotalFiles -ne 5 -or $rows[0].TotalBytes -ne 1016832) {
        throw 'Unexpected preview fixture totals.'
    }
    $escape = [string][char]27
    $sgr = [regex]::new([regex]::Escape($escape) + '\[([0-9;]*)m')
    $svg = [Collections.Generic.List[string]]::new()
    $height = 174 + 25 * $lines.Count
    $svg.Add('<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="' + $height + '" viewBox="0 0 1200 ' + $height + '" role="img" aria-labelledby="title description">')
    $svg.Add('<title id="title">TreeDirStats: colored directory totals from a synthetic fixture</title>')
    $svg.Add('<desc id="description">Actual command output for five included files totaling 993 KiB. Data is 640 KiB, src is 320 KiB, and docs is 32 KiB. Cache is explicitly excluded and the root is labeled filtered.</desc>')
    $svg.Add('<rect width="1200" height="' + $height + '" rx="14" fill="#0d1523"/>')
    $svg.Add('<path d="M14 0H1186Q1200 0 1200 14V49H0V14Q0 0 14 0" fill="#182438"/>')
    $svg.Add('<circle cx="24" cy="25" r="6" fill="#ff7381"/><circle cx="46" cy="25" r="6" fill="#ffcc78"/><circle cx="68" cy="25" r="6" fill="#87e1aa"/>')
    $svg.Add('<text x="94" y="31" fill="#b9c7dc" font-family="monospace" font-size="17">TreeDirStats 3.1.0 · Ocean · Unicode</text>')
    $svg.Add('<text x="24" y="80" fill="#78d3ff" font-family="monospace" font-size="15">PS&gt; Show-DirTreeStats ./example-project -Level 1 -SortBy Size -Header -Bar -ExcludeDirectory cache</text>')
    $y = 119
    foreach ($line in $lines) {
        $text = [string]$line
        $position = 0
        $color = '#dce5f1'
        $spans = [Collections.Generic.List[string]]::new()
        foreach ($match in $sgr.Matches($text)) {
            if ($match.Index -gt $position) {
                $spans.Add('<tspan fill="' + $color + '">' + [Security.SecurityElement]::Escape($text.Substring($position,$match.Index-$position)) + '</tspan>')
            }
            $codes = $match.Groups[1].Value
            if ($codes -match '^38;2;(\d+);(\d+);(\d+)$') {
                $color = '#{0:X2}{1:X2}{2:X2}' -f [int]$Matches[1],[int]$Matches[2],[int]$Matches[3]
            } elseif ($codes -eq '0' -or $codes -eq '') { $color = '#dce5f1' }
            $position = $match.Index + $match.Length
        }
        if ($position -lt $text.Length) {
            $spans.Add('<tspan fill="' + $color + '">' + [Security.SecurityElement]::Escape($text.Substring($position)) + '</tspan>')
        }
        $svg.Add('<text x="24" y="' + $y + '" xml:space="preserve" font-family="Cascadia Mono,DejaVu Sans Mono,Consolas,monospace" font-size="16">' + ($spans -join '') + '</text>')
        $y += 25
    }
    $svg.Add('<text x="24" y="' + ($height-22) + '" fill="#7f91a4" font-family="monospace" font-size="14">Synthetic fixture · actual command output · logical bytes · colors supplement numeric values and status labels</text>')
    $svg.Add('</svg>')
    [IO.File]::WriteAllText([IO.Path]::GetFullPath($OutputPath), ($svg -join "`n") + "`n", [Text.UTF8Encoding]::new($false))
    Write-Output $OutputPath
} finally {
    $PSDefaultParameterValues = $originalDefaults
    if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work,$true) }
}
