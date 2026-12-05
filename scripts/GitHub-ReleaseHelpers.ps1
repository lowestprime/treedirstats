#requires -Version 7.4
# Process arguments never pass through a shell; secrets stay in GitHub CLI's credential store/environment.
function Invoke-DtsNative {
    param([Parameter(Mandatory)][string]$File, [string[]]$Arguments = @(), [switch]$AllowFailure)
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $File
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.WorkingDirectory = $PWD.ProviderPath
    if ($File -eq 'gh') {
        $start.Environment['GH_HOST'] = 'github.com'
        $start.Environment['GH_PROMPT_DISABLED'] = '1'
    }
    $start.Environment['GIT_TERMINAL_PROMPT'] = '0'
    foreach ($argument in $Arguments) { $start.ArgumentList.Add($argument) }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    try {
        if (-not $process.Start()) { throw "Could not start $File." }
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $result = [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $stdout.GetAwaiter().GetResult(); Error = $stderr.GetAwaiter().GetResult() }
        if ($result.ExitCode -ne 0 -and -not $AllowFailure) { throw "$File failed (exit $($result.ExitCode)): $($result.Error.Trim()) $($result.Output.Trim())" }
        return $result
    } finally { $process.Dispose() }
}
function Get-DtsGitHubJson {
    param([Parameter(Mandatory)][string]$Endpoint, [switch]$AllowNotFound)
    $result = Invoke-DtsNative gh @('api', '--include', $Endpoint) -AllowFailure
    $status = [regex]::Match($result.Output, '(?m)^HTTP/\S+\s+(\d{3})')
    if ($AllowNotFound -and $status.Success -and $status.Groups[1].Value -eq '404') { return $null }
    if ($result.ExitCode -ne 0) { throw "GitHub request failed for $Endpoint`: $($result.Error.Trim())" }
    $boundary = [regex]::Match($result.Output, '\r?\n\r?\n')
    if (-not $status.Success -or -not $boundary.Success) { throw "GitHub returned an unexpected response for $Endpoint." }
    if ($status.Groups[1].Value -notmatch '^2\d\d$') { throw "GitHub returned HTTP $($status.Groups[1].Value) for $Endpoint." }
    $result.Output.Substring($boundary.Index + $boundary.Length) | ConvertFrom-Json -Depth 100
}
function Get-DtsTagCommit {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Tag)
    $reference = Get-DtsGitHubJson "repos/$Repository/git/ref/tags/$Tag" -AllowNotFound
    if ($null -eq $reference) { return $null }
    $object = $reference.object
    for ($depth = 0; $depth -lt 8; $depth++) {
        if ($object.type -eq 'commit') { return [string]$object.sha }
        if ($object.type -ne 'tag') { throw "Tag $Tag does not resolve to a commit." }
        $object = (Get-DtsGitHubJson "repos/$Repository/git/tags/$($object.sha)").object
    }
    throw "Tag $Tag has an excessive nesting depth."
}

function Get-DtsReleaseByTag {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Tag)
    # The tag endpoint is for published releases; authenticated listing also exposes drafts.
    for ($page = 1; ; $page++) {
        $releases = @(Get-DtsGitHubJson "repos/$Repository/releases?per_page=100&page=$page")
        $matching = @($releases | Where-Object tag_name -CEQ $Tag)
        if ($matching.Count -gt 1) { throw "More than one release matches $Tag; publication is ambiguous." }
        if ($matching.Count -eq 1) {
            return Get-DtsGitHubJson "repos/$Repository/releases/$($matching[0].id)"
        }
        if ($releases.Count -lt 100) { return $null }
    }
}
