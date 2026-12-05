#requires -Version 7.4
<#
.SYNOPSIS
Runs small, isolated Show-DirTreeStats 3.1.0 regression tests.
.DESCRIPTION
Creates a temporary tree containing three files of exactly 3, 5, and 7 bytes.
Never scans the user's home or project directories and never loads a profile.
All configuration writes use a temporary test configuration file. Optional link
checks report SKIP when the platform or account cannot create the test link.
Use -FreshProcess to run the complete suite twice in separate -NoProfile processes.
.PARAMETER ModulePath
Path to the DirTreeStats.psd1 manifest supplied with this release.
.PARAMETER FreshProcess
Run two isolated PowerShell processes, testing a new import and cold scan in each.
.EXAMPLE
& .\Test-Show-DirTreeStats.ps1 -FreshProcess
.EXAMPLE
& .\Test-Show-DirTreeStats.ps1 -ModulePath .\DirTreeStats\DirTreeStats.psd1
#>
[CmdletBinding()]
param(
    [string] $ModulePath = (Join-Path $PSScriptRoot 'DirTreeStats/DirTreeStats.psd1'),
    [switch] $FreshProcess
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$moduleFile = (Get-Item -LiteralPath $ModulePath -ErrorAction Stop).FullName
if ($FreshProcess) {
    $powerShell = [Environment]::ProcessPath
    if (-not $powerShell -or [IO.Path]::GetFileNameWithoutExtension($powerShell) -ne 'pwsh') {
        $powerShell = (Get-Command pwsh -CommandType Application -ErrorAction Stop).Source
    }
    foreach ($run in 1..2) {
        Write-Host "Fresh process $run/2 (-NoProfile)"
        & $powerShell -NoLogo -NoProfile -NonInteractive -File $PSCommandPath -ModulePath $moduleFile
        if ($LASTEXITCODE -ne 0) { throw "Fresh-process suite $run failed (exit $LASTEXITCODE)." }
    }
    Write-Host 'PASS: both fresh-process suites succeeded.'
    return
}

$script:assertionCount = 0
function Assert-True([bool] $Condition, [string] $Message) {
    if (-not $Condition) { throw "FAIL: $Message" }
    $script:assertionCount++
}
function Assert-Equal($Expected, $Actual, [string] $Message) {
    if ($Expected -ne $Actual) {
        throw "FAIL: $Message; expected <$Expected>, received <$Actual>."
    }
    $script:assertionCount++
}
function Assert-Sequence([object[]] $Expected, [object[]] $Actual, [string] $Message) {
    $wanted = $Expected -join '|'
    $received = $Actual -join '|'
    Assert-Equal $wanted $received $Message
}
function Assert-Throws([scriptblock] $Action, [string] $Message) {
    $caught = $false
    try { & $Action | Out-Null } catch { $caught = $true }
    Assert-True $caught $Message
}
function Get-TestText([scriptblock] $Action) {
    # Include information-stream output so help remains testable in either host style.
    (@(& $Action 6>&1) | ForEach-Object { $_.ToString() }) -join "`n"
}
function Assert-RootTotals($Row, [long] $Files, [long] $Bytes, [string] $Label) {
    Assert-Equal $Files $Row.TotalFiles "$Label file count"
    Assert-Equal $Bytes $Row.TotalBytes "$Label byte count"
}

$work = Join-Path ([IO.Path]::GetTempPath()) ('DirTreeStats-tests-' + [guid]::NewGuid().ToString('N'))
$fixture = Join-Path $work 'fixture[1]-Δ'
$alpha = Join-Path $fixture 'Alpha'
$nested = Join-Path $alpha 'nested'
$beta = Join-Path $fixture 'Beta'
$unicode = Join-Path $fixture '資料 [literal]'
$otherRoot = Join-Path $work 'second-root'
$config = Join-Path $work 'isolated-defaults.json'
$common = @{ ConfigPath = $config; ErrorAction = 'Stop' }
$previousDefaults = $PSDefaultParameterValues
$PSDefaultParameterValues = @{}
# Ignore inherited parameter defaults during tests, including any default Path.
# A bare invocation must also use the isolated configuration file.
$PSDefaultParameterValues['Show-DirTreeStats:ConfigPath'] = $config
$coldBefore = $null -eq ('DirTreeStats.V3_1_0.Scanner' -as [type])
$wholeSuite = [Diagnostics.Stopwatch]::StartNew()
try {
    foreach ($directory in @($fixture, $alpha, $nested, $beta, $unicode, $otherRoot)) {
        [void][IO.Directory]::CreateDirectory($directory)
    }
    $rootFile = Join-Path $fixture 'root.bin'
    $alphaFile = Join-Path $alpha 'alpha.bin'
    $nestedFile = Join-Path $nested 'nested.bin'
    [IO.File]::WriteAllBytes($rootFile, [byte[]](1..3))
    [IO.File]::WriteAllBytes($alphaFile, [byte[]](1..5))
    [IO.File]::WriteAllBytes($nestedFile, [byte[]](1..7))
    $rootFileDate = [datetime]::new(2021, 1, 2, 3, 4, 5, [DateTimeKind]::Utc)
    $alphaFileDate = [datetime]::new(2023, 1, 2, 3, 4, 5, [DateTimeKind]::Utc)
    $nestedFileDate = [datetime]::new(2025, 1, 2, 3, 4, 5, [DateTimeKind]::Utc)
    [IO.File]::SetLastWriteTimeUtc($rootFile, $rootFileDate)
    [IO.File]::SetLastWriteTimeUtc($alphaFile, $alphaFileDate)
    [IO.File]::SetLastWriteTimeUtc($nestedFile, $nestedFileDate)
    # Set directory times last so file creation cannot overwrite the intended order.
    [IO.Directory]::SetLastWriteTimeUtc($alpha, [datetime]::new(2020, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    [IO.Directory]::SetLastWriteTimeUtc($unicode, [datetime]::new(2022, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))
    [IO.Directory]::SetLastWriteTimeUtc($beta, [datetime]::new(2024, 1, 1, 0, 0, 0, [DateTimeKind]::Utc))

    Import-Module -Name $moduleFile -Force -ErrorAction Stop
    Assert-Equal '3.1.0' (Get-Module DirTreeStats).Version.ToString() 'module version'
    $command = Get-Command Show-DirTreeStats -CommandType Function -ErrorAction Stop
    Assert-True ($command.Parameters.ContainsKey('PassThru')) 'PassThru is registered'
    Assert-True ($command.Parameters.ContainsKey('ShowProgress')) 'ShowProgress is registered'

    $bareHelp = Get-TestText { Show-DirTreeStats }
    $dashHelp = Get-TestText { Show-DirTreeStats --help @common }
    $shortHelp = Get-TestText { Show-DirTreeStats -h @common }
    $guardDefaults = $PSDefaultParameterValues.Clone()
    try {
        $PSDefaultParameterValues['Show-DirTreeStats:Path'] = Join-Path $work 'must-not-be-scanned'
        $PSDefaultParameterValues['Show-DirTreeStats:SortBy'] = 'Size'
        Assert-True ((Get-TestText { Show-DirTreeStats }) -match '3\.1\.0') 'bare help ignores an externally injected default Path'
        $callable = Get-Command Show-DirTreeStats -CommandType Function
        Assert-True ((Get-TestText { & $callable }) -match '3\.1\.0') 'bare call-operator invocation also ignores a default Path'
        $PSDefaultParameterValues.Remove('Show-DirTreeStats:Path')
        Assert-Equal 'Size' (Show-DirTreeStats -ShowConfig @common).Defaults.SortBy 'other PowerShell parameter defaults remain effective'
        if ($coldBefore) {
            Assert-True ($null -eq ('DirTreeStats.V3_1_0.Scanner' -as [type])) 'injected default Path never initializes the engine for bare help'
        }
    } finally { $PSDefaultParameterValues = $guardDefaults }
    foreach ($helpText in @($bareHelp, $dashHelp, $shortHelp)) {
        $firstLine = @($helpText -split '\r?\n' | Where-Object { $_.Trim() })[0]
        Assert-True ($firstLine -match '3\.1\.0') 'help starts with the installed version'
        Assert-True ($helpText -match '(?i)examples?') 'help includes examples'
    }
    $documented = @(
        'Path', 'Level', 'ScanDepth', 'SortBy', 'Order', 'Top', 'PassThru', 'Header',
        'ShowProgress', 'ExcludeDirectory', 'ExcludeFile', 'FailOnError', 'ShowErrors',
        'Summary', 'View', 'Units', 'Color', 'Ascii', 'Width', 'FullName', 'Bar',
        'Help', 'Version', 'ShowConfig', 'SaveDefaults', 'ResetDefaults', 'ConfigPath', 'WhatIf', 'Confirm'
    )
    foreach ($parameter in $documented) {
        Assert-True ($dashHelp -match ('(?i)(?<!\w)-' + [regex]::Escape($parameter) + '(?!\w)')) "help documents -$parameter"
    }
    foreach ($versionText in @(
        (Get-TestText { Show-DirTreeStats -Version @common }),
        (Get-TestText { Show-DirTreeStats --version @common })
    )) {
        Assert-True ($versionText -match '3\.1\.0') 'version command reports 3.1.0'
    }
    $configInfo = Show-DirTreeStats -ShowConfig @common
    Assert-Equal 'Name' $configInfo.Defaults.SortBy 'built-in sort default'
    Assert-Equal 'Auto' $configInfo.Defaults.Order 'built-in order default'
    Assert-Equal ([int]::MaxValue) $configInfo.Defaults.Level 'built-in display-depth default'
    Assert-True (-not $configInfo.Exists) 'no user configuration is required'

    Show-DirTreeStats -SaveDefaults -SortBy Name -Order Descending -Level 1 -ShowProgress:$false @common | Out-Null
    Assert-True ([IO.File]::Exists($config)) 'SaveDefaults writes the isolated configuration'
    $saved = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
    Assert-Equal 1 $saved.SchemaVersion 'configuration schema version'
    Assert-Equal 'Descending' $saved.Defaults.Order 'explicit sort order is saved'
    Assert-Equal $false $saved.Defaults.ShowProgress 'an explicitly false switch remains false'
    Assert-True ($null -eq $saved.Defaults.PSObject.Properties['Path']) 'scan paths are not persisted'
    $savedText = [IO.File]::ReadAllText($config)
    Show-DirTreeStats -SaveDefaults -SortBy Size -WhatIf @common | Out-Null
    Assert-Equal $savedText ([IO.File]::ReadAllText($config)) 'SaveDefaults WhatIf does not write'
    Show-DirTreeStats -ResetDefaults -WhatIf @common | Out-Null
    Assert-Equal $savedText ([IO.File]::ReadAllText($config)) 'ResetDefaults WhatIf does not delete'
    Assert-Throws { Show-DirTreeStats -SaveDefaults -Path $fixture -SortBy Size @common } 'saving defaults cannot silently scan a path'
    $helpWithDefaults = Get-TestText { Show-DirTreeStats }
    Assert-True ($helpWithDefaults -match '3\.1\.0') 'bare invocation still shows help after defaults are saved'
    Show-DirTreeStats -Path $fixture -PassThru -WhatIf @common | Out-Null
    [IO.File]::WriteAllText($config, '{ invalid json:')
    Assert-Throws { Show-DirTreeStats -ShowConfig @common } 'malformed settings fail descriptively instead of silently changing defaults'
    Assert-True ((Get-TestText { Show-DirTreeStats --help @common }) -match '3\.1\.0') 'help remains usable with malformed settings'
    Assert-True ((Get-TestText { Show-DirTreeStats -Version @common }) -match '3\.1\.0') 'version remains usable with malformed settings'
    [IO.File]::WriteAllText($config, '{"SchemaVersion":1,"Defaults":{"Width":2147483647}}')
    Assert-Throws { Show-DirTreeStats -ShowConfig @common } 'persisted Width values must obey the same bounds as command-line values'
    Assert-Throws { Show-DirTreeStats -ShowConfig -ConfigPath 'Env:' -ErrorAction Stop } 'configuration paths must use the filesystem provider'
    Show-DirTreeStats -ResetDefaults @common | Out-Null
    Assert-True (-not [IO.File]::Exists($config)) 'ResetDefaults recovers a malformed settings file'
    Show-DirTreeStats -SaveDefaults -SortBy Name -Order Descending -Level 1 -ShowProgress:$false @common | Out-Null
    if ($coldBefore) {
        Assert-True ($null -eq ('DirTreeStats.V3_1_0.Scanner' -as [type])) 'help/version/configuration do not compile the scan engine'
    } else {
        Write-Host 'SKIP cold-engine assertion: engine was already loaded in this process; use -FreshProcess.'
    }
    Write-Host 'PASS help/version, complete parameter guide, isolated defaults, and WhatIf.'

    $timings = [Collections.Generic.List[double]]::new()
    foreach ($run in 1..2) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $result = @(Show-DirTreeStats -LiteralPath $fixture -Level 0 -PassThru @common)
        $watch.Stop()
        $timings.Add($watch.Elapsed.TotalMilliseconds)
        Assert-Equal 1 $result.Count "invocation $run returns one root"
        Assert-RootTotals $result[0] 3 15 "invocation $run"
        Assert-Equal 1 $result[0].DirectFiles "invocation $run direct files"
        Assert-Equal 3 $result[0].DirectBytes "invocation $run direct bytes"
        Assert-True (-not $result[0].Incomplete) "invocation $run is complete"
        Assert-True (-not $result[0].Truncated) "invocation $run is not truncated"
        Assert-Equal 0 $result[0].ScanErrors "invocation $run has no errors"
        Assert-Equal $fixture $result[0].Path 'literal bracket/Unicode root path is preserved'
        foreach ($property in @(
            'Path', 'Name', 'Depth', 'DirectFiles', 'DirectBytes', 'TotalFiles', 'TotalBytes',
            'Incomplete', 'ScanErrors', 'Truncated', 'SkippedDirectories', 'LastWriteTimeUtc',
            'CreationTimeUtc', 'NewestFileTimeUtc', 'TotalDirectories', 'OmittedChildren',
            'HasExclusions', 'ScanStartedUtc', 'ScanCompletedUtc', 'Version'
        )) {
            Assert-True ($null -ne $result[0].PSObject.Properties[$property]) "structured output includes $property"
        }
        Assert-Equal 4 $result[0].TotalDirectories 'directory total excludes the root itself'
        Assert-Equal '3.1.0' $result[0].Version 'scan result version'
        Assert-True ($result[0].ScanCompletedUtc -ge $result[0].ScanStartedUtc) 'scan timestamp interval'
        Write-Host ('PASS invocation {0}: 3 files / 15 bytes, direct 1 / 3; {1:N2} ms' -f $run, $watch.Elapsed.TotalMilliseconds)
    }
    Assert-True ($null -ne ('DirTreeStats.V3_1_0.Scanner' -as [type])) 'a scan loads the compiled engine'
    $configured = @(Show-DirTreeStats -Path $fixture -PassThru @common)
    Assert-Equal 4 $configured.Count 'saved Level 1 controls display depth'
    Assert-Sequence @('資料 [literal]', 'Beta', 'Alpha') @($configured | Where-Object Depth -eq 1 | ForEach-Object Name) 'saved name/order defaults'
    $overridden = @(Show-DirTreeStats -Path $fixture -Order Ascending -PassThru @common)
    Assert-Sequence @('Alpha', 'Beta', '資料 [literal]') @($overridden | Where-Object Depth -eq 1 | ForEach-Object Name) 'explicit options override saved defaults'
    Show-DirTreeStats -ResetDefaults @common | Out-Null
    Assert-True (-not [IO.File]::Exists($config)) 'ResetDefaults removes only the test configuration'
    Assert-Equal 'Name' (Show-DirTreeStats -ShowConfig @common).Defaults.SortBy 'reset restores built-in defaults'
    Write-Host 'PASS saved defaults, explicit overrides, and reset.'

    $levelOne = @(Show-DirTreeStats -Path $fixture -Level 1 -PassThru @common)
    Assert-Equal 4 $levelOne.Count 'Level 1 displays root and three children'
    Assert-RootTotals $levelOne[0] 3 15 'display depth does not limit counting'
    $levelTwo = @(Show-DirTreeStats -Path $fixture -Level 2 -SortBy Size -PassThru @common)
    Assert-Sequence @('fixture[1]-Δ', 'Alpha', 'nested', 'Beta', '資料 [literal]') @($levelTwo.Name) 'size sorting preserves hierarchy'
    $depthZero = @(Show-DirTreeStats -Path $fixture -ScanDepth 0 -Level 0 -PassThru -WarningAction SilentlyContinue @common)
    Assert-RootTotals $depthZero[0] 1 3 'ScanDepth 0'
    Assert-True $depthZero[0].Truncated 'ScanDepth 0 is explicitly truncated'
    Assert-True $depthZero[0].Incomplete 'ScanDepth 0 is incomplete'
    Assert-Equal 3 $depthZero[0].SkippedDirectories 'ScanDepth 0 counts unvisited child roots'
    $depthOne = @(Show-DirTreeStats -Path $fixture -ScanDepth 1 -Level 1 -PassThru -WarningAction SilentlyContinue @common)
    Assert-RootTotals $depthOne[0] 2 8 'ScanDepth 1'
    Assert-True $depthOne[0].Truncated 'truncation propagates to the root'
    Assert-Equal 1 $depthOne[0].SkippedDirectories 'ScanDepth 1 counts the one unvisited subtree'
    $partialAlpha = @($depthOne | Where-Object Name -eq 'Alpha')[0]
    Assert-True $partialAlpha.Truncated 'truncation is attached to the affected branch'
    $emptyBeta = @($depthOne | Where-Object Name -eq 'Beta')[0]
    Assert-True (-not $emptyBeta.Truncated) 'empty siblings are not marked truncated'
    $depthTwo = @(Show-DirTreeStats -Path $fixture -ScanDepth 2 -Level 0 -PassThru @common)
    Assert-RootTotals $depthTwo[0] 3 15 'ScanDepth 2'
    Assert-True (-not $depthTwo[0].Incomplete) 'sufficient scan depth is complete'
    Write-Host 'PASS display depth, scan depth, propagated partial status, and hierarchy.'

    $modified = @(Show-DirTreeStats -Path $fixture -Level 1 -SortBy Modified -PassThru @common)
    Assert-Sequence @('Beta', '資料 [literal]', 'Alpha') @($modified | Where-Object Depth -eq 1 | ForEach-Object Name) 'Modified Auto sorts newest directory first'
    $modifiedAscending = @(Show-DirTreeStats -Path $fixture -Level 1 -SortBy Modified -Order Ascending -PassThru @common)
    Assert-Sequence @('Alpha', '資料 [literal]', 'Beta') @($modifiedAscending | Where-Object Depth -eq 1 | ForEach-Object Name) 'explicit ascending date order'
    $newest = @(Show-DirTreeStats -Path $fixture -Level 1 -SortBy NewestFile -PassThru @common)
    Assert-Equal 'Alpha' $newest[1].Name 'NewestFile sorts the branch with a file ahead of empty branches'
    Assert-Equal ([datetimeoffset]$nestedFileDate) ([datetimeoffset]$newest[0].NewestFileTimeUtc) 'root newest-file time includes deep descendants'
    Assert-Equal ([datetimeoffset]$nestedFileDate) ([datetimeoffset]$newest[1].NewestFileTimeUtc) 'branch newest-file time includes deep descendants'
    Assert-True ($null -eq (@($newest | Where-Object Name -eq 'Beta')[0]).NewestFileTimeUtc) 'empty directories have no fabricated newest-file date'
    $created = @(Show-DirTreeStats -Path $fixture -Level 1 -SortBy Created -PassThru @common | Where-Object Depth -eq 1)
    for ($i = 1; $i -lt $created.Count; $i++) {
        Assert-True ($created[$i - 1].CreationTimeUtc -ge $created[$i].CreationTimeUtc) 'Created Auto sorts descending'
    }
    foreach ($sort in @('Files', 'DirectSize', 'DirectFiles')) {
        $sorted = @(Show-DirTreeStats -Path $fixture -Level 1 -SortBy $sort -PassThru @common)
        Assert-Equal 'Alpha' $sorted[1].Name "$sort Auto places the populated branch first"
    }
    $unsorted = @(Show-DirTreeStats -Path $fixture -Level 1 -SortBy None -PassThru @common)
    Assert-Sequence @('Alpha', 'Beta', '資料 [literal]') @($unsorted | Where-Object Depth -eq 1 | Sort-Object Name | ForEach-Object Name) 'None retains all sibling rows'
    $top = @(Show-DirTreeStats -Path $fixture -Level 1 -SortBy Size -Top 1 -PassThru @common)
    Assert-Equal 2 $top.Count 'Top 1 displays one child plus its parent'
    Assert-Equal 'Alpha' $top[1].Name 'Top follows the selected sort'
    Assert-RootTotals $top[0] 3 15 'Top does not change root totals'
    Assert-Equal 2 $top[0].OmittedChildren 'Top reports omitted child rows'
    $allChildren = @(Show-DirTreeStats -Path $fixture -Level 1 -Top 0 -PassThru @common)
    Assert-Equal 4 $allChildren.Count 'Top 0 means unlimited'
    $roots = @(Show-DirTreeStats -Path @($otherRoot, $fixture) -Level 0 -SortBy Size -Top 1 -PassThru @common)
    Assert-Equal 2 $roots.Count 'Top never silently drops explicit roots'
    Assert-Equal $fixture $roots[0].Path 'multiple explicit roots are sorted by size'
    Assert-Equal $otherRoot $roots[1].Path 'empty explicit root is retained'
    Write-Host 'PASS all sort keys, date semantics, Top, omitted-row counts, and multiple roots.'

    $excludeDirectory = @(Show-DirTreeStats -Path $fixture -Level 0 -ExcludeDirectory 'Al*' -PassThru @common)
    Assert-RootTotals $excludeDirectory[0] 1 3 'directory wildcard exclusion'
    Assert-True $excludeDirectory[0].HasExclusions 'directory exclusions are visible in metadata'
    Assert-True (-not $excludeDirectory[0].Incomplete) 'intentional exclusions do not redefine the v2 Incomplete flag'
    $excludeFile = @(Show-DirTreeStats -Path $fixture -Level 0 -ExcludeFile 'nested.?in' -PassThru @common)
    Assert-RootTotals $excludeFile[0] 2 8 'file wildcard exclusion'
    Assert-True $excludeFile[0].HasExclusions 'file exclusions are visible in metadata'
    $excludeLiteral = @(Show-DirTreeStats -Path $fixture -Level 1 -ExcludeDirectory '資料 [literal]' -PassThru @common)
    Assert-True (@($excludeLiteral | Where-Object Name -eq '資料 [literal]').Count -eq 0) 'brackets in exclusion patterns remain literal'
    Assert-RootTotals $excludeLiteral[0] 3 15 'excluding an empty directory does not change bytes'
    $hiddenFile = Join-Path $fixture '.hidden.bin'
    [IO.File]::WriteAllBytes($hiddenFile, [byte[]](1..11))
    try {
        if ($IsWindows) {
            [IO.File]::SetAttributes($hiddenFile, [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)
        }
        $hidden = @(Show-DirTreeStats -Path $fixture -Level 0 -PassThru @common)
        Assert-RootTotals $hidden[0] 4 26 'hidden/system file inclusion'
    } finally {
        [IO.File]::SetAttributes($hiddenFile, [IO.FileAttributes]::Normal)
        [IO.File]::Delete($hiddenFile)
    }
    Write-Host 'PASS explicit exclusions, literal brackets, and hidden/system file inclusion.'

    $link = Join-Path $fixture 'cycle-link'
    $linkCreated = $false
    $linkFailure = $null
    try {
        if ($IsWindows) {
            New-Item -ItemType Junction -Path $link -Target $fixture -ErrorAction Stop | Out-Null
        } else {
            [void][IO.Directory]::CreateSymbolicLink($link, $fixture)
        }
        $linkCreated = $true
    } catch { $linkFailure = $_.Exception.Message }
    if ($linkCreated) {
        try {
            $linked = @(Show-DirTreeStats -Path $fixture -Level 0 -PassThru @common)
            Assert-RootTotals $linked[0] 3 15 'a cyclic directory link is not followed'
            Assert-True $linked[0].HasExclusions 'skipped links are reported as exclusions'
            Assert-True (-not $linked[0].Incomplete) 'link policy preserves Incomplete semantics'
            Assert-Equal 0 $linked[0].ScanErrors 'skipping a link is not an access error'
            Write-Host 'PASS cyclic junction/symlink is skipped without duplicate counts.'
        } finally { [IO.Directory]::Delete($link) }
    } else {
        Write-Host "SKIP link creation: $linkFailure"
    }

    $treeText = Get-TestText { Show-DirTreeStats -Path $fixture -Level 1 -View Tree -Ascii -Color Never -Header -Summary -Bar -ShowP @common }
    Assert-True ($treeText -match 'Alpha' -and $treeText -match 'Beta') 'tree text includes displayed branches'
    Assert-True (-not $treeText.Contains([char]27)) 'Color Never emits no ANSI escape sequences'
    $tableText = Get-TestText { Show-DirTreeStats -Path $fixture -Level 1 -View Table -Color Never -Units SI @common }
    Assert-True ($tableText -match 'Alpha' -and $tableText -match 'Beta') 'table text includes displayed branches'
    $longName = 'long-name-' + ('x' * 140)
    $longDirectory = Join-Path $fixture $longName
    [void][IO.Directory]::CreateDirectory($longDirectory)
    try {
        $narrow = Get-TestText { Show-DirTreeStats -Path $fixture -Level 1 -Color Never -Ascii -Width 80 @common }
        foreach ($line in ($narrow -split '\r?\n')) {
            Assert-True ($line.Length -le 80) 'explicit width prevents a long ASCII name from overflowing'
        }
        $full = Get-TestText { Show-DirTreeStats -Path $fixture -Level 1 -Color Never -Width 80 -FullName @common }
        Assert-True ($full.Contains($longName)) 'FullName preserves the complete display name'
        $structured = @(Show-DirTreeStats -Path $fixture -Level 1 -Width 80 -PassThru @common)
        $longRow = @($structured | Where-Object Name -eq $longName)
        Assert-Equal 1 $longRow.Count 'display clipping never changes structured names'
        Assert-Equal $longDirectory $longRow[0].Path 'display clipping never changes structured paths'
    } finally { [IO.Directory]::Delete($longDirectory) }
    Write-Host 'PASS tree/table output, ShowP compatibility, ANSI-free text, and long-name handling.'

    Assert-Throws { Show-DirTreeStats -Path (Join-Path $work 'missing') -PassThru @common } 'missing roots produce a terminating error with ErrorAction Stop'
    Assert-Throws { Show-DirTreeStats -Path $rootFile -PassThru @common } 'a file cannot be used as a directory root'
    Assert-Throws { Show-DirTreeStats -Path $fixture -Level -1 -PassThru @common } 'negative display depth is rejected'
    Assert-Throws { Show-DirTreeStats -Path $fixture -ScanDepth -1 -PassThru @common } 'negative scan depth is rejected'
    Assert-Throws { Show-DirTreeStats -Path $fixture -Top -1 -PassThru @common } 'negative Top is rejected'
    Assert-Throws { Show-DirTreeStats -Path $fixture -SortBy Typo -PassThru @common } 'unknown sort keys are rejected'
    $strict = @(Show-DirTreeStats -Path $fixture -Level 0 -PassThru -FailOnError -ShowErrors @common)
    Assert-RootTotals $strict[0] 3 15 'strict mode leaves successful counts unchanged'
    Write-Host 'PASS invalid paths, parameter validation, and strict-mode success.'

    # Exercise invocation from a separate script scope, then repeat in this scope.
    $scriptCaller = Join-Path $work 'Invoke-FromScript.ps1'
    [IO.File]::WriteAllText($scriptCaller, @'
param([string] $TestModule, [string] $TestPath, [string] $TestConfig)
Import-Module -Name $TestModule -Force -ErrorAction Stop
Show-DirTreeStats -Path $TestPath -Level 0 -PassThru -ConfigPath $TestConfig -ErrorAction Stop
'@)
    foreach ($run in 1..2) {
        $scriptResult = @(& $scriptCaller -TestModule $moduleFile -TestPath $fixture -TestConfig $config)
        Assert-Equal 1 $scriptResult.Count "separate script invocation $run returns one root"
        Assert-RootTotals $scriptResult[0] 3 15 "separate script invocation $run"
        $afterImport = @(Show-DirTreeStats -Path $fixture -Level 0 -PassThru @common)
        Assert-RootTotals $afterImport[0] 3 15 "invocation after import $run"
    }
    Assert-True ((Get-Command Show-DirTreeStats -CommandType Function).Parameters.ContainsKey('PassThru')) 'function remains registered after all invocations'
    Write-Host 'PASS repeated imports, caller script scopes, and persistent command registration.'
    $wholeSuite.Stop()
    Write-Host ('PASS: {0} assertions; suite {1:N2} s; first scan {2:N2} ms, warm scan {3:N2} ms.' -f $script:assertionCount, $wholeSuite.Elapsed.TotalSeconds, $timings[0], $timings[1])
} finally {
    $PSDefaultParameterValues = $previousDefaults
    if ([IO.Directory]::Exists($work)) {
        # The only recursive removal is the uniquely named directory created above.
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop
    }
}
