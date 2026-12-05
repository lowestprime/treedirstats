# Show-DirTreeStats 3.1.0. Module import registers commands; scanning compiles the engine once.
Set-StrictMode -Version 3.0
$script:Version = '3.1.0'
$script:DisplayTypeReady = $false
$script:Builtins = [ordered]@{
    Level = [int]::MaxValue; ScanDepth = [int]::MaxValue
    SortBy = 'Name'; Order = 'Auto'; Top = 0
    Header = $false; ShowProgress = $false
    View = 'Tree'; Units = 'IEC'; Color = 'Auto'; Theme = 'Ocean'; Icons = 'Auto'
    Ascii = $false; Width = 0; FullName = $false; Bar = $false
    ExcludeDirectory = @(); ExcludeFile = @()
    FailOnError = $false; ShowErrors = $false; Summary = $false
    ExportFormat = @(); OutputDirectory = ''
}
$script:Choices = @{
    SortBy = @('Name', 'Size', 'Files', 'Modified', 'Created', 'NewestFile', 'DirectSize', 'DirectFiles', 'None')
    Order = @('Auto', 'Ascending', 'Descending')
    View = @('Tree', 'Table'); Units = @('IEC', 'SI'); Color = @('Auto', 'Always', 'Never')
    Theme = @('Ocean', 'Sunset', 'Mono'); Icons = @('Auto','Unicode','Nerd','None')
}

function Get-DtsConfigPath([string] $Requested) {
    $candidate = if (-not [string]::IsNullOrWhiteSpace($Requested)) { $Requested }
                 elseif (-not [string]::IsNullOrWhiteSpace($env:DIRTREESTATS_CONFIG)) { $env:DIRTREESTATS_CONFIG }
                 else { $null }
    if ($candidate) {
        $provider = $null; $drive = $null
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
            $candidate, [ref]$provider, [ref]$drive)
        if ($provider.Name -ne 'FileSystem') { throw 'ConfigPath must be a filesystem path.' }
        return $resolved
    }
    $base = if ($IsWindows) { [Environment]::GetFolderPath('LocalApplicationData') }
            elseif ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME }
            else { Join-Path $HOME '.config' }
    Join-Path $base 'DirTreeStats/settings.json'
}

function Assert-DtsSetting([string] $Name, $Value) {
    if (-not $script:Builtins.Contains($Name)) { throw "Unknown default '$Name'. Use -ShowConfig to list supported defaults." }
    if ($script:Choices.ContainsKey($Name)) {
        if ($Value -isnot [string] -or $Value -notin $script:Choices[$Name]) {
            throw "Invalid default $Name. Allowed: $($script:Choices[$Name] -join ', ')."
        }
        return
    }
    if ($Name -in @('Level', 'ScanDepth', 'Top', 'Width')) {
        if ($Value -isnot [int] -and $Value -isnot [long]) { throw "Default $Name must be an integer." }
        if ($Value -lt 0 -or $Value -gt [int]::MaxValue) { throw "Default $Name must be between 0 and 2147483647." }
        if ($Name -eq 'Width' -and ($Value -gt 4096 -or ($Value -ne 0 -and $Value -lt 40))) {
            throw 'Width must be 0 (automatic) or between 40 and 4096.'
        }
        return
    }
    if ($Name -eq 'OutputDirectory') {
        if ($Value -isnot [string]) { throw 'OutputDirectory default must be a string.' }
        return
    }
    if ($Name -eq 'ExportFormat') {
        if ($Value -isnot [System.Collections.IList]) { throw 'ExportFormat default must be an array.' }
        foreach ($format in $Value) {
            if ($format -isnot [string] -or $format -notin @('Markdown','Text','Csv','Json')) {
                throw 'ExportFormat accepts Markdown, Text, Csv, or Json.'
            }
        }
        return
    }
    if ($Name -in @('ExcludeDirectory', 'ExcludeFile')) {
        if ($Value -isnot [System.Collections.IList]) { throw "Default $Name must be a JSON array of basename patterns." }
        foreach ($pattern in $Value) {
            if ($pattern -isnot [string] -or [string]::IsNullOrEmpty($pattern) -or $pattern.Contains('/')) {
                throw "$Name requires nonempty basename patterns, not paths."
            }
        }
        return
    }
    if ($Value -isnot [bool] -and $Value -isnot [System.Management.Automation.SwitchParameter]) {
        throw "Default $Name must be true or false."
    }
}

function Read-DtsDefaults([string] $ConfigFile, [switch] $IgnoreExisting) {
    $saved = @{}
    if (-not $IgnoreExisting -and [IO.File]::Exists($ConfigFile)) {
        try {
            $json = [IO.File]::ReadAllText($ConfigFile) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
            if ($json -isnot [System.Collections.IDictionary] -or
                -not $json.ContainsKey('SchemaVersion') -or $json.SchemaVersion -ne 1 -or
                -not $json.ContainsKey('Defaults') -or $json.Defaults -isnot [System.Collections.IDictionary]) {
                throw 'Expected SchemaVersion=1 and a Defaults object.'
            }
            foreach ($key in $json.Keys) {
                if ($key -notin @('SchemaVersion', 'Defaults')) { throw "Unknown configuration member '$key'." }
            }
            foreach ($key in $json.Defaults.Keys) {
                Assert-DtsSetting $key $json.Defaults[$key]
                $saved[$key] = $json.Defaults[$key]
            }
        }
        catch { throw "Cannot use defaults at '$ConfigFile': $($_.Exception.Message) Use -ResetDefaults to reset this file." }
    }
    return ,$saved
}

function Get-DtsConfiguration([string] $ConfigFile, [hashtable] $Saved, [System.Collections.IDictionary] $Bound) {
    $defaults = [ordered]@{}
    $sources = [ordered]@{}
    foreach ($key in $script:Builtins.Keys) {
        $defaults[$key] = $script:Builtins[$key]
        $sources[$key] = 'Built-in'
        if ($Saved.ContainsKey($key)) { $defaults[$key] = $Saved[$key]; $sources[$key] = 'Saved' }
        if ($null -ne $Bound -and $Bound.ContainsKey($key)) {
            $v = $Bound[$key]
            if ($v -is [System.Management.Automation.SwitchParameter]) { $v = [bool]$v }
            $defaults[$key] = $v
            $sources[$key] = 'Invocation / PowerShell defaults'
        }
    }
    [pscustomobject]@{ Version = $script:Version; ConfigPath = $ConfigFile
        Exists = [IO.File]::Exists($ConfigFile); Defaults = $defaults; Sources = $sources }
}

function Write-DtsHelp {
    $helpText = @'
Show-DirTreeStats {VERSION}
Directory totals, sorted trees, and explicit scan controls. PowerShell 7.4+.

START HERE
  Show-DirTreeStats                              Show this help; no scan.
  Show-DirTreeStats --help                       Same as -Help or -h.
  Show-DirTreeStats -Version                     Installed version (--version also works).
  Show-DirTreeStats . -Level 1 -SortBy Size       Current folder, biggest children first.
  Show-DirTreeStats 'C:\projects\my project' -Level 1 -SortBy Modified -ShowP

SCAN INPUT AND DEPTH
  -Path <string[]>       Literal directory path(s), positional; alias -LiteralPath.
                        Quote spaces. Wildcards are not expanded. ~ and PS drives work.
                        An explicit path is required for scans; . means current folder.
  -Level <int>          Display depth, root=0. Default unlimited. Full totals remain.
  -ScanDepth <int>      Traversal depth, root=0. Default unlimited. Skipped subtrees
                        set Truncated/Incomplete; reported sizes are lower bounds.
  -ExcludeDirectory <patterns[]>   Skip matching descendant directory basenames.
  -ExcludeFile <patterns[]>        Skip matching file basenames.
                        Patterns use * and ?, case-insensitive; backslash escapes.
                        No exclusions are enabled by default. Do not use full paths.
  -FailOnError          Stop at the first filesystem error (default: count and continue).
  -ShowErrors           Print up to 20 diagnostic samples on the warning stream.
  -ShowProgress         Opt-in counts/elapsed progress; abbreviation -ShowP preserved.
                        Ctrl+C cancels; a blocked OS call may delay cancellation.

SORTING AND ROWS
  -SortBy Name|Size|Files|Modified|Created|NewestFile|DirectSize|DirectFiles|None
    Name         Directory name; case-insensitive ordinal, deterministic tie-breaks.
    Size/Files   Included recursive bytes / file count.
    Modified     Directory's OWN last-write timestamp, not newest descendant content.
    Created      Directory creation timestamp (platform-dependent semantics).
    NewestFile   Latest last-write timestamp among counted descendant files.
    DirectSize/DirectFiles   Immediate files only.
    None         Filesystem enumeration order; no guaranteed stable order.
  -Order Auto|Ascending|Descending
                        Auto: Name ascending; numbers/dates descending.
                        All siblings and explicitly supplied roots use this order.
                        Ties resolve by name/path; absent newest-file dates sort last.
  -Top <int>            Keep first N children per parent AFTER sorting; 0=all.
                        Totals still include hidden rows. Explicit roots are retained.

PRESENTATION
  -View Tree|Table      Tree is default. Table removes branch drawing.
  -Header               Aligned column headings (Table always has headings).
  -Bar                  Relative size bar and percentage of the containing directory.
  -Width <int>          40..4096 display columns; 0=terminal width (fallback 120).
  -FullName             Disable display clipping. Objects always keep full names/paths.
  -Units IEC|SI         IEC: KiB/MiB/GiB (1024). SI: kB/MB/GB (1000).
  -Color Auto|Always|Never   Auto uses terminal capability/pipeline/redirection checks.
  -Theme Ocean|Sunset|Mono    Color palette for terminal text (default Ocean).
  -Icons Auto|Unicode|Nerd|None  Icons for directory labels; Auto uses Unicode in color terminals.
                        Use -Color Never for ANSI-free captured text.
                        Narrow widths drop optional date/bar columns first.
  -Ascii                ASCII branches/bars/ellipsis; useful for plain logs.
  -Summary              Counts, elapsed timings, throughput, and scan-policy notes.
                        With -PassThru, summary uses the information stream.
  -PassThru             Emit typed, uncolored objects instead of formatted text.
                        No version banner or summary text enters the object stream.

EXPORTS (one scan; UTF-8 files without presentation color codes)
  -ExportFormat Markdown,Text,Csv,Json  Export one or more formats; alias -Export.
  -OutputDirectory <path>              Destination directory (default: current directory).
  -OutputName <name>                  Optional filename stem without an extension.
  -ExportOnly                         Save files without printing the tree or objects.
  Unique human-readable filenames include the root, sort, depth, and timestamp.
  Existing files are never overwritten; format groups share a collision-safe stem.
  Text/Markdown keep full labels regardless of terminal width; JSON/CSV keep exact fields.
  CSV preserves literal data; treat formula-like names as text when opening in a spreadsheet.
  Filenames use UTC timestamps. Export receipts use the information stream;
  -InformationAction SilentlyContinue hides them.
  Save: Show-DirTreeStats -SaveDefaults -OutputDirectory 'C:\Reports'
  Example: Show-DirTreeStats . -Level 1 -SortBy Size -Export Markdown,Text -OutputDirectory ./reports -ExportOnly

DEFAULTS (JSON; never executable code)
  -ShowConfig           Return effective Defaults, Sources, Version, and ConfigPath.
  -SaveDefaults         Save ONLY supplied configurable options; never scan.
  -ResetDefaults        Remove this tool's settings file; restore built-in defaults.
  -ConfigPath <path>    Override settings path (also DIRTREESTATS_CONFIG environment).
                        Default: LocalAppData\DirTreeStats on Windows;
                        XDG_CONFIG_HOME/DirTreeStats or ~/.config/DirTreeStats elsewhere.
  Precedence: invocation / PSDefaultParameterValues > saved defaults > built-ins.
  Save: Show-DirTreeStats -SaveDefaults -SortBy Modified -Order Descending -Level 1
  View: Show-DirTreeStats -ShowConfig | Select-Object -ExpandProperty Defaults
  Reset: Show-DirTreeStats -ResetDefaults
  Switch override: -ShowProgress:$false or -Bar:$false. Empty pattern array clears
  saved exclusions: Show-DirTreeStats -SaveDefaults -ExcludeDirectory @()
  Do not set a PowerShell default for Path; supply scan paths explicitly.

EXAMPLES
  Show-DirTreeStats 'C:\projects\example-project' -Level 1 -SortBy Size -Top 15 -Bar -Header -ShowP
  Show-DirTreeStats 'C:\projects\example-project' -Level 1 -SortBy Modified -Order Descending -Header
  Show-DirTreeStats . -Level 1 -SortBy NewestFile -Header
  Show-DirTreeStats . -Level 1 -ScanDepth 1 -SortBy Size
  Show-DirTreeStats . -Level 2 -ExcludeDirectory '.git','.venv*','node_modules' -Summary
  Show-DirTreeStats 'C:\projects','D:\archive' -Level 0 -SortBy Size
  $rows = Show-DirTreeStats . -Level 1 -PassThru
  $rows | Where-Object Depth -eq 1 | Sort-Object TotalBytes -Descending | Select-Object Name,TotalFiles,TotalBytes,LastWriteTimeUtc,Incomplete
  $rows | Export-Csv .\directory-stats.csv -NoTypeInformation
  Show-DirTreeStats . -Level 1 -Export Markdown,Text -OutputDirectory ./reports
  Show-DirTreeStats . -Level 1 -Color Never -Ascii | Set-Content .\tree.txt

OBJECT FIELDS AND ACCURACY
  Identity: Version, Path, Name, RootPath, ParentPath, Depth.
  Counts: DirectFiles, DirectBytes, TotalFiles, TotalBytes,
          DirectDirectories, TotalDirectories (discovered descendants, excludes root).
  Dates: LastWriteTimeUtc, CreationTimeUtc, NewestFileTimeUtc,
         ScanStartedUtc, ScanCompletedUtc. Display dates are local time.
  Status: Incomplete, Truncated, ScanErrors, SkippedDirectories,
          ExcludedDirectories, ExcludedFiles, SkippedReparsePoints, HasExclusions,
          IsReparsePointRoot, OmittedChildren, PercentOfParent.
  Incomplete = filesystem errors or depth truncation. HasExclusions independently
  records filters/reparse omissions. "Complete" means under this scan policy.
  Hidden/system entries are included. ALL descendant reparse points are skipped
  (including some cloud placeholders). An explicitly selected linked root is allowed.
  Bytes are logical file lengths, not allocated space or guaranteed recoverable space.
  Hard-linked paths count separately. Overlapping roots are separate inventories.
  A live scan is not an atomic snapshot; files can change while being enumerated.
  Neither -Level nor -Top avoids deep I/O. Use -ScanDepth/explicit exclusions to
  reduce work; those options intentionally change the included totals.

STANDARD POWERSHELL
  Get-Help Show-DirTreeStats -Full / -Examples / -Parameter *
  Common parameters: -Verbose -Debug -ErrorAction -WarningAction -InformationAction
  -ErrorVariable -WarningVariable -InformationVariable -OutVariable -OutBuffer
  -PipelineVariable -ProgressAction (when supported by your PowerShell).
  -WhatIf/-Confirm protect configuration writes and exports; -WhatIf never scans.
  Only --help/--version are GNU-style tokens. Use PowerShell -Name syntax otherwise.
'@
    $helpText.Replace('{VERSION}', $script:Version)
}

function Format-DtsSize([long] $Bytes, [string] $Units) {
    $base = if ($Units -eq 'SI') { 1000.0 } else { 1024.0 }
    $labels = if ($Units -eq 'SI') { @('B','kB','MB','GB','TB','PB','EB') } else { @('B','KiB','MiB','GiB','TiB','PiB','EiB') }
    $value = [double]$Bytes; $i = 0
    while ($value -ge $base -and $i -lt ($labels.Count - 1)) { $value /= $base; $i++ }
    if ($i -eq 0) { return ('{0:N0} B' -f $Bytes) }
    '{0:N2} {1}' -f $value, $labels[$i]
}

function Get-DtsSortedNodes($Nodes, [string] $SortBy, [string] $Order) {
    return ,([DirTreeStats.V3_1_0.NodeSorter]::Sort($Nodes, $SortBy, $Order))
}

function Get-DtsSafeLabel([string] $Text) {
    [DirTreeStats.V3_1_0.TerminalText]::SafeLabel($Text)
}

function Get-DtsCellWidth([string] $Text) {
    [DirTreeStats.V3_1_0.TerminalText]::MeasureCells($Text)
}

function Format-DtsLabel([string] $Text, [int] $Cells, [bool] $Ascii, [bool] $NoClip) {
    [DirTreeStats.V3_1_0.TerminalText]::FitLabel($Text, $Cells, $Ascii, $NoClip)
}

function New-DtsRows($Roots, $Settings, [datetime] $Started, [datetime] $Completed) {
    return ,([DirTreeStats.V3_1_0.Projector]::Build(
        $Roots, $Settings.Level, $Settings.Top, $Settings.SortBy, $Settings.Order,
        $Settings.Ascii, ($Settings.View -eq 'Table'), $Started, $Completed))
}

function Write-DtsRows($Rows, $Settings, [bool] $UseColor) {
    $width = [int]$Settings.Width
    if ($width -eq 0) {
        try { $width = [int]$Host.UI.RawUI.WindowSize.Width } catch { $width = 120 }
        if ($width -lt 40) { $width = 120 }
        $width = [Math]::Min(4096, $width)
    }
    $palette = Get-DtsPalette $Settings.Theme
    $nameWidth = 9; $filesWidth = 5; $sizeWidth = 4; $statusWidth = 0
    $dateKey = switch ($Settings.SortBy) {
        'Modified' { 'LastWriteTimeUtc' }; 'Created' { 'CreationTimeUtc' }; 'NewestFile' { 'NewestFileTimeUtc' }
        default { if ($Settings.View -eq 'Table') { 'LastWriteTimeUtc' } else { '' } }
    }
    foreach ($row in $Rows) {
        if ($row.Marker) { continue }
        $v = $row.Value
        $row.Files = '[{0:N0} {1}]' -f $v.TotalFiles, $(if ($v.TotalFiles -eq 1) { 'file' } else { 'files' })
        $row.Size = Format-DtsSize $v.TotalBytes $Settings.Units
        $row.Status = $(if ($v.Incomplete) { '[partial]' } else { '' }) + $(if ($v.HasExclusions) { '[filtered]' } else { '' })
        $filesWidth = [Math]::Max($filesWidth, $row.Files.Length)
        $sizeWidth = [Math]::Max($sizeWidth, $row.Size.Length)
        $statusWidth = [Math]::Max($statusWidth, $row.Status.Length)
        $nameWidth = [Math]::Max($nameWidth, (Get-DtsCellWidth (Get-DtsDisplayLabel $row $Settings.Icons $UseColor $Settings.Ascii)))
    }
    $barEnabled = [bool]$Settings.Bar
    $fixed = 4 + $filesWidth + $sizeWidth
    if ($statusWidth) { $fixed += 2 + $statusWidth }
    if ($dateKey) { $fixed += 18 }
    if ($barEnabled) { $fixed += 21 }
    # On narrow terminals prioritize the directory, files, size, and partial status.
    if (-not $Settings.FullName -and $width - $fixed -lt 12 -and $barEnabled) { $barEnabled = $false; $fixed -= 21 }
    if (-not $Settings.FullName -and $width - $fixed -lt 12 -and $dateKey) { $dateKey = ''; $fixed -= 18 }
    if (-not $Settings.FullName) { $nameWidth = [Math]::Max(4, [Math]::Min($nameWidth, $width - $fixed)) }
    if ($Settings.Header -or $Settings.View -eq 'Table') {
        $heading = 'Directory'.PadRight($nameWidth) + '  ' + 'Files'.PadLeft($filesWidth) + '  ' + 'Size'.PadLeft($sizeWidth)
        if ($dateKey) {
            $title = switch ($dateKey) { 'CreationTimeUtc' { 'Created (local)' }; 'NewestFileTimeUtc' { 'Newest file' }; default { 'Modified (local)' } }
            $heading += '  ' + $title.PadRight(16)
        }
        if ($barEnabled) { $heading += '  ' + 'Share of parent'.PadRight(19) }
        if ($statusWidth) { $heading += '  Status' }
        if (-not $Settings.FullName) { $heading = (Format-DtsLabel $heading $width $Settings.Ascii $false).TrimEnd() }
        if ($UseColor) { $palette.Header + $heading + $palette.Reset } else { $heading }
        if ($UseColor) { $palette.Muted + ($(if ($Settings.Ascii) { '-' } else { '─' }) * [Math]::Min($width, (Get-DtsCellWidth $heading))) + $palette.Reset } else { '-' * [Math]::Min($width, (Get-DtsCellWidth $heading)) }
    }
    foreach ($row in $Rows) {
        if ($row.Marker) {
            $label = Format-DtsLabel $row.Label $width $Settings.Ascii $Settings.FullName
            if ($UseColor) { $palette.Muted + $label.TrimEnd() + $palette.Reset } else { $label.TrimEnd() }
            continue
        }
        $renderLabel = Get-DtsDisplayLabel $row $Settings.Icons $UseColor $Settings.Ascii
        $label = Format-DtsLabel $renderLabel $nameWidth $Settings.Ascii $Settings.FullName
        $nameColor = if ($row.Value.Incomplete) { $palette.Error } elseif ($row.Value.Depth -eq 0) { $palette.Root } else { $palette.Name }
        $sizeColor = if ($row.Value.Depth -eq 0) { $palette.Root } elseif ($row.Value.PercentOfParent -ge 50.0) { $palette.High }
                     elseif ($row.Value.PercentOfParent -ge 15.0) { $palette.Mid } else { $palette.Small }
        $segments = [Collections.Generic.List[object]]::new()
        $segments.Add(@{ Text = $label; Color = $nameColor })
        $segments.Add(@{ Text = '  ' + $row.Files.PadLeft($filesWidth); Color = $palette.Files })
        $segments.Add(@{ Text = '  ' + $row.Size.PadLeft($sizeWidth); Color = $sizeColor })
        if ($dateKey) {
            $date = $row.Value.$dateKey
            $dateText = if ($null -eq $date -or $date -eq [datetime]::MinValue) { '-' } else { $date.ToLocalTime().ToString('yyyy-MM-dd HH:mm') }
            $segments.Add(@{ Text = '  ' + $dateText.PadRight(16); Color = $palette.Date })
        }
        if ($barEnabled) {
            $count = [int][Math]::Round([Math]::Clamp($row.Value.PercentOfParent, 0.0, 100.0) / 10.0)
            $solid = if ($Settings.Ascii) { '#' } else { '█' }
            $empty = if ($Settings.Ascii) { '.' } else { '░' }
            $segments.Add(@{ Text = '  ' + ($solid * $count); Color = $sizeColor })
            $segments.Add(@{ Text = ($empty * (10 - $count)); Color = $palette.Muted })
            $segments.Add(@{ Text = (' {0,6:N1}%' -f $row.Value.PercentOfParent); Color = $sizeColor })
        }
        if ($statusWidth) {
            $segments.Add(@{ Text = '  '; Color = '' })
            if ($row.Value.Incomplete) { $segments.Add(@{ Text = '[partial]'; Color = $palette.Error }) }
            if ($row.Value.HasExclusions) { $segments.Add(@{ Text = '[filtered]'; Color = $palette.Warning }) }
        }
        # Color only known presentation segments, never text-matched filename contents.
        $builder = [Text.StringBuilder]::new()
        $used = 0
        foreach ($segment in $segments) {
            $piece = [string]$segment.Text
            $cells = Get-DtsCellWidth $piece
            $clipped = -not $Settings.FullName -and $used + $cells -gt $width
            if ($clipped) { $piece = (Format-DtsLabel $piece ([Math]::Max(0, $width - $used)) $Settings.Ascii $false).TrimEnd() }
            if ($UseColor -and $segment.Color -and $piece) { [void]$builder.Append($segment.Color).Append($piece).Append($palette.Reset) }
            else { [void]$builder.Append($piece) }
            $used += $cells
            if ($clipped) { break }
        }
        $builder.ToString().TrimEnd()
    }
}


# Presentation and persistence helpers intentionally do not modify the compiled scanner.
function Get-DtsDisplayLabel($Row, [string] $Icons, [bool] $UseColor, [bool] $Ascii) {
    $label = [string]$Row.Label
    if ($Row.Marker -or $Ascii -or $Icons -eq 'None' -or ($Icons -eq 'Auto' -and -not $UseColor)) { return $label }
    $icon = if ($Icons -eq 'Nerd') { if ($Row.Value.Depth -eq 0) { '' } else { '' } }
            elseif ($Row.Value.Depth -eq 0) { '◆' } else { '▸' }
    # Derive the prefix from the known basename, so branch-like text in a name is literal.
    $safeName = Get-DtsSafeLabel $Row.Value.Name
    $prefixLength = $label.Length - $safeName.Length
    if ($prefixLength -ge 0 -and $label.EndsWith($safeName, [StringComparison]::Ordinal)) {
        return $label.Substring(0, $prefixLength) + $icon + ' ' + $safeName
    }
    return $icon + ' ' + $label
}
function Get-DtsPalette([string] $Theme) {
    $c = [string][char]27 + '['
    $base = switch ($Theme) {
        Sunset { @{ Root='255;187;110'; Name='255;157;112'; Files='168;220;163'; Small='159;196;235'; Mid='255;205;128'; High='255;123;126'; Date='210;180;255'; Header='255;194;124'; Muted='135;146;162'; Warning='255;180;86'; Error='255;102;111' } }
        Mono   { @{ Root='245;245;245'; Name='210;210;210'; Files='198;198;198'; Small='172;172;172'; Mid='222;222;222'; High='255;255;255'; Date='180;180;180'; Header='236;236;236'; Muted='123;123;123'; Warning='220;220;220'; Error='255;255;255' } }
        default { @{ Root='120;211;255'; Name='107;188;255'; Files='135;225;170'; Small='146;207;255'; Mid='255;204;120'; High='255;115;129'; Date='196;172;252'; Header='96;210;255'; Muted='127;145;164'; Warning='255;204;107'; Error='255;115;129' } }
    }
    $palette = @{}
    foreach ($name in $base.Keys) { $palette[$name] = $c + '38;2;' + $base[$name] + 'm' }
    $palette.Reset = $c + '0m'
    return $palette
}
function Get-DtsExportDirectory([string] $Destination) {
    if ([string]::IsNullOrWhiteSpace($Destination)) {
        $cwd = Get-Location
        if ($cwd.Provider.Name -ne 'FileSystem') { throw 'The current directory is not a filesystem location; supply -OutputDirectory.' }
        return [IO.Path]::GetFullPath($cwd.ProviderPath)
    }
    $provider = $null; $drive = $null
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination, [ref]$provider, [ref]$drive)
    if ($provider.Name -ne 'FileSystem') { throw 'OutputDirectory must be a filesystem directory.' }
    if ([IO.File]::Exists($full)) { throw "OutputDirectory names an existing file: $full" }
    return [IO.Path]::GetFullPath($full)
}
function Assert-DtsOutputName([string] $Name) {
    # Apply portable Windows rules even on Unix; reject rather than silently rename.
    if ([string]::IsNullOrWhiteSpace($Name) -or $Name.Length -gt 110 -or
        $Name -match '[\\/:*?"<>|\p{Cc}\p{Cf}]' -or $Name -ne $Name.Trim() -or
        $Name.EndsWith('.') -or [IO.Path]::GetFileNameWithoutExtension($Name) -ne $Name -or
        $Name -match '^(?i:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[1-9¹²³]|LPT[1-9¹²³])$') {
        throw 'OutputName must be a portable 1–110 character filename stem, without extension, reserved device name, controls, surrounding spaces, or directory separators.'
    }
    $null = [Text.UTF8Encoding]::new($false, $true).GetByteCount($Name)
}

function ConvertTo-DtsMarkdownCode([string] $Text) {
    # HTML code avoids delimiter guessing and preserves literal pipes/backticks/markup.
    $safe = [Net.WebUtility]::HtmlEncode((Get-DtsSafeLabel $Text))
    foreach ($pair in @(@('|','&#124;'),@('`','&#96;'),@('\','&#92;'),@('*','&#42;'),@('_','&#95;'),@('[','&#91;'),@(']','&#93;'),@('~','&#126;'))) {
        $safe = $safe.Replace($pair[0], $pair[1])
    }
    return '<code>' + $safe + '</code>'
}

function New-DtsExportContent($Format, $Rows, $Settings, [string[]]$RootPaths, [datetime]$Started, [datetime]$Completed) {
    $lines = [Collections.Generic.List[string]]::new()
    $roots = @($Rows | Where-Object { -not $_.Marker -and $_.Value.Depth -eq 0 })
    $scope = if ($roots.Where({$_.Value.Incomplete}).Count) { 'Partial (errors or depth limit)' }
             elseif ($roots.Where({$_.Value.HasExclusions}).Count) { 'Filtered (excluded entries or reparse points)' }
             else { 'Complete under the selected scan policy' }
    $level = if ($Settings.Level -eq [int]::MaxValue) { 'unlimited' } else { [string]$Settings.Level }
    $scanDepth = if ($Settings.ScanDepth -eq [int]::MaxValue) { 'unlimited' } else { [string]$Settings.ScanDepth }
    $top = if ($Settings.Top) { [string]$Settings.Top } else { 'all' }
    $policy = 'Hidden/system entries included; descendant reparse points skipped; explicit linked roots allowed. Logical file lengths, not allocated space. Live scan, not an atomic snapshot.'
    if ($Format -eq 'Text') {
        $lines.Add("Show-DirTreeStats $script:Version — Directory statistics")
        $lines.Add('Scan started (UTC): ' + $Started.ToUniversalTime().ToString('o'))
        $lines.Add('Scan completed (UTC): ' + $Completed.ToUniversalTime().ToString('o'))
        $lines.Add('Roots: ' + (($RootPaths | ForEach-Object { Get-DtsSafeLabel $_ }) -join '; '))
        $lines.Add(('Sort: {0} / {1} | Level: {2} | ScanDepth: {3} | Top: {4} | Scope: {5}' -f $Settings.SortBy,$Settings.Order,$level,$scanDepth,$top,$scope))
        $lines.Add('Excluded directories: ' + (Get-DtsSafeLabel ($Settings.ExcludeDirectory -join ', ')))
        $lines.Add('Excluded files: ' + (Get-DtsSafeLabel ($Settings.ExcludeFile -join ', ')))
        $lines.Add($policy)
        $lines.Add('')
        $exportSettings = [ordered]@{}
        foreach ($key in $Settings.Keys) { $exportSettings[$key] = $Settings[$key] }
        $exportSettings.FullName = $true
        $exportSettings.Color = 'Never'
        $exportSettings.Icons = 'None'
        foreach ($line in (Write-DtsRows $Rows $exportSettings $false)) { $lines.Add([string]$line) }
        return (($lines -join "`n") + "`n")
    }
    $values = @($Rows | Where-Object { -not $_.Marker } | ForEach-Object { $_.Value })
    # Machine exports preserve exact names/paths and numeric fields. JSON escapes controls.
    if ($Format -eq 'Csv') { return (($values | ConvertTo-Csv) -join "`n") + "`n" }
    if ($Format -eq 'Json') { return ((ConvertTo-Json -InputObject $values -Depth 6) + "`n") }
    $lines.Add('# Directory statistics')
    $lines.Add('')
    $lines.Add('- **Version:** Show-DirTreeStats ' + $script:Version)
    $lines.Add('- **Scan started (UTC):** ' + $Started.ToUniversalTime().ToString('o'))
    $lines.Add('- **Scan completed (UTC):** ' + $Completed.ToUniversalTime().ToString('o'))
    $lines.Add('- **Roots:** ' + (($RootPaths | ForEach-Object { ConvertTo-DtsMarkdownCode $_ }) -join ', '))
    $lines.Add(('- **Sort:** {0} ({1}); display depth: {2}; scan depth: {3}; children per parent: {4}' -f $Settings.SortBy,$Settings.Order,$level,$scanDepth,$top))
    $lines.Add('- **Excluded directories:** ' + (ConvertTo-DtsMarkdownCode ($Settings.ExcludeDirectory -join ', ')))
    $lines.Add('- **Excluded files:** ' + (ConvertTo-DtsMarkdownCode ($Settings.ExcludeFile -join ', ')))
    $lines.Add('- **Scope:** ' + $scope)
    $lines.Add('- **Units:** ' + $Settings.Units + ' (logical file lengths, not allocated disk space)')
    $lines.Add('')
    $lines.Add('| Directory | Files | Size | Modified (local) | Status |')
    $lines.Add('|:--|--:|--:|:--|:--|')
    foreach ($row in $Rows) {
        $label = ConvertTo-DtsMarkdownCode ([string]$row.Label)
        if ($row.Marker) { $lines.Add('| ' + $label + ' | — | — | — | Omitted from display; included in totals |'); continue }
        $v = $row.Value
        $date = if ($v.LastWriteTimeUtc -eq [datetime]::MinValue) { '-' } else { $v.LastWriteTimeUtc.ToLocalTime().ToString('yyyy-MM-dd HH:mm') }
        $flags = @()
        if ($v.Incomplete) { $flags += 'Partial' }
        if ($v.HasExclusions) { $flags += 'Filtered' }
        if ($flags.Count -eq 0) { $flags = @('Complete under policy') }
        $lines.Add(('| {0} | {1:N0} | {2} | {3} | {4} |' -f $label,$v.TotalFiles,(Format-DtsSize $v.TotalBytes $Settings.Units),$date,($flags -join ', ')))
    }
    $lines.Add('')
    $lines.Add('> ' + $policy)
    return (($lines -join "`n") + "`n")
}

function Write-DtsExportStage([string] $Path, [byte[]] $Bytes) {
    $stream = [IO.FileStream]::new($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try { $stream.Write($Bytes, 0, $Bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}

function Save-DtsExports($Formats, $Rows, $Settings, [string[]]$RootPaths, [datetime]$Started, [datetime]$Completed, [string]$OutputName) {
    $target = Get-DtsExportDirectory $Settings.OutputDirectory
    $rootName = if ($RootPaths.Count -eq 1) { [IO.Path]::GetFileName($RootPaths[0].TrimEnd([char[]]@('/','\'))) }
                else { 'multiple-roots-' + $RootPaths.Count }
    if ([string]::IsNullOrWhiteSpace($rootName)) { $rootName = 'root' }
    $slug = [regex]::Replace($rootName,'[^\p{L}\p{Nd}_\-]+','-').Trim([char[]]@('-','_'))
    if ($slug.Length -gt 56) { $slug = $slug.Substring(0,56).TrimEnd([char[]]@('-','_')) }
    if ([string]::IsNullOrWhiteSpace($slug)) { $slug = 'directory' }
    if ($OutputName) { Assert-DtsOutputName $OutputName; $name = $OutputName }
    else {
        $depth = if ($Settings.ScanDepth -eq [int]::MaxValue) { 'full' } else { 'scan-' + $Settings.ScanDepth }
        $level = if ($Settings.Level -eq [int]::MaxValue) { 'all' } else { [string]$Settings.Level }
        $name = 'dir-tree_' + $slug + '_by-' + $Settings.SortBy.ToLowerInvariant() + '_L' + $level + '_' + $depth + '_' + $Completed.ToUniversalTime().ToString('yyyy-MM-dd_HHmmssfffZ')
    }
    $pending = [Collections.Generic.List[object]]::new()
    $seenFormats = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($format in $Formats) {
        if (-not $seenFormats.Add($format)) { continue }
        $extension = switch ($format) { Markdown { '.md' }; Text { '.txt' }; Csv { '.csv' }; Json { '.json' } }
        $contents = New-DtsExportContent $format $Rows $Settings $RootPaths $Started $Completed
        $bytes = [Text.UTF8Encoding]::new($false, $true).GetBytes($contents)
        $pending.Add([pscustomobject]@{ Format=$format; Extension=$extension; Bytes=$bytes; Path=''; Stage='' })
    }
    $null = [IO.Directory]::CreateDirectory($target)
    $chosen = $false
    for ($suffix = 1; $suffix -lt 10000; $suffix++) {
        $stem = if ($suffix -eq 1) { $name } else { $name + '_' + ('{0:D2}' -f $suffix) }
        $collision = $false
        foreach ($item in $pending) {
            $file = [IO.Path]::Combine($target, $stem + $item.Extension)
            if ([IO.File]::Exists($file) -or [IO.Directory]::Exists($file)) { $collision = $true; break }
        }
        if (-not $collision) { $chosen = $true; break }
    }
    if (-not $chosen) { throw 'No unused export filename group could be allocated.' }
    $stageDirectory = [IO.Path]::Combine($target, '.dts-export-' + [guid]::NewGuid().ToString('N'))
    $committed = [Collections.Generic.List[object]]::new()
    try {
        $null = [IO.Directory]::CreateDirectory($stageDirectory)
        # Finish every write before publishing any file. Write/flush errors are never collisions.
        foreach ($item in $pending) {
            $item.Path = [IO.Path]::Combine($target, $stem + $item.Extension)
            $item.Stage = [IO.Path]::Combine($stageDirectory, 'report' + $item.Extension)
            Write-DtsExportStage $item.Stage $item.Bytes
        }
        foreach ($item in $pending) {
            # Same-filesystem non-overwriting move makes each final file complete on arrival.
            [IO.File]::Move($item.Stage, $item.Path, $false)
            $committed.Add($item)
        }
    }
    catch {
        $failure = $_
        # Roll back only files this invocation published and whose content still matches.
        foreach ($item in $committed) {
            try {
                if ([IO.File]::Exists($item.Path)) {
                    $expected = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($item.Bytes))
                    $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($item.Path)))
                    if ($expected -eq $actual) { [IO.File]::Delete($item.Path) }
                }
            } catch { Write-Warning ('Could not remove a completed export after failure: ' + (Get-DtsSafeLabel $item.Path)) }
        }
        throw $failure
    }
    finally {
        if ([IO.Directory]::Exists($stageDirectory)) { [IO.Directory]::Delete($stageDirectory, $true) }
    }
    foreach ($item in $committed) { [pscustomobject]@{ Format=$item.Format; Path=$item.Path; Bytes=$item.Bytes.Length } }
}

function Show-DirTreeStats {
<#
.SYNOPSIS
Show-DirTreeStats 3.1.0: scan directory totals and display a sorted tree or objects.
.DESCRIPTION
Bare invocation, --help, -Help, and -h show organized versioned help without scanning.
An explicit literal Path starts a scan. Level limits display; ScanDepth limits traversal.
Modified means the directory's own timestamp; NewestFile aggregates included files.
Hidden/system entries are included; descendant reparse points are skipped and counted.
Totals are observed logical bytes, not allocated disk space or an atomic snapshot.
.PARAMETER Path
One or more literal filesystem directories. Positional; alias LiteralPath. Use . for cwd.
.PARAMETER Level
Maximum display depth, root 0. Does not limit recursive totals. Default unlimited.
.PARAMETER ScanDepth
Maximum traversal depth, root 0. Skipped child subtrees mark totals partial.
.PARAMETER SortBy
Name, Size, Files, Modified, Created, NewestFile, DirectSize, DirectFiles, or None.
.PARAMETER Order
Auto sorts Name ascending and numbers/dates descending. Also Ascending or Descending.
.PARAMETER Top
Display first N children per parent after sorting; 0 unlimited. Totals remain unchanged.
.PARAMETER PassThru
Emit uncolored DirTreeStats.V3_1_0.ResultRow objects with exact counts and diagnostic fields.
.PARAMETER Header
Display aligned headings. Table view always includes headings.
.PARAMETER ShowProgress
Show indeterminate counts and elapsed time. The abbreviation -ShowP is supported.
.PARAMETER ExcludeDirectory
Case-insensitive basename patterns using * and ?. Excludes descendant subtrees.
.PARAMETER ExcludeFile
Case-insensitive basename patterns using * and ?. Does not change directory traversal.
.PARAMETER FailOnError
Terminate at the first filesystem failure instead of accumulating partial results.
.PARAMETER ShowErrors
Show up to 20 captured filesystem error samples as warnings.
.PARAMETER Summary
Print timing/count/scope summary. PassThru puts it on the information stream.
.PARAMETER View
Tree (default) or Table. Sorting preserves hierarchy in both.
.PARAMETER Units
IEC (1024; KiB/MiB/GiB) or SI (1000; kB/MB/GB).
.PARAMETER Color
Auto, Always, or Never. PassThru objects are never colored.
.PARAMETER Theme
Ocean, Sunset, or Mono ANSI palette for interactive terminal output.
.PARAMETER Icons
Auto, Unicode, Nerd, or None. Unicode is automatically enabled in ANSI-capable terminals.
.PARAMETER ExportFormat
Formats to write to files (Markdown, Text, Csv, Json); alias Export.
.PARAMETER OutputDirectory
Output folder, default current PowerShell directory; can be saved as a preference.
.PARAMETER OutputName
Optional safe basename without extension; otherwise generated from directory and scan parameters.
.PARAMETER ExportOnly
Suppress normal displayed rows while still exporting files.
.PARAMETER Ascii
Use ASCII branches, bars, and ellipsis.
.PARAMETER Width
Display width. 0 automatic; otherwise 40..4096. FullName overrides clipping.
.PARAMETER FullName
Keep complete display labels. Machine-readable paths/names are always complete.
.PARAMETER Bar
Add percentage and size bar relative to the containing directory.
.PARAMETER Help
Show complete versioned usage and all options. Also -h or --help.
.PARAMETER Version
Report installed version without compiling or scanning. Also --version.
.PARAMETER ShowConfig
Return effective defaults and the source of each setting.
.PARAMETER SaveDefaults
Persist only supplied configurable values in validated JSON; no scan.
.PARAMETER ResetDefaults
Remove the settings file and return built-in defaults; no scan.
.PARAMETER ConfigPath
Override settings path; alternatively set DIRTREESTATS_CONFIG.
.EXAMPLE
Show-DirTreeStats --help
Display version and usage without scanning.
.EXAMPLE
Show-DirTreeStats . -Level 1 -SortBy Size -Top 15 -Bar -Header -ShowP
Display the largest immediate subdirectories with full recursive totals.
.EXAMPLE
Show-DirTreeStats . -Level 1 -SortBy Modified -Order Descending -Header
Sort immediate subdirectories by their own modification dates.
.EXAMPLE
Show-DirTreeStats . -Level 1 -Export Markdown,Text -OutputDirectory ./reports -ExportOnly
Export readable files with timestamped names without rescan.
.EXAMPLE
Show-DirTreeStats -SaveDefaults -SortBy Modified -Level 1
Save preferred display defaults. No default scan path is saved.
.EXAMPLE
Show-DirTreeStats . -Level 1 -PassThru | Export-Csv ./stats.csv -NoTypeInformation
Export exact fields without formatting or color.
.OUTPUTS
System.String by default; DirTreeStats.V3_1_0.ResultRow objects with PassThru.
.NOTES
Version 3.1.0. See --help for completeness semantics, colors, exports, and every option.
#>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Low', PositionalBinding = $false)]
    param(
        [Parameter(Position = 0)][Alias('LiteralPath')][string[]] $Path = @(),
        [ValidateRange(0, 2147483647)][int] $Level,
        [ValidateRange(0, 2147483647)][int] $ScanDepth,
        [ValidateSet('Name','Size','Files','Modified','Created','NewestFile','DirectSize','DirectFiles','None')][string] $SortBy,
        [ValidateSet('Auto','Ascending','Descending')][string] $Order,
        [ValidateRange(0, 2147483647)][int] $Top,
        [switch] $PassThru, [switch] $Header, [switch] $ShowProgress,
        [AllowEmptyCollection()][string[]] $ExcludeDirectory,
        [AllowEmptyCollection()][string[]] $ExcludeFile,
        [switch] $FailOnError, [switch] $ShowErrors, [switch] $Summary,
        [ValidateSet('Tree','Table')][string] $View,
        [ValidateSet('IEC','SI')][string] $Units,
        [ValidateSet('Auto','Always','Never')][string] $Color,
        [ValidateSet('Ocean','Sunset','Mono')][string] $Theme,
        [ValidateSet('Auto','Unicode','Nerd','None')][string] $Icons,
        [switch] $Ascii, [ValidateRange(0,4096)][int] $Width, [switch] $FullName, [switch] $Bar,
        [Alias('h')][switch] $Help, [switch] $Version,
        [switch] $ShowConfig, [switch] $SaveDefaults, [switch] $ResetDefaults,
        [string] $ConfigPath,
        [Alias('Export')][AllowEmptyCollection()][ValidateSet('Markdown','Text','Csv','Json')][string[]] $ExportFormat,
        [string] $OutputDirectory, [string] $OutputName, [switch] $ExportOnly
    )
    # Honor a syntactically bare command even if external PowerShell defaults supplied Path.
    # BoundParameters does not distinguish explicit values from PSDefaultParameterValues.
    if ($MyInvocation.Statement) {
        $callTokens = $null; $callErrors = $null
        $callAst = [Management.Automation.Language.Parser]::ParseInput(
            $MyInvocation.Statement, [ref]$callTokens, [ref]$callErrors)
        $statements = $callAst.EndBlock.Statements
        if ($callErrors.Count -eq 0 -and $statements.Count -eq 1 -and
            $statements[0] -is [Management.Automation.Language.PipelineAst] -and
            $statements[0].PipelineElements.Count -eq 1 -and
            $statements[0].PipelineElements[0] -is [Management.Automation.Language.CommandAst] -and
            $statements[0].PipelineElements[0].CommandElements.Count -eq 1) {
            Write-DtsHelp
            return
        }
    }
    # Advanced functions bind GNU-style help tokens positionally, so handle them first.
    if (@($Path).Count -eq 1 -and $Path[0] -eq '--help') { $Help = $true; $Path = @() }
    if (@($Path).Count -eq 1 -and $Path[0] -eq '--version') { $Version = $true; $Path = @() }
    if ($Help) { Write-DtsHelp; return }
    if ($Version) { "Show-DirTreeStats $script:Version"; return }
    $operations = [int][bool]$ShowConfig + [int][bool]$SaveDefaults + [int][bool]$ResetDefaults
    if ($operations -gt 1) { throw 'Choose only one of -ShowConfig, -SaveDefaults, or -ResetDefaults.' }
    if ($PSBoundParameters.ContainsKey('OutputName') -and ($SaveDefaults -or $ResetDefaults)) { throw 'OutputName is per-export only and cannot be saved.' }

    if ($operations -gt 0 -and @($Path).Count -gt 0) { throw 'Settings operations cannot be combined with a scan Path.' }
    if (@($Path).Count -eq 0 -and $operations -eq 0) { Write-DtsHelp; return }
    $configFile = Get-DtsConfigPath $ConfigPath
    if ($ResetDefaults) {
        if ([IO.File]::Exists($configFile) -and $PSCmdlet.ShouldProcess($configFile, 'Remove Show-DirTreeStats saved defaults')) {
            [IO.File]::Delete($configFile)
        }
        Get-DtsConfiguration $configFile (Read-DtsDefaults $configFile) @{}
        return
    }
    $saved = Read-DtsDefaults $configFile
    if ($SaveDefaults) {
        $changed = 0
        foreach ($key in $script:Builtins.Keys) {
            if ($PSBoundParameters.ContainsKey($key)) {
                $value = $PSBoundParameters[$key]
                Assert-DtsSetting $key $value
                if ($value -is [System.Management.Automation.SwitchParameter]) { $value = [bool]$value }
                $saved[$key] = $value; $changed++
            }
        }
        if (-not $changed) { throw 'Supply at least one setting to -SaveDefaults; use -ShowConfig to inspect or -ResetDefaults to reset.' }
        if ($PSCmdlet.ShouldProcess($configFile, 'Atomically save Show-DirTreeStats defaults')) {
            $parent = [IO.Path]::GetDirectoryName($configFile)
            $null = [IO.Directory]::CreateDirectory($parent)
            $temp = Join-Path $parent ('.dts-' + [guid]::NewGuid().ToString('N') + '.tmp')
            try {
                $json = [ordered]@{ SchemaVersion = 1; Defaults = $saved } | ConvertTo-Json -Depth 5
                [IO.File]::WriteAllText($temp, $json + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
                [IO.File]::Move($temp, $configFile, $true)
            } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
        }
        Get-DtsConfiguration $configFile (Read-DtsDefaults $configFile) @{}
        return
    }
    $config = Get-DtsConfiguration $configFile $saved $PSBoundParameters
    if ($ShowConfig) { $config; return }
    $settings = $config.Defaults
    foreach ($key in $settings.Keys) { Assert-DtsSetting $key $settings[$key] }
    if ($PSBoundParameters.ContainsKey('OutputName')) { Assert-DtsOutputName $OutputName }
    if ($PSBoundParameters.ContainsKey('OutputName') -and @($settings.ExportFormat).Count -eq 0) { throw 'OutputName requires -ExportFormat (or saved export formats).' }
    if ($ExportOnly -and @($settings.ExportFormat).Count -eq 0) { throw 'ExportOnly requires an export format.' }
    if ($PSBoundParameters.ContainsKey('OutputDirectory') -and @($settings.ExportFormat).Count -eq 0 -and -not $SaveDefaults) { throw 'OutputDirectory is meaningful only with an export format; use -SaveDefaults to store a default directory.' }
    if (@($settings.ExportFormat).Count -gt 0) {
        $settings.OutputDirectory = Get-DtsExportDirectory $settings.OutputDirectory
        if (-not $PSCmdlet.ShouldProcess($settings.OutputDirectory, ('Scan directory metadata and export ' + ($settings.ExportFormat -join ', ') + ' reports without overwriting existing files'))) { return }
    } elseif ($WhatIfPreference) {
        $null = $PSCmdlet.ShouldProcess(($Path -join ', '), 'Scan directory metadata'); return
    }

    $informationAction = if ($PSBoundParameters.ContainsKey('InformationAction')) { $PSBoundParameters['InformationAction'] } else { 'Continue' }
    $rootPaths = [Collections.Generic.List[string]]::new()
    foreach ($item in $Path) {
        if ([string]::IsNullOrWhiteSpace($item)) { throw 'Path cannot be null, empty, or whitespace. Use . for the current directory.' }
        if ($item.StartsWith('--', [StringComparison]::Ordinal)) { throw "Unknown token '$item'. Use --help, or PowerShell -Parameter syntax. Use ./ for a directory name starting with --." }
        $resolved = Resolve-Path -LiteralPath $item -ErrorAction Stop
        if ($resolved.Provider.Name -ne 'FileSystem') { throw "A filesystem directory is required: $item" }
        if (-not [IO.Directory]::Exists($resolved.ProviderPath)) { throw "Directory not found or not accessible: $item" }
        $rootPaths.Add($resolved.ProviderPath)
    }
    $totalClock = [Diagnostics.Stopwatch]::StartNew()
    $initClock = [Diagnostics.Stopwatch]::StartNew()
    if ($null -eq ('DirTreeStats.V3_1_0.Scanner' -as [type])) {
        Add-Type -LiteralPath (Join-Path $PSScriptRoot 'DirTreeStats.Engine.cs') -ErrorAction Stop
    }
    if (-not $script:DisplayTypeReady) {
        Update-TypeData -TypeName 'DirTreeStats.V3_1_0.ResultRow' -DefaultDisplayPropertySet Name, TotalFiles, TotalBytes, Incomplete -Force
        $script:DisplayTypeReady = $true
    }
    $initClock.Stop()
    $scanOptions = [DirTreeStats.V3_1_0.ScanOptions]::new()
    $scanOptions.ScanDepth = $settings.ScanDepth
    $scanOptions.RetainDepth = [Math]::Min($settings.Level, $settings.ScanDepth)
    $scanOptions.ExcludeDirectory = [string[]]$settings.ExcludeDirectory
    $scanOptions.ExcludeFile = [string[]]$settings.ExcludeFile
    $scanOptions.FailOnError = $settings.FailOnError
    $scan = $null
    $progressId = 7316
    $scanStarted = [datetime]::UtcNow
    $scanClock = [Diagnostics.Stopwatch]::StartNew()
    $nextProgress = 0L
    try {
        $scan = [DirTreeStats.V3_1_0.Scanner]::new($rootPaths.ToArray(), $scanOptions)
        if ($settings.ShowProgress) {
            Write-Progress -Id $progressId -Activity 'Show-DirTreeStats: scanning' -Status 'Starting metadata enumeration'
        }
        do {
            $more = $scan.Step(4096)
            if ($settings.ShowProgress -and $scanClock.ElapsedMilliseconds -ge $nextProgress) {
                $status = '{0:N0} files; {1:N0} directories; {2}; {3:N1}s' -f
                    $scan.FilesVisited, $scan.DirectoriesVisited, (Format-DtsSize $scan.BytesVisited $settings.Units), $scanClock.Elapsed.TotalSeconds
                Write-Progress -Id $progressId -Activity 'Show-DirTreeStats: scanning' -Status $status
                $nextProgress = $scanClock.ElapsedMilliseconds + 250
            }
        } while ($more)
        $scanClock.Stop()
        $scanCompleted = [datetime]::UtcNow
        $result = $scan.Result
        if ($settings.ShowProgress) {
            Write-Progress -Id $progressId -Activity 'Show-DirTreeStats: sorting and formatting' -Status 'Preparing directory rows'
        }
        $rows = New-DtsRows $result.Roots $settings $scanStarted $scanCompleted
        if (@($settings.ExportFormat).Count -gt 0) {
            $exports = Save-DtsExports -Formats ([string[]]$settings.ExportFormat) -Rows $rows -Settings $settings -RootPaths ($rootPaths.ToArray()) -Started $scanStarted -Completed $scanCompleted -OutputName $OutputName
            foreach ($exported in $exports) {
                Write-Information ("Exported {0}: {1} ({2:N0} bytes)" -f $exported.Format,(Get-DtsSafeLabel $exported.Path),$exported.Bytes) -InformationAction $informationAction
            }
        }
        if ($ExportOnly) {
            # ExportOnly suppresses success-stream rows; diagnostics remain on their own streams.
        } elseif ($PassThru) {
            foreach ($row in $rows) { if (-not $row.Marker) { $row.Value } }
        } else {
            $useColor = $settings.Color -eq 'Always'
            if ($settings.Color -eq 'Auto') {
                $useColor = $Host.UI.SupportsVirtualTerminal -and -not [Console]::IsOutputRedirected -and
                    $null -eq [Environment]::GetEnvironmentVariable('NO_COLOR') -and
                    $env:TERM -ne 'dumb' -and $PSStyle.OutputRendering -ne 'PlainText' -and
                    $MyInvocation.PipelineLength -eq 1
            }
            Write-DtsRows $rows $settings $useColor
        }
        $totalClock.Stop()
        $skipped = 0L; $excludedDirs = 0L; $excludedFiles = 0L; $links = 0L
        foreach ($root in $result.Roots) {
            $skipped += $root.SkippedDirectories; $excludedDirs += $root.ExcludedDirectories
            $excludedFiles += $root.ExcludedFiles; $links += $root.SkippedReparsePoints
        }
        if ($skipped) {
            Write-Warning ("ScanDepth={0} skipped {1:N0} subtree(s); totals and newest-file dates are partial." -f $settings.ScanDepth, $skipped)
        }
        if ($result.ScanErrors) {
            Write-Warning ("{0:N0} filesystem error(s); totals may be incomplete. Use -ShowErrors for up to 20 details." -f $result.ScanErrors)
        }
        if ($settings.ShowErrors) {
            foreach ($issue in $result.Errors) {
                Write-Warning (Get-DtsSafeLabel ("{0}: {1}: {2}" -f $issue.Operation, $issue.Path, $issue.Message))
            }
        }
        if ($settings.Summary) {
            $elapsed = $scanClock.Elapsed.TotalSeconds
            $rate = if ($elapsed -gt 0) { $scan.FilesVisited / $elapsed } else { 0.0 }
            $summaryText = '{0:N0} files; {1:N0} directories visited; {2}; scan {3:N3}s ({4:N0} files/s); initialization {5:N1}ms; total {6:N3}s.' -f
                $scan.FilesVisited, $scan.DirectoriesVisited, (Format-DtsSize $scan.BytesVisited $settings.Units),
                $elapsed, $rate, $initClock.Elapsed.TotalMilliseconds, $totalClock.Elapsed.TotalSeconds
            $scopeText = "Scope: $skipped depth-skipped subtrees; $excludedDirs excluded directory entries; $excludedFiles excluded files; $links skipped reparse points; $($result.ScanErrors) errors. Logical bytes; live observations."
            if ($PassThru -or $ExportOnly) { Write-Information ($summaryText + [Environment]::NewLine + $scopeText) -InformationAction $informationAction }
            else { ''; $summaryText; $scopeText }
        }
    }
    finally {
        if ($null -ne $scan) { $scan.Dispose() }
        if ($settings.ShowProgress) {
            Write-Progress -Id $progressId -Activity 'Show-DirTreeStats' -Completed
        }
    }
}

# Scoped display metadata; exact values and all properties remain available to exporters.
Export-ModuleMember -Function Show-DirTreeStats
