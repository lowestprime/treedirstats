<#
.SYNOPSIS
Opt-in comparison of the bundled, unchanged v2 function body and v3 module.
.DESCRIPTION
Requires -Run. Creates 20,101 small files (308,653 logical bytes) and 110 child
folders in a unique temporary directory. The filesystem may allocate much more
space than the files' logical lengths. Never run this as an automatic self-test.

Uses two warmups and alternating timed trials. Full recursive counts, display
level 1, and name ordering match. Default timings include function dispatch,
configuration, traversal, aggregation, sorting, and object output. -Text captures
102 formatted strings instead; it does not measure terminal drawing latency.

Exact counts are checked outside each timed interval. C# compilation and module
import are reported separately. Allocation measurements are calling-thread
managed allocations, not peak RAM. No universal or Windows speedup is implied.

Run in a fresh process with -NoProfile for reproducible initialization timings.
The legacy fixture is parsed without executing its global function declaration:
its unchanged function body is bound under a local benchmark-only name.
.PARAMETER Run
Explicitly opt into creating the temporary 20,101-file benchmark fixture.
.PARAMETER Text
Measure captured text output instead of PassThru object output.
.PARAMETER Trials
Timed trials per implementation, 1 through 101. Default 7; two warmups are extra.
.PARAMETER JsonPath
Optional output JSON path. Default: a unique file in the OS temporary directory.
.PARAMETER KeepFixture
Keep the generated fixture for inspection. The JSON includes its full path.
.EXAMPLE
pwsh -NoLogo -NoProfile -File ./tests/Benchmark-Show-DirTreeStats.ps1 -Run
.EXAMPLE
pwsh -NoLogo -NoProfile -File ./tests/Benchmark-Show-DirTreeStats.ps1 -Run -Text -Trials 7 -JsonPath ./text-benchmark.json
#>
[CmdletBinding()]
param(
    [switch] $Run,
    [switch] $Text,
    [ValidateRange(1, 101)][int] $Trials = 7,
    [string] $JsonPath,
    [switch] $KeepFixture
)
if (-not $Run) {
    Write-Host 'No benchmark run. To create the temporary 20,101-file fixture, invoke this script with -Run.'
    Write-Host 'Optional: -Text, -Trials 7, -JsonPath ./benchmark.json, -KeepFixture. See Get-Help on this script.'
    return
}
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$PSDefaultParameterValues = @{}
$packageRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $packageRoot 'DirTreeStats/DirTreeStats.psd1'
$enginePath = Join-Path $packageRoot 'DirTreeStats/DirTreeStats.Engine.cs'
$legacyPath = Join-Path $PSScriptRoot 'fixtures/Show-DirTreeStats.v2.ps1'
if ([string]::IsNullOrWhiteSpace($JsonPath)) {
    $JsonPath = Join-Path ([IO.Path]::GetTempPath()) ('Show-DirTreeStats-benchmark-' + [guid]::NewGuid().ToString('N') + '.json')
}
$provider = $null; $drive = $null
$JsonPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($JsonPath, [ref]$provider, [ref]$drive)
if ($provider.Name -ne 'FileSystem') { throw 'JsonPath must be a filesystem path.' }
$tokens = $null; $parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($legacyPath, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw "Cannot parse bundled legacy fixture: $($parseErrors[0].Message)" }
$definitions = @($ast.FindAll({
    param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'global:Show-DirTreeStats'
}, $false))
if ($definitions.Count -ne 1) { throw 'Expected exactly one Show-DirTreeStats function in the legacy fixture.' }
Set-Item -LiteralPath 'Function:script:Invoke-DtsV2Benchmark' -Value $definitions[0].Body.GetScriptBlock()
$legacyCommand = Get-Command Invoke-DtsV2Benchmark -CommandType Function -ErrorAction Stop

$engineAlreadyLoaded = $null -ne ('DirTreeStats.V3_1_0.Scanner' -as [type])
$compileClock = [Diagnostics.Stopwatch]::StartNew()
if (-not $engineAlreadyLoaded) { Add-Type -LiteralPath $enginePath -ErrorAction Stop }
$compileClock.Stop()
$importClock = [Diagnostics.Stopwatch]::StartNew()
Import-Module -Name $modulePath -Scope Local -Force -ErrorAction Stop
$importClock.Stop()
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('DTS-benchmark-' + [guid]::NewGuid().ToString('N'))
$configPath = Join-Path ([IO.Path]::GetTempPath()) ('DTS-benchmark-config-not-created-' + [guid]::NewGuid().ToString('N') + '.json')
$expectedFiles = 0L; $expectedBytes = 0L; $expectedDirectories = 0L
try {
    $null = [IO.Directory]::CreateDirectory($fixture)
    for ($d = 0; $d -lt 100; $d++) {
        $directory = Join-Path $fixture ('dir_{0:D3}' -f $d)
        $null = [IO.Directory]::CreateDirectory($directory)
        $expectedDirectories++
        for ($f = 0; $f -lt 200; $f++) {
            $size = 1 + ($f % 31)
            [IO.File]::WriteAllBytes((Join-Path $directory ('file_{0:D4}.dat' -f $f)), [byte[]]::new($size))
            $expectedFiles++; $expectedBytes += $size
        }
    }
    $nested = $fixture
    for ($d = 0; $d -lt 10; $d++) {
        $nested = Join-Path $nested 'nested'
        $null = [IO.Directory]::CreateDirectory($nested)
        $expectedDirectories++
        for ($f = 0; $f -lt 10; $f++) {
            $size = $f + 1
            [IO.File]::WriteAllBytes((Join-Path $nested ('deep_{0:D2}.dat' -f $f)), [byte[]]::new($size))
            $expectedFiles++; $expectedBytes += $size
        }
    }
    [IO.File]::WriteAllBytes((Join-Path $fixture 'root.dat'), [byte[]](1,2,3))
    $expectedFiles++; $expectedBytes += 3

    function Assert-DtsBenchmarkRows($Rows, [string] $Implementation) {
        if ($Rows.Count -ne 102 -or $Rows[0].TotalFiles -ne $expectedFiles -or
            $Rows[0].TotalBytes -ne $expectedBytes -or $Rows[0].Incomplete) {
            throw "$Implementation benchmark correctness mismatch."
        }
        $root = $Rows[0]
        if ($root.DirectFiles -ne 1 -or $root.DirectBytes -ne 3) { throw "$Implementation root direct totals differ." }
        $rootName = [IO.Path]::GetFileName($fixture)
        $expectedNames = @($rootName) + @(0..99 | ForEach-Object { 'dir_{0:D3}' -f $_ }) + @('nested')
        for ($i = 0; $i -lt $Rows.Count; $i++) {
            if ($Rows[$i].Name -cne $expectedNames[$i] -or $Rows[$i].Depth -ne $(if ($i -eq 0) { 0 } else { 1 })) {
                throw "$Implementation row ordering/depth mismatch."
            }
        }
    }
    # Text mode still verifies complete object totals before any timed trials.
    Assert-DtsBenchmarkRows @(& $legacyCommand -Path $fixture -Level 1 -PassThru) 'v2'
    Assert-DtsBenchmarkRows @(DirTreeStats\Show-DirTreeStats -Path $fixture -Level 1 -PassThru -ConfigPath $configPath) 'v3'

    function Measure-DtsBenchmark([string] $Implementation) {
        $allocatedBefore = [GC]::GetAllocatedBytesForCurrentThread()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        if ($Implementation -eq 'v2') {
            $rows = if ($Text) { @(& $legacyCommand -Path $fixture -Level 1) }
                    else { @(& $legacyCommand -Path $fixture -Level 1 -PassThru) }
        } else {
            $rows = if ($Text) { @(DirTreeStats\Show-DirTreeStats -Path $fixture -Level 1 -ConfigPath $configPath -Color Never -Width 120) }
                    else { @(DirTreeStats\Show-DirTreeStats -Path $fixture -Level 1 -ConfigPath $configPath -PassThru) }
        }
        $clock.Stop()
        $allocatedAfter = [GC]::GetAllocatedBytesForCurrentThread()
        if ($Text) {
            if ($rows.Count -ne 102 -or @($rows | Where-Object { $_ -isnot [string] }).Count) {
                throw "$Implementation text output mismatch."
            }
        } else { Assert-DtsBenchmarkRows $rows $Implementation }
        [pscustomobject]@{
            Implementation = $Implementation
            Milliseconds = $clock.Elapsed.TotalMilliseconds
            AllocatedBytesOnThread = $allocatedAfter - $allocatedBefore
            OutputRows = $rows.Count
            TotalFiles = $expectedFiles; TotalBytes = $expectedBytes
        }
    }
    $warmups = @((Measure-DtsBenchmark 'v2'), (Measure-DtsBenchmark 'v3'), (Measure-DtsBenchmark 'v2'), (Measure-DtsBenchmark 'v3'))
    $measurements = [Collections.Generic.List[object]]::new()
    for ($trial = 1; $trial -le $Trials; $trial++) {
        $order = if ($trial % 2 -eq 1) { @('v2', 'v3') } else { @('v3', 'v2') }
        foreach ($implementation in $order) {
            $measurement = Measure-DtsBenchmark $implementation
            $measurement | Add-Member -NotePropertyName Trial -NotePropertyValue $trial
            $measurements.Add($measurement)
        }
    }
    function Get-DtsMedian($Values) {
        $ordered = @($Values | Sort-Object)
        $middle = [int][Math]::Floor($ordered.Count / 2)
        if ($ordered.Count % 2 -eq 1) { $ordered[$middle] }
        else { ($ordered[$middle - 1] + $ordered[$middle]) / 2 }
    }
    $v2 = @($measurements | Where-Object Implementation -eq 'v2')
    $v3 = @($measurements | Where-Object Implementation -eq 'v3')
    $v2Median = Get-DtsMedian $v2.Milliseconds
    $v3Median = Get-DtsMedian $v3.Milliseconds
    $report = [pscustomobject]@{
        TimestampUtc = [datetime]::UtcNow.ToString('o')
        PowerShell = $PSVersionTable.PSVersion.ToString()
        Runtime = [Runtime.InteropServices.RuntimeInformation]::FrameworkDescription
        OperatingSystem = [Runtime.InteropServices.RuntimeInformation]::OSDescription
        Architecture = [Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture.ToString()
        Mode = $(if ($Text) { 'Captured text' } else { 'PassThru objects' })
        Tree = [pscustomobject]@{
            Files = $expectedFiles; Bytes = $expectedBytes; DirectoriesExcludingRoot = $expectedDirectories
            DisplayedRows = 102; BroadDirectories = 100; DeepLevels = 10; Root = $fixture
            RetainedAfterRun = [bool]$KeepFixture
        }
        Protocol = "Generated local tree; 2 warmups per implementation after correctness preflight; alternating order; $Trials timed trials per implementation; no forced GC; full recursion/display depth 1; progress disabled; metadata enumeration without file-content reads."
        SourceSHA256 = [ordered]@{
            LegacyFixture = (Get-FileHash -LiteralPath $legacyPath -Algorithm SHA256).Hash
            Module = (Get-FileHash -LiteralPath (Join-Path $packageRoot 'DirTreeStats/DirTreeStats.psm1') -Algorithm SHA256).Hash
            Engine = (Get-FileHash -LiteralPath $enginePath -Algorithm SHA256).Hash
        }
        EngineAlreadyLoaded = $engineAlreadyLoaded
        CompileMilliseconds = $compileClock.Elapsed.TotalMilliseconds
        ImportMilliseconds = $importClock.Elapsed.TotalMilliseconds
        V2MedianMilliseconds = $v2Median
        V3MedianMilliseconds = $v3Median
        MeasuredSpeedRatio = $v2Median / $v3Median
        V2MedianAllocatedBytesOnThread = (Get-DtsMedian $v2.AllocatedBytesOnThread)
        V3MedianAllocatedBytesOnThread = (Get-DtsMedian $v3.AllocatedBytesOnThread)
        AllocationMeaning = 'GC.GetAllocatedBytesForCurrentThread delta; calling-thread managed allocations, NOT peak RAM.'
        Limitations = @(
            'Warm filesystem-cache measurements apply only to the recorded machine, runtime, and generated tree.'
            'Text mode captures strings; it does not measure terminal painting latency.'
            'Compilation/import occur once outside timed trials and are reported separately.'
            'No cache flush or forced garbage collection; alternating order reduces but does not eliminate timing noise.'
            'Legacy global declaration is not executed; its exact unchanged function body runs under a local benchmark name.'
        )
        Warmups = $warmups
        Trials = $measurements
    }
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($JsonPath))
    $report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $JsonPath -Encoding utf8
    $report | Select-Object Mode, PowerShell, Runtime, V2MedianMilliseconds, V3MedianMilliseconds,
        MeasuredSpeedRatio, V2MedianAllocatedBytesOnThread, V3MedianAllocatedBytesOnThread,
        CompileMilliseconds, ImportMilliseconds | Format-List
    Write-Host "Benchmark JSON: $JsonPath"
    if ($KeepFixture) { Write-Host "Retained fixture: $fixture" }
} finally {
    if (-not $KeepFixture -and [IO.Directory]::Exists($fixture)) { [IO.Directory]::Delete($fixture, $true) }
}
