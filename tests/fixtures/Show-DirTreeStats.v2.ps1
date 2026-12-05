# Show-DirTreeStats v2 | PowerShell 7+
# Read-only, iterative directory statistics. Does not follow reparse points.
# -Level limits DISPLAY depth; -ScanDepth independently limits traversal depth.
# The explicit global modifier is required by the existing profile lazy loader.
function global:Show-DirTreeStats {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [Alias('LiteralPath')]
        [string]$Path = '.',

        [ValidateRange(0, 2147483647)]
        [int]$Level = [int]::MaxValue,

        [switch]$Header,

        [ValidateSet('Name', 'Size', 'Files', 'None')]
        [string]$SortBy = 'Name',

        [switch]$PassThru,

        [ValidateRange(0, 2147483647)]
        [int]$ScanDepth = [int]::MaxValue,

        [switch]$ShowProgress
    )

    $resolved = Resolve-Path -LiteralPath $Path -ErrorAction Stop
    if ($resolved.Provider.Name -ne 'FileSystem') {
        throw "A filesystem directory is required: $Path"
    }
    $rootInfo = [IO.DirectoryInfo]::new($resolved.ProviderPath)
    if (-not $rootInfo.Exists) {
        throw "Directory not found: $($rootInfo.FullName)"
    }

    # Preserve hidden/system entries. Enumerate the current directory only;
    # explicit traversal enables accurate depth bounds and error accounting.
    $options = [IO.EnumerationOptions]::new()
    $options.AttributesToSkip = [IO.FileAttributes]::None
    $options.IgnoreInaccessible = $false
    $options.RecurseSubdirectories = $false

    $rootNode = [pscustomobject]@{
        Path             = $rootInfo.FullName
        Name             = $rootInfo.Name
        Depth            = [int]0
        Children         = [Collections.Generic.List[object]]::new()
        DirectCount      = [long]0
        DirectSize       = [long]0
        TotalCount       = [long]0
        TotalSize        = [long]0
        ScanErrors       = [long]0
        SkippedDirs      = [long]0
        SkippedLinks     = [long]0
    }

    $stack = [Collections.Generic.Stack[object]]::new()
    $nodes = [Collections.Generic.List[object]]::new()
    $stack.Push($rootNode)

    # Opt-in, indeterminate progress. No percentage is fabricated because the
    # directory count is unknown before traversal finishes.
    $filesVisited = [long]0
    $dirsVisited = [long]0
    $progressId = 7316
    if ($ShowProgress) {
        $progressClock = [Diagnostics.Stopwatch]::StartNew()
        $nextProgressMs = [long]1000
    }

    try {
        while ($stack.Count -gt 0) {
            $node = $stack.Pop()
            $nodes.Add($node) # DFS preorder; reversed below for postorder roll-up.
            if ($ShowProgress) { $dirsVisited++ }

            try {
                $directory = [IO.DirectoryInfo]::new($node.Path)
                foreach ($entry in $directory.EnumerateFileSystemInfos('*', $options)) {
                    try {
                        if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                            $node.SkippedLinks++
                            continue
                        }
                        if ($entry -is [IO.DirectoryInfo]) {
                            if ($node.Depth -ge $ScanDepth) {
                                # At the depth boundary we still count direct files.
                                # This subdirectory's contents are not enumerated.
                                $node.SkippedDirs++
                                continue
                            }
                            $child = [pscustomobject]@{
                                Path             = $entry.FullName
                                Name             = $entry.Name
                                Depth            = $node.Depth + 1
                                Children         = [Collections.Generic.List[object]]::new()
                                DirectCount      = [long]0
                                DirectSize       = [long]0
                                TotalCount       = [long]0
                                TotalSize        = [long]0
                                ScanErrors       = [long]0
                                SkippedDirs      = [long]0
                                SkippedLinks     = [long]0
                            }
                            $node.Children.Add($child)
                            $stack.Push($child)
                        }
                        elseif ($entry -is [IO.FileInfo]) {
                            $node.DirectCount++
                            $node.DirectSize += $entry.Length
                            if ($ShowProgress) { $filesVisited++ }
                        }
                    }
                    catch {
                        # A racing deletion, permissions error, etc. is partial.
                        $node.ScanErrors++
                    }

                    if ($ShowProgress -and (($filesVisited -band 1023L) -eq 0) -and
                        $progressClock.ElapsedMilliseconds -ge $nextProgressMs) {
                        $status = '{0:N0} files; {1:N0} directories' -f $filesVisited, $dirsVisited
                        Write-Progress -Id $progressId -Activity 'Show-DirTreeStats: scanning' -Status $status
                        $nextProgressMs = $progressClock.ElapsedMilliseconds + 1000
                    }
                }
            }
            catch {
                $node.ScanErrors++
            }

            # Also update on many small/empty directories, not just large ones.
            if ($ShowProgress -and $progressClock.ElapsedMilliseconds -ge $nextProgressMs) {
                $status = '{0:N0} files; {1:N0} directories' -f $filesVisited, $dirsVisited
                Write-Progress -Id $progressId -Activity 'Show-DirTreeStats: scanning' -Status $status
                $nextProgressMs = $progressClock.ElapsedMilliseconds + 1000
            }
        }
    }
    finally {
        if ($ShowProgress) {
            $progressClock.Stop()
            Write-Progress -Id $progressId -Activity 'Show-DirTreeStats: scanning' -Completed
        }
    }

    # Roll up file totals, skipped subtrees, and errors without recursion.
    for ($i = $nodes.Count - 1; $i -ge 0; $i--) {
        $node = $nodes[$i]
        $node.TotalCount = $node.DirectCount
        $node.TotalSize = $node.DirectSize
        foreach ($child in $node.Children) {
            $node.TotalCount += $child.TotalCount
            $node.TotalSize += $child.TotalSize
            $node.ScanErrors += $child.ScanErrors
            $node.SkippedDirs += $child.SkippedDirs
            $node.SkippedLinks += $child.SkippedLinks
        }
    }

    function Format-Size([long]$Bytes) {
        if     ($Bytes -ge 1GB) { '{0:N2} GB' -f ($Bytes / 1GB) }
        elseif ($Bytes -ge 1MB) { '{0:N2} MB' -f ($Bytes / 1MB) }
        elseif ($Bytes -ge 1KB) { '{0:N2} KB' -f ($Bytes / 1KB) }
        else                     { "$Bytes B" }
    }

    if ($Header -and -not $PassThru) {
        '{0,-60} {1,-12} {2,-12}' -f 'Directory', 'Files', 'Size'
        '{0,-60} {1,-12} {2,-12}' -f ('-' * 60), ('-' * 12), ('-' * 12)
    }

    $renderStack = [Collections.Generic.Stack[object]]::new()
    $renderStack.Push([pscustomobject]@{
        Node        = $rootNode
        Depth       = 0
        Display     = $rootNode.Name
        ChildPrefix = ''
    })

    while ($renderStack.Count -gt 0) {
        $frame = $renderStack.Pop()
        $node = $frame.Node
        $partial = ($node.ScanErrors -gt 0 -or $node.SkippedDirs -gt 0)
        $truncated = ($node.SkippedDirs -gt 0)

        if ($PassThru) {
            [pscustomobject]@{
                Path                 = $node.Path
                Name                 = $node.Name
                Depth                = $frame.Depth
                DirectFiles          = $node.DirectCount
                DirectBytes          = $node.DirectSize
                TotalFiles           = $node.TotalCount
                TotalBytes           = $node.TotalSize
                Incomplete           = $partial
                Truncated            = $truncated
                ScanErrors           = $node.ScanErrors
                SkippedDirectories   = $node.SkippedDirs
                SkippedReparsePoints = $node.SkippedLinks
            }
        }
        else {
            $label = $frame.Display
            if ($partial) { $label += ' (partial)' }
            '{0}  [{1:N0} files]  {2}' -f $label, $node.TotalCount, (Format-Size $node.TotalSize)
        }

        if ($frame.Depth -ge $Level) { continue }

        switch ($SortBy) {
            'Size'  { $children = @($node.Children | Sort-Object TotalSize -Descending); break }
            'Files' { $children = @($node.Children | Sort-Object TotalCount -Descending); break }
            'Name'  { $children = @($node.Children | Sort-Object Name); break }
            default { $children = $node.Children.ToArray() }
        }

        for ($i = $children.Count - 1; $i -ge 0; $i--) {
            $child = $children[$i]
            $last = ($i -eq $children.Count - 1)
            $branch = if ($last) { '└── ' } else { '├── ' }
            $continuation = if ($last) { '    ' } else { '│   ' }
            $renderStack.Push([pscustomobject]@{
                Node        = $child
                Depth       = $frame.Depth + 1
                Display     = $frame.ChildPrefix + $branch + $child.Name
                ChildPrefix = $frame.ChildPrefix + $continuation
            })
        }
    }

    if ($rootNode.SkippedDirs -gt 0) {
        Write-Warning ('ScanDepth={0} stopped traversal before {1:N0} subdirector(ies); totals are partial.' -f $ScanDepth, $rootNode.SkippedDirs)
    }
    if ($rootNode.ScanErrors -gt 0) {
        Write-Warning ('Tree totals may be incomplete: {0:N0} enumeration/metadata error(s).' -f $rootNode.ScanErrors)
    }
}
