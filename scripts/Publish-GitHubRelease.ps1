#requires -Version 7.4
<#
.SYNOPSIS
Publish the already-tested checked-out commit as a verified GitHub Release.
.DESCRIPTION
Called by the release workflow only after Windows and Ubuntu test jobs succeed,
or by Publish-Treedirstats.ps1 after local release gates. Existing matching drafts
can be resumed. Existing public releases, tags, or assets are never overwritten.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [ValidateSet('lowestprime/treedirstats')][string]$Repository = 'lowestprime/treedirstats',
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{40}$')][string]$SourceCommit,
    [string]$SourceDirectory = (Split-Path -Parent $PSScriptRoot)
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'GitHub-ReleaseHelpers.ps1')
foreach ($command in 'gh', 'git') { $null = Get-Command $command -CommandType Application -ErrorAction Stop }
$SourceDirectory = [IO.Path]::GetFullPath($SourceDirectory)
Push-Location $SourceDirectory
try {
    $head = (Invoke-DtsNative git @('rev-parse', 'HEAD')).Output.Trim()
    if ($head -cne $SourceCommit) { throw 'The checked-out commit does not match the requested release commit.' }
    $dirty = (Invoke-DtsNative git @('status', '--porcelain', '--untracked-files=no')).Output.Trim()
    if ($dirty) { throw 'Tracked source files have uncommitted changes. A release must match its tag.' }
    $version = [string](Import-PowerShellDataFile -LiteralPath (Join-Path $SourceDirectory 'DirTreeStats/DirTreeStats.psd1')).ModuleVersion
    $tag = 'v' + $version
    $repositoryInfo = Get-DtsGitHubJson "repos/$Repository"
    if ($repositoryInfo.full_name -cne $Repository -or $repositoryInfo.private -or $repositoryInfo.archived) { throw 'Expected the active public lowestprime/treedirstats repository.' }
    $null = Get-DtsGitHubJson "repos/$Repository/commits/$SourceCommit"
    $tagCommit = Get-DtsTagCommit $Repository $tag
    if ($tagCommit -and $tagCommit -cne $SourceCommit) { throw "Existing tag $tag points to another commit; it will not be moved." }
    $release = Get-DtsReleaseByTag $Repository $tag
    if ($release -and $release.prerelease) { throw 'The existing release is marked as a prerelease. Inspect it before continuing.' }
    if (-not $PSCmdlet.ShouldProcess("https://github.com/$Repository/releases/tag/$tag", "Build and verify $SourceCommit, resume or create its release, and publish")) { return }

    $artifacts = @(& (Join-Path $PSScriptRoot 'Build-Release.ps1') -SourceDirectory $SourceDirectory -SourceCommit $SourceCommit)
    $expectedNames = @($artifacts.Name)
    if (-not $tagCommit) {
        $null = Invoke-DtsNative gh @('api', '--method', 'POST', "repos/$Repository/git/refs", '-f', "ref=refs/tags/$tag", '-f', "sha=$SourceCommit")
        if ((Get-DtsTagCommit $Repository $tag) -cne $SourceCommit) { throw 'New release tag could not be verified.' }
    }
    if (-not $release) {
        $null = Invoke-DtsNative gh @('release', 'create', $tag, '--repo', $Repository, '--verify-tag', '--draft', '--title', "TreeDirStats $tag", '--notes-file', (Join-Path $SourceDirectory 'RELEASE_NOTES.md'))
        $release = Get-DtsReleaseByTag $Repository $tag
        if (-not $release) { throw 'The newly created draft release could not be located.' }
    }
    $unexpected = @($release.assets | Where-Object name -NotIn $expectedNames)
    if ($unexpected.Count) { throw 'The release has unexpected assets. They will not be deleted or silently included.' }
    foreach ($artifact in $artifacts) {
        $existing = @($release.assets | Where-Object name -CEQ $artifact.Name)
        if ($existing.Count -gt 1) { throw "Multiple assets have the same name: $($artifact.Name)" }
        if ($existing.Count -eq 0) {
            if (-not $release.draft) { throw "Public release is missing $($artifact.Name); refusing to change an already-published release." }
            $null = Invoke-DtsNative gh @('release', 'upload', $tag, $artifact.Path, '--repo', $Repository)
        }
    }
    $release = Get-DtsGitHubJson "repos/$Repository/releases/$($release.id)"
    if (@($release.assets).Count -ne $artifacts.Count) { throw 'Release asset count does not match the verified local package.' }
    $verificationDirectory = Join-Path ([IO.Path]::GetTempPath()) ('treedirstats-release-verify-' + [guid]::NewGuid().ToString('N'))
    $null = [IO.Directory]::CreateDirectory($verificationDirectory)
    try {
        foreach ($artifact in $artifacts) {
            $asset = @($release.assets | Where-Object name -CEQ $artifact.Name)[0]
            if ($asset.state -ne 'uploaded' -or $asset.size -ne $artifact.Bytes) { throw "Upload is incomplete: $($artifact.Name)" }
            $null = Invoke-DtsNative gh @('release', 'download', $tag, '--repo', $Repository, '--pattern', $artifact.Name, '--dir', $verificationDirectory)
            $downloaded = Join-Path $verificationDirectory $artifact.Name
            $actual = (Get-FileHash -LiteralPath $downloaded -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($actual -cne $artifact.SHA256) { throw "Downloaded asset does not match local bytes: $($artifact.Name). Existing assets were not overwritten." }
        }
    } finally { [IO.Directory]::Delete($verificationDirectory, $true) }
    if ($release.draft) { $null = Invoke-DtsNative gh @('release', 'edit', $tag, '--repo', $Repository, '--draft=false', '--prerelease=false', '--latest') }
    $final = Get-DtsGitHubJson "repos/$Repository/releases/tags/$tag"
    if ($final.draft -or $final.prerelease -or $final.tag_name -cne $tag) { throw 'GitHub did not confirm a public final release.' }
    if ((Get-DtsTagCommit $Repository $tag) -cne $SourceCommit) { throw 'The final tag no longer matches the verified commit.' }
    [pscustomobject]@{ Repository = $repositoryInfo.html_url; Release = $final.html_url; Version = $version; Commit = $SourceCommit; VerifiedAssets = @($artifacts.Name) }
} finally { Pop-Location }
