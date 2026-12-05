#Requires -Version 7.4
[CmdletBinding()]
param(
    [string]$ReleaseDirectory = (Join-Path $PSScriptRoot '..'),
    [switch]$UseStub,
    [switch]$KeepFixture
)
$ErrorActionPreference = 'Stop'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('sdts-install-test-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($testRoot)
$script:assertionCount = 0
function Assert($Condition, [string]$Message) { $script:assertionCount++; if (-not $Condition) { throw "FAIL: $Message" } }
function Hash([string]$Path) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([IO.File]::ReadAllBytes($Path))) }
function Inventory([string]$Path) {
    @((Get-ChildItem -LiteralPath $Path -Recurse -Force | Sort-Object FullName | ForEach-Object {
        $_.FullName + ':' + $(if ($_.PSIsContainer) { '<directory>' } else { Hash $_.FullName })
    })) -join "`n"
}
function Assert-Throws([scriptblock]$Body, [string]$Match, [string]$Message) {
    $script:assertionCount++
    try { & $Body; throw "FAIL: $Message (no exception)" }
    catch { if ($_.Exception.Message -notmatch $Match) { throw "FAIL: $Message (unexpected: $($_.Exception.Message))" } }
}
try {
    $package = Join-Path $testRoot 'package'
    $null = [IO.Directory]::CreateDirectory($package)
    foreach ($name in 'Install-Show-DirTreeStats.ps1','Restore-Show-DirTreeStats.ps1','Show-DirTreeStats.ps1') { [IO.File]::Copy((Join-Path $ReleaseDirectory $name), (Join-Path $package $name)) }
    if ($UseStub) {
        $module = Join-Path $package 'DirTreeStats'
        $null = [IO.Directory]::CreateDirectory($module)
        [IO.File]::WriteAllText((Join-Path $module 'DirTreeStats.psd1'), "@{ RootModule = 'DirTreeStats.psm1'; ModuleVersion = '3.1.0'; GUID = 'a64a9b17-9ef3-4570-969a-73ada32197e0'; PowerShellVersion = '7.4'; FunctionsToExport = @('Show-DirTreeStats'); CmdletsToExport=@(); VariablesToExport=@(); AliasesToExport=@() }")
        [IO.File]::WriteAllText((Join-Path $module 'DirTreeStats.Engine.cs'), '// INSTALLER TEST DOUBLE: no scanner engine used.')
        $stub = @'
function Show-DirTreeStats {
    [CmdletBinding()]
    param([string]$Path, [int]$Level, [switch]$PassThru, [string]$ConfigPath)
    if (-not $Path) { return 'Show-DirTreeStats 3.1.0 test double' }
    if (-not $ConfigPath) { throw 'Installer must isolate configuration.' }
    $all = @(Get-ChildItem -LiteralPath $Path -File -Recurse)
    $direct = @(Get-ChildItem -LiteralPath $Path -File)
    [pscustomobject]@{ Path = $Path; Depth = 0; TotalFiles = $all.Count; TotalBytes = ($all | Measure-Object Length -Sum).Sum; DirectFiles = $direct.Count; DirectBytes = ($direct | Measure-Object Length -Sum).Sum }
}
Export-ModuleMember -Function Show-DirTreeStats
'@
        [IO.File]::WriteAllText((Join-Path $module 'DirTreeStats.psm1'), $stub)
    } else { Copy-Item -LiteralPath (Join-Path $ReleaseDirectory 'DirTreeStats') -Destination $package -Recurse }
    $install = Join-Path $package 'Install-Show-DirTreeStats.ps1'
    $restore = Join-Path $package 'Restore-Show-DirTreeStats.ps1'
    $profileDirectory = Join-Path $testRoot "Custom unicode profile"
    $null = [IO.Directory]::CreateDirectory($profileDirectory)
    $profilePath = Join-Path $profileDirectory 'custom.ps1'
    $prefix = "# Unicode π and CRLF; surrounding code must survive.`r`nfunction Before { 'before' }`r`n"
    $oldDefinition = "function Show-DirTreeStats { param(`$Path) 'old { text }' }"
    $suffix = "`r`nfunction After { 'after' }`r`nthrow 'THE WHOLE PROFILE MUST NEVER RUN DURING INSTALL'`r`n"
    $encoding = [Text.UTF8Encoding]::new($true)
    [byte[]]$original = $encoding.GetPreamble() + $encoding.GetBytes($prefix + $oldDefinition + $suffix)
    [IO.File]::WriteAllBytes($profilePath, $original)
    $beforeWhatIf = Inventory $testRoot
    $null = & $install -ProfilePath $profilePath -WhatIf
    Assert ((Inventory $testRoot) -ceq $beforeWhatIf) 'WhatIf creates no files or directories'
    Write-Host 'PASS -WhatIf: zero writes.'
    $result = & $install -ProfilePath $profilePath
    Assert ($result.Changed -and $result.SessionRefreshed) 'first install commits and refreshes'
    $bootstrap = Join-Path $profileDirectory 'lazy/Show-DirTreeStats.ps1'
    $block = "# BEGIN Show-DirTreeStats managed import`r`n. '" + $bootstrap.Replace("'", "''") + "'`r`n# END Show-DirTreeStats managed import"
    [byte[]]$expected = $encoding.GetPreamble() + $encoding.GetBytes($prefix + $block + $suffix)
    Assert ([Convert]::ToHexString([IO.File]::ReadAllBytes($profilePath)) -ceq [Convert]::ToHexString($expected)) 'AST replacement preserves every surrounding byte and UTF8 BOM'
    Assert ((Get-Command Show-DirTreeStats).Module.Version -eq [version]'3.1.0') 'global import survives installer script scope'
    $backup = Get-Content -LiteralPath $result.BackupManifest -Raw | ConvertFrom-Json
    $profileBackup = @($backup.Files | Where-Object Path -eq $profilePath)[0]
    Assert ([Convert]::ToHexString([IO.File]::ReadAllBytes($profileBackup.BackupFile)) -ceq [Convert]::ToHexString($original)) 'profile backup is exact'
    Write-Host 'PASS: scoped registration, Unicode/apostrophe path, exact BOM/CRLF and surrounding bytes; full profile never executed.'
    $beforeRepeat = Inventory $testRoot
    $repeat = & $install -ProfilePath $profilePath
    Assert (-not $repeat.Changed -and -not $repeat.BackupManifest) 'identical install reports no changes'
    Assert ((Inventory $testRoot) -ceq $beforeRepeat) 'identical install is write-free'
    Write-Host 'PASS: idempotent reinstall.'
    $null = & $restore -BackupManifest $result.BackupManifest -WhatIf
    Assert ((Inventory $testRoot) -ceq $beforeRepeat) 'restore WhatIf is write-free'
    $installedBytes = [IO.File]::ReadAllBytes($profilePath)
    [IO.File]::AppendAllText($profilePath, '# subsequent user edit')
    $conflictedHash = Hash $profilePath
    Assert-Throws { & $restore -BackupManifest $result.BackupManifest } 'changed after installation' 'restore detects later edits'
    Assert ((Hash $profilePath) -ceq $conflictedHash) 'restore preserves later edits'
    [IO.File]::WriteAllBytes($profilePath, $installedBytes)
    $sharedProfile = Join-Path $profileDirectory 'other-host.ps1'
    [IO.File]::WriteAllText($sharedProfile, $block)
    $firstRestore = & $restore -BackupManifest $result.BackupManifest
    Assert ($firstRestore.RetainedSharedBootstrap -and [IO.File]::Exists($bootstrap)) 'restore retains a bootstrap referenced by another managed profile'
    Assert ([IO.File]::ReadAllText($sharedProfile) -ceq $block) 'other host profile is unchanged'
    [IO.File]::Delete($sharedProfile)
    $null = & $restore -BackupManifest $result.BackupManifest
    Assert ([Convert]::ToHexString([IO.File]::ReadAllBytes($profilePath)) -ceq [Convert]::ToHexString($original)) 'restore returns exact original profile'
    Assert (-not [IO.File]::Exists($bootstrap)) 'restore removes only bootstrap this installation created'
    Assert ([IO.File]::Exists($result.ModulePath)) 'restore retains immutable module for other profiles'
    $afterRestore = Inventory $testRoot
    $null = & $restore -BackupManifest $result.BackupManifest
    Assert ((Inventory $testRoot) -ceq $afterRestore) 'repeat restoration changes nothing'
    Write-Host 'PASS: restoration is conflict-safe, byte-exact, idempotent, and retains module releases.'
    # Existing old bootstrap restoration, UTF16-BE profile, and an absent/new profile.
    foreach ($case in 'utf16be', 'new') {
        $caseDirectory = Join-Path $testRoot $case
        $caseProfile = Join-Path $caseDirectory 'profile.ps1'
        $oldBootstrap = Join-Path $caseDirectory 'lazy/Show-DirTreeStats.ps1'
        if ($case -eq 'utf16be') {
            $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($oldBootstrap))
            [IO.File]::WriteAllText($oldBootstrap, '# existing bootstrap must restore')
            $wide = [Text.UnicodeEncoding]::new($true, $true, $true)
            [byte[]]$wideBytes = $wide.GetPreamble() + $wide.GetBytes("# π`n" + $oldDefinition + "`n")
            [IO.File]::WriteAllBytes($caseProfile, $wideBytes)
        }
        $caseResult = & $install -ProfilePath $caseProfile -SkipSessionRefresh
        $null = & $restore -BackupManifest $caseResult.BackupManifest
        if ($case -eq 'utf16be') {
            Assert ([Convert]::ToHexString([IO.File]::ReadAllBytes($caseProfile)) -ceq [Convert]::ToHexString($wideBytes)) 'UTF16BE exact restoration'
            Assert ([IO.File]::ReadAllText($oldBootstrap) -ceq '# existing bootstrap must restore') 'existing bootstrap exact restoration'
        } else { Assert (-not [IO.File]::Exists($caseProfile)) 'new profile removed by its own restoration' }
    }
    Write-Host 'PASS: UTF16-BE/BOM, existing bootstrap, and previously absent profile.'
    $invalidDirectory = Join-Path $testRoot 'invalid'
    $null = [IO.Directory]::CreateDirectory($invalidDirectory)
    $invalidProfile = Join-Path $invalidDirectory 'profile.ps1'
    foreach ($case in @(
        @{ Text = 'function Show-DirTreeStats {} function Show-DirTreeStats {}'; Pattern = 'top-level'; Name = 'duplicate function' },
        @{ Text = 'if ($true) { function Show-DirTreeStats {} }'; Pattern = 'top-level'; Name = 'nested function' },
        @{ Text = 'function Show-DirTreeStats {'; Pattern = 'parse errors'; Name = 'invalid syntax' },
        @{ Text = '# BEGIN Show-DirTreeStats managed import'; Pattern = 'Ambiguous'; Name = 'unpaired marker' }
    )) {
        [IO.File]::WriteAllText($invalidProfile, $case.Text)
        $unchanged = Inventory $invalidDirectory
        Assert-Throws { & $install -ProfilePath $invalidProfile -SkipSessionRefresh } $case.Pattern $case.Name
        Assert ((Inventory $invalidDirectory) -ceq $unchanged) "unchanged invalid profile: $($case.Name)"
    }
    Write-Host 'PASS: duplicate/nested definitions, parse failures, and malformed markers fail before writes.'
    [IO.File]::AppendAllText($result.ModulePath, "`n# changed module")
    $beforeConflict = Inventory $profileDirectory
    Assert-Throws { & $install -ProfilePath $profilePath -SkipSessionRefresh } 'different contents' 'immutable release conflict'
    Assert ((Inventory $profileDirectory) -ceq $beforeConflict) 'same-version conflict leaves active files untouched'
    Write-Host 'PASS: changed same-version module is not overwritten.'
    if ($UseStub) {
        # Reject a semantically broken module before active profile/bootstrap replacement.
        [IO.File]::WriteAllText((Join-Path $module 'DirTreeStats.psm1'), ($stub.Replace('TotalFiles = $all.Count', 'TotalFiles = 999')))
        $badDirectory = Join-Path $testRoot 'failed-validation'
        $null = [IO.Directory]::CreateDirectory($badDirectory)
        $badProfile = Join-Path $badDirectory 'profile.ps1'
        [IO.File]::WriteAllText($badProfile, $oldDefinition)
        $badHash = Hash $badProfile
        Assert-Throws { & $install -ProfilePath $badProfile -SkipSessionRefresh } 'Tiny-fixture verification failed' 'semantic validation failure'
        Assert ((Hash $badProfile) -ceq $badHash) 'semantic failure preserves profile'
        Assert (-not [IO.File]::Exists((Join-Path $badDirectory 'lazy/Show-DirTreeStats.ps1'))) 'semantic failure creates no active bootstrap'
        Assert (@(Get-ChildItem -LiteralPath (Join-Path $badDirectory 'DirTreeStats') -Directory -Force).Count -eq 0) 'failed stage is removed'
        Write-Host 'PASS: failed isolated fixture leaves active files untouched and removes staging.'
    }
    Write-Host "PASS: all $script:assertionCount installer assertions passed (test double: $([bool]$UseStub))."
} finally {
    Remove-Module DirTreeStats -Force -ErrorAction SilentlyContinue
    if ($KeepFixture) { Write-Host "Fixture retained: $testRoot" }
    elseif ([IO.Directory]::Exists($testRoot)) { [IO.Directory]::Delete($testRoot, $true) }
}
