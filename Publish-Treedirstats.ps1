#requires -Version 7.4
<#
.SYNOPSIS
Test, build, and publish lowestprime/treedirstats using authenticated GitHub CLI.
.DESCRIPTION
Stages only the explicit public-source inventory. Resumes matching partial uploads,
never force-pushes, and publishes a draft only after downloaded assets match SHA-256.
The GitHub Actions workflow is the preferred cross-platform release path.
.EXAMPLE
./Publish-Treedirstats.ps1 -WhatIf
.EXAMPLE
./Publish-Treedirstats.ps1
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param()
$ErrorActionPreference = 'Stop'
$repository = 'lowestprime/treedirstats'
$root = $PSScriptRoot
$version = [string](Import-PowerShellDataFile -LiteralPath (Join-Path $root 'DirTreeStats/DirTreeStats.psd1')).ModuleVersion
. (Join-Path $root 'scripts/GitHub-ReleaseHelpers.ps1')
foreach ($command in 'gh', 'git') { $null = Get-Command $command -CommandType Application -ErrorAction Stop }
$publicFiles = @(& (Join-Path $root 'scripts/Get-ReleaseFiles.ps1') -SourceDirectory $root)
Push-Location $root
try {
    $account = Get-DtsGitHubJson 'user'
    if ($account.login -cne 'lowestprime') { throw 'The authenticated GitHub CLI account must be lowestprime.' }
    $remote = Get-DtsGitHubJson "repos/$repository" -AllowNotFound
    if ($remote -and ($remote.private -or $remote.archived -or $remote.full_name -cne $repository)) { throw 'Refusing to repurpose a private, archived, or differently named repository.' }
    $hasGit = Test-Path -LiteralPath (Join-Path $root '.git')
    if ($hasGit) {
        $gitRoot = (Invoke-DtsNative git @('rev-parse', '--show-toplevel')).Output.Trim()
        if ([IO.Path]::GetFullPath($gitRoot) -cne [IO.Path]::GetFullPath($root)) { throw 'The source must be the root of its own Git worktree.' }
        $tracked = (Invoke-DtsNative git @('ls-files')).Output -split '\r?\n' | Where-Object { $_ }
        foreach ($path in $tracked) { if ($path -cnotin $publicFiles) { throw "Tracked file is outside the reviewed public inventory: $path" } }
        $staged = (Invoke-DtsNative git @('diff', '--cached', '--name-only')).Output -split '\r?\n' | Where-Object { $_ }
        foreach ($path in $staged) { if ($path -cnotin $publicFiles) { throw "Staged file is outside the reviewed public inventory: $path" } }
        $originResult = Invoke-DtsNative git @('remote', 'get-url', 'origin') -AllowFailure
        if ($originResult.ExitCode -eq 0 -and $originResult.Output.Trim() -notin @("https://github.com/$repository", "https://github.com/$repository.git", "git@github.com:$repository.git")) { throw 'The existing origin remote points to a different repository.' }
    } elseif ($remote -and $remote.size -gt 0) {
        throw 'The remote repository already contains source. Clone it and run the publisher there to preserve its history.'
    }
    if ($WhatIfPreference) { $null = $PSCmdlet.ShouldProcess($repository, 'Run release gates, commit public files, create or resume repository, and publish verified assets'); return }
    # Tests write only isolated temporary fixtures and finish before public mutation.
    & (Join-Path $root 'scripts/Test-Release.ps1') -SourceDirectory $root
    if (-not $PSCmdlet.ShouldProcess($repository, 'Commit tested public files, create or resume public repository, and publish verified release assets')) { return }
    if (-not $hasGit) { $null = Invoke-DtsNative git @('init', '-b', 'main') }
    $branch = (Invoke-DtsNative git @('branch', '--show-current')).Output.Trim()
    if ($branch -cne 'main') { throw 'Publish from the main branch. The publisher does not switch branches automatically.' }
    # Use the verified account's public noreply address only if this checkout has no identity.
    if ((Invoke-DtsNative git @('config', '--get', 'user.name') -AllowFailure).ExitCode -ne 0) { $null = Invoke-DtsNative git @('config', '--local', 'user.name', $account.login) }
    if ((Invoke-DtsNative git @('config', '--get', 'user.email') -AllowFailure).ExitCode -ne 0) { $null = Invoke-DtsNative git @('config', '--local', 'user.email', "$($account.id)+$($account.login)@users.noreply.github.com") }
    $null = Invoke-DtsNative git (@('add', '--') + $publicFiles)
    $changes = Invoke-DtsNative git @('diff', '--cached', '--quiet') -AllowFailure
    if ($changes.ExitCode -gt 1) { throw 'Could not inspect staged changes.' }
    if ($changes.ExitCode -eq 1) { $null = Invoke-DtsNative git @('commit', '-m', "Release TreeDirStats $version") }
    $commit = (Invoke-DtsNative git @('rev-parse', 'HEAD')).Output.Trim()
    if (-not $remote) {
        $null = Invoke-DtsNative gh @('repo', 'create', $repository, '--public', '--description', 'Fast PowerShell directory statistics, colorful sorted trees and Markdown/Text/CSV/JSON exports')
        $remote = Get-DtsGitHubJson "repos/$repository"
        if ($remote.private) { throw 'GitHub did not confirm public repository visibility.' }
    }
    $origin = Invoke-DtsNative git @('remote', 'get-url', 'origin') -AllowFailure
    if ($origin.ExitCode -ne 0) { $null = Invoke-DtsNative git @('remote', 'add', 'origin', "https://github.com/$repository.git") }
    # One-command helper uses the existing gh login without rewriting global Git credentials.
    $null = Invoke-DtsNative git @('-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential', 'push', '--set-upstream', 'origin', 'main')
    $remoteMain = Get-DtsGitHubJson "repos/$repository/git/ref/heads/main"
    if ($remoteMain.object.sha -cne $commit) { throw 'Remote main does not match the tested commit.' }
    & (Join-Path $root 'scripts/Publish-GitHubRelease.ps1') -Repository $repository -SourceCommit $commit -SourceDirectory $root -Confirm:$false
} finally { Pop-Location }
