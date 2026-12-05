#requires -Version 7.4
# Small fixtures only: no profiles, user defaults, or real projects are scanned.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('treedirstats-export-' + [guid]::NewGuid().ToString('N'))
$source = Join-Path $PSScriptRoot '../DirTreeStats/DirTreeStats.psd1'
$config = Join-Path $fixture 'isolated-defaults.json'
$previousDefaults = $PSDefaultParameterValues
$PSDefaultParameterValues = @{ 'Show-DirTreeStats:ConfigPath' = $config; 'Show-DirTreeStats:InformationAction' = 'SilentlyContinue' }
$script:checks = 0
function Assert([bool]$Condition,[string]$Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
    $script:checks++
}
function Assert-Throws([scriptblock]$Action,[string]$Message) {
    $caught = $false
    try { & $Action | Out-Null } catch { $caught = $true }
    Assert $caught $Message
}
try {
    $folder = Join-Path $fixture 'directory with spaces'
    $output = Join-Path $fixture 'human readable exports'
    $null = [IO.Directory]::CreateDirectory($folder)
    $null = [IO.Directory]::CreateDirectory((Join-Path $folder 'child'))
    [IO.File]::WriteAllBytes((Join-Path $folder 'a.txt'),[byte[]](1,2,3))
    [IO.File]::WriteAllBytes((Join-Path $folder 'child/b.bin'),[byte[]](1,2,3,4,5))
    Import-Module $source -Force
    Assert ((Show-DirTreeStats -Version) -match '3\.1\.0') 'Version should be 3.1.0.'
    $parameters=(Get-Command Show-DirTreeStats).Parameters
    foreach($name in @('Theme','Icons','ExportFormat','OutputDirectory','OutputName','ExportOnly')) {
        Assert ($parameters.ContainsKey($name)) "Missing parameter: $name"
        Assert ((Show-DirTreeStats --help) -match ('-' + $name)) "Missing help: $name"
    }
    # Validation/WhatIf/Confirm must fail or return before engine initialization and I/O.
    $cold = $null -eq ('DirTreeStats.V3_1_0.Scanner' -as [type])
    foreach ($badName in @('', ' ', 'trailing ', 'a.txt', '../escape', 'CON', 'COM1', 'LPT¹', '.', 'a/b', ('a' * 111))) {
        Assert-Throws { Show-DirTreeStats $folder -Export Text -OutputDirectory $output -OutputName $badName -ExportOnly } "Invalid output name accepted: <$badName>"
    }
    Assert (-not [IO.Directory]::Exists($output)) 'Invalid names must not create output directories.'
    Show-DirTreeStats 'does-not-exist' -Export Text -OutputDirectory $output -WhatIf | Out-Null
    Assert (-not [IO.Directory]::Exists($output)) 'WhatIf must not create export destinations.'
    # A runspace without an interactive host must reject -Confirm before scanning.
    $confirmShell = [powershell]::Create()
    try {
        $confirmScript = @'
param($Module, $Folder, $Output, $Config)
$PSDefaultParameterValues = @{}
Import-Module $Module -Force
try {
    Show-DirTreeStats $Folder -Export Text -OutputDirectory $Output -ConfigPath $Config -Confirm -ErrorAction Stop | Out-Null
    $false
} catch {
    (-not [IO.Directory]::Exists($Output))
}
'@
        $null = $confirmShell.AddScript($confirmScript).AddArgument($source).AddArgument($folder).AddArgument($output).AddArgument($config)
        $confirmResult = @($confirmShell.Invoke())
        Assert ($confirmResult.Count -eq 1 -and $confirmResult[0] -eq $true) 'Confirm must protect exports in a host that cannot approve.'
    } finally { $confirmShell.Dispose() }
    if ($cold) { Assert ($null -eq ('DirTreeStats.V3_1_0.Scanner' -as [type])) 'Validation/WhatIf must not compile the engine.' }
    Assert-Throws { Show-DirTreeStats $folder -ExportOnly } 'ExportOnly requires a format.'
    Assert-Throws { Show-DirTreeStats $folder -OutputName report } 'OutputName requires a format.'
    Assert-Throws { Show-DirTreeStats $folder -Export Text -OutputDirectory Env: } 'Export destination must be a filesystem directory.'
    Assert-Throws { Show-DirTreeStats $folder -Export Text -OutputDirectory (Join-Path $folder a.txt) } 'Output destination cannot be an existing file.'

    foreach ($theme in @('Ocean','Sunset','Mono')) {
        $color = (Show-DirTreeStats $folder -Level 1 -Color Always -Theme $theme -Icons Unicode -Header -Bar) -join "`n"
        Assert ($color.Contains([char]27)) "$theme Color Always should emit ANSI."
        Assert ($color.Contains('▸')) "$theme Unicode icon should be present."
    }
    $plain = (Show-DirTreeStats $folder -Level 1 -Color Never -Icons None -Header) -join "`n"
    Assert (-not $plain.Contains([char]27)) 'Color Never should be ANSI-free.'
    Assert ($plain.Contains('child')) 'Tree should contain child.'
    $ascii = (Show-DirTreeStats $folder -Level 1 -Color Never -Ascii -Icons Nerd -Header -Bar) -join "`n"
    Assert ($ascii -notmatch '[◆▸├└█░]') 'Ascii suppresses graphical branches/bars/icons.'
    $capture = @(Show-DirTreeStats $folder -Level 1 -SortBy Size -Export Markdown,Text,Csv,Json -OutputDirectory $output -ExportOnly -Summary)
    Assert ($capture.Count -eq 0) 'ExportOnly and Summary must not leak into success output.'
    $files = @(Get-ChildItem -LiteralPath $output -File)
    Assert ($files.Count -eq 4) "Expected four exports; received $($files.Count)."
    Assert (@($files.BaseName | Select-Object -Unique).Count -eq 1) 'Formats from one invocation share a basename.'
    Assert ($files[0].BaseName -match '_by-size_L1_full_\d{4}-\d{2}-\d{2}_\d{9}Z$') 'Default name must encode sort, depth, and a UTC timestamp.'
    foreach($extension in @('.md','.txt','.csv','.json')) {
        Assert (@($files | Where-Object Extension -eq $extension).Count -eq 1) "Missing $extension export."
    }
    $md = [IO.File]::ReadAllText(($files | Where-Object Extension -eq '.md').FullName)
    $txt = [IO.File]::ReadAllText(($files | Where-Object Extension -eq '.txt').FullName)
    $csv = Import-Csv -LiteralPath ($files | Where-Object Extension -eq '.csv').FullName
    $json = [IO.File]::ReadAllText(($files | Where-Object Extension -eq '.json').FullName) | ConvertFrom-Json
    Assert ($md.Contains('| Directory | Files | Size |')) 'Markdown table missing.'
    Assert ($md.Contains('8 B')) 'Markdown should show the complete 8-byte root.'
    Assert ($txt.Contains('8 B')) 'Text should show the complete 8-byte root.'
    Assert ($txt.Contains('3.1.0')) 'Text includes version provenance.'
    Assert ($md.Contains('Scan started (UTC)')) 'Markdown includes scan time provenance.'
    Assert (-not $txt.Contains([char]27)) 'Exported text must not contain ANSI.'
    Assert (-not $md.Contains([char]27)) 'Exported markdown must not contain ANSI.'
    Assert (@($csv).Count -eq 2) 'CSV should contain two displayed rows.'
    Assert (@($json).Count -eq 2) 'JSON should contain two displayed rows.'
    Assert ($json[0].TotalBytes -eq 8) 'JSON keeps exact bytes.'
    Assert ($json[0].Path -eq $folder) 'JSON keeps the complete root path.'
    Assert ($csv[0].TotalFiles -eq '2') 'CSV keeps exact file counts.'
    Assert (@(Get-ChildItem $output -Force -Directory).Count -eq 0) 'No staging directory remains after success.'

    # Inject a real partial stage file plus an I/O exception, then verify cleanup/no retry.
    $module = Get-Module DirTreeStats
    $failureOutput = Join-Path $fixture 'failed-exports'
    & $module {
        $script:OriginalStageWriter = (Get-Command Write-DtsExportStage -CommandType Function).ScriptBlock
        $script:StageAttempts = 0
        function script:Write-DtsExportStage([string] $Path, [byte[]] $Bytes) {
            $script:StageAttempts++
            if ($script:StageAttempts -eq 2) {
                [IO.File]::WriteAllBytes($Path, [byte[]](1,2))
                throw [IO.IOException]::new('Injected partial-write failure')
            }
            & $script:OriginalStageWriter $Path $Bytes
        }
    }
    try {
        $failureMessage = ''
        try { Show-DirTreeStats $folder -Level 0 -Export Markdown,Text -OutputDirectory $failureOutput -ExportOnly | Out-Null }
        catch { $failureMessage = $_.Exception.Message }
        Assert ($failureMessage -match 'Injected partial-write failure') 'Write failures must propagate as failures, not filename collisions.'
        $attempts = & $module { $script:StageAttempts }
        Assert ($attempts -eq 2) 'Write failures must not trigger repeated collision retries.'
        Assert (@(Get-ChildItem -LiteralPath $failureOutput -Force).Count -eq 0) 'Failed export groups must leave no final or partial staging files.'
    } finally {
        & $module { Set-Item -LiteralPath Function:script:Write-DtsExportStage -Value $script:OriginalStageWriter }
    }
    $null = Show-DirTreeStats $folder -Level 0 -Export Text -OutputDirectory $failureOutput -OutputName recovered -ExportOnly
    Assert ([IO.File]::Exists((Join-Path $failureOutput recovered.txt))) 'Exports must remain functional after a failed write.'

    # Existing files and directories must never be overwritten; groups keep one suffix.
    [IO.File]::WriteAllText((Join-Path $output 'safe-report.md'), 'keep this')
    $null = [IO.Directory]::CreateDirectory((Join-Path $output 'safe-report_02.txt'))
    $null = Show-DirTreeStats $folder -Level 0 -Export Text,Markdown -OutputDirectory $output -OutputName 'safe-report' -ExportOnly
    Assert ([IO.File]::Exists((Join-Path $output 'safe-report_03.txt'))) 'Collision-safe grouped text suffix missing.'
    Assert ([IO.File]::Exists((Join-Path $output 'safe-report_03.md'))) 'Collision-safe grouped Markdown suffix missing.'
    Assert ([IO.File]::ReadAllText((Join-Path $output 'safe-report.md')) -eq 'keep this') 'An existing report was overwritten.'
    Assert ([IO.Directory]::Exists((Join-Path $output 'safe-report_02.txt'))) 'An existing directory was replaced.'
    $null = Show-DirTreeStats $folder -Level 0 -Export Text,text,TEXT -OutputDirectory $output -OutputName deduplicated -ExportOnly
    Assert ([IO.File]::Exists((Join-Path $output deduplicated.txt))) 'Export format deduplication must be case-insensitive.'

    # Full names and user-supplied markup survive safely in readable reports.
    $literal = 'literal`tick &[brackets]_' + ('long-name-' * 15)
    $null = [IO.Directory]::CreateDirectory((Join-Path $folder $literal))
    $null = Show-DirTreeStats $folder -Level 1 -Width 40 -Color Always -Export Markdown,Text -OutputDirectory $output -OutputName literal -ExportOnly
    $fullText = [IO.File]::ReadAllText((Join-Path $output literal.txt))
    $fullMarkdown = [IO.File]::ReadAllText((Join-Path $output literal.md))
    Assert ($fullText.Contains($literal)) 'Text exports must never truncate names to terminal width.'
    Assert ($fullMarkdown.Contains('literal&#96;tick &amp;&#91;brackets&#93;&#95;')) 'Markdown must encode markup while preserving backticks.'
    Assert ($fullMarkdown.Contains('long-name-' * 15)) 'Markdown keeps complete long names.'
    Assert (-not $fullText.Contains([char]27)) 'Color Always must not add ANSI to text exports.'
    if (-not $IsWindows) {
        $hostile = '<b>pipe|name'
        $null = [IO.Directory]::CreateDirectory((Join-Path $folder $hostile))
        $controlName = 'control' + [char]27 + '[31m' + [char]10 + 'name'
        $null = [IO.Directory]::CreateDirectory((Join-Path $folder $controlName))
        $null = Show-DirTreeStats $folder -Level 1 -Export Markdown,Text,Json -OutputDirectory $output -OutputName controls -ExportOnly
        $safeMarkdown = [IO.File]::ReadAllText((Join-Path $output controls.md))
        $safeText = [IO.File]::ReadAllText((Join-Path $output controls.txt))
        $exactJson = [IO.File]::ReadAllText((Join-Path $output controls.json)) | ConvertFrom-Json
        Assert ($safeMarkdown.Contains('&lt;b&gt;pipe&#124;name')) 'Markdown must encode HTML and table delimiters.'
        Assert (-not $safeMarkdown.Contains('<b>')) 'Filesystem names must not introduce HTML markup.'
        Assert ($safeText.Contains('\u001B[31m\u000Aname')) 'Text displays control characters as visible escapes.'
        Assert (-not $safeText.Contains([char]27)) 'Control-bearing filenames cannot inject terminal escapes into text.'
        Assert (@($exactJson | Where-Object Name -eq $controlName).Count -eq 1) 'JSON must retain exact control-bearing names.'
    } else { Write-Host 'SKIP Unix-only control, pipe, and angle-bracket basename cases.' }

    $objects = @(Show-DirTreeStats $folder -Level 0 -PassThru -Summary -Export Json -OutputDirectory $output -OutputName objects)
    Assert ($objects.Count -eq 1) 'PassThru exports return only directory objects.'
    Assert ($objects[0].TotalBytes -eq 8) 'Exports never change scan totals.'
    Assert ($objects[0].GetType().FullName -eq 'DirTreeStats.V3_1_0.ResultRow') 'PassThru preserves the result type.'
    $null = Show-DirTreeStats -SaveDefaults -OutputDirectory $output -Theme Sunset -Icons Nerd -ExportFormat Text
    $settings = (Show-DirTreeStats -ShowConfig).Defaults
    Assert ($settings.OutputDirectory -eq $output) 'Saved output directory not applied.'
    Assert ($settings.Theme -eq 'Sunset') 'Saved theme not applied.'
    Assert ($settings.Icons -eq 'Nerd') 'Saved icons not applied.'
    Assert ($settings.ExportFormat -contains 'Text') 'Saved export format not applied.'
    $null = Show-DirTreeStats $folder -Level 0 -OutputName defaults -ExportOnly
    Assert ([IO.File]::Exists((Join-Path $output defaults.txt))) 'Saved export destination and formats must be used.'
    $null = Show-DirTreeStats -SaveDefaults -ExportFormat @()
    $null = Show-DirTreeStats -ResetDefaults
    $cwdOutput = Join-Path $fixture current-output
    $null = [IO.Directory]::CreateDirectory($cwdOutput)
    Push-Location -LiteralPath $cwdOutput
    try { $null = Show-DirTreeStats $folder -Level 0 -Export Text -OutputName current -ExportOnly }
    finally { Pop-Location }
    Assert ([IO.File]::Exists((Join-Path $cwdOutput current.txt))) 'Default export destination is current PowerShell directory.'
    $partial = @(Show-DirTreeStats $folder -Level 0 -ScanDepth 0 -Export Text -OutputDirectory $output -OutputName partial -ExportOnly -WarningVariable warnings -WarningAction SilentlyContinue)
    Assert ($partial.Count -eq 0) 'Partial export-only scan keeps success output empty.'
    Assert (@($warnings).Count -eq 1) 'ExportOnly preserves scan accuracy warnings.'
    Assert ([IO.File]::ReadAllText((Join-Path $output partial.txt)).Contains('Partial')) 'Partial status is carried into exported text.'
    Write-Host "PASS: $script:checks export/visual assertions; isolated tiny fixtures, no user directories scanned." -ForegroundColor Green
}
finally {
    $PSDefaultParameterValues = $previousDefaults
    if ([IO.Directory]::Exists($fixture)) {
        Remove-Item -LiteralPath $fixture -Force -Recurse -ErrorAction Stop
    }
}
