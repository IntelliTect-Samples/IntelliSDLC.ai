#Requires -Version 7.2
<#
.SYNOPSIS
    Lands the synced global rules file on the default branch, only after the
    repository's CI passed on that exact commit (issue #691).

.DESCRIPTION
    Sync-GlobalRules.ps1 writes the file; this script publishes it. One run
    never waits for CI, because the sync and the CI can need the same
    self-hosted runner. Each run looks at the state it finds and takes the next
    step:

      1. The file on the default branch is current: remove a leftover branch,
         because it could bring back older rules.
      2. The branch chore/sync-global-rules does not hold this update on top of
         the default branch: commit the file there, and push the branch.
      3. CI never ran on that commit: start .github/workflows/ci.yml on the
         branch. A push with a workflow's own token starts no CI by itself.
      4. CI is still running: leave it to a later run. The caller's schedule
         starts one an hour after the first. A workflow_run trigger cannot:
         GitHub starts no such run for CI that a workflow's own token started
         (issue #694).
      5. The job `ci-green` passed on that commit: fast-forward the default
         branch to it. If the branch moved since the CI run: leave it to the
         next run, which tests the update again. If the branch refuses the
         push: report the checks that it requires, and that passed in this CI
         run, as commit statuses, and push again. GitHub does not count a job
         of a run that a workflow_dispatch started, also when it passed (issue
         #700). If the branch still refuses: merge the commit through a pull
         request.
      6. The job did not pass: start CI again, because the cause can be
         temporary, and fail this run, because nobody else reports it.

    If the repository has no such CI, or the caller does not let this run start
    it, the update stays on the branch, and the run shows a warning.

    Needs git, gh and GH_TOKEN. Never prompts.

.PARAMETER RepoRoot
    A checkout of the default branch that holds the written rules file.

.PARAMETER Repository
    The repository, as owner/name.

.PARAMETER DefaultBranch
    Name of the default branch.

.OUTPUTS
    [pscustomobject] with Status (Current, NoCi, CiStarted, CiRunning, Outdated,
    Landed or Merged) and Commit.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RepoRoot,
    [Parameter(Mandatory)][string]$Repository,
    [Parameter(Mandatory)][string]$DefaultBranch
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$File = '.claude/rules/intellisdlc-global.md'
$Branch = 'chore/sync-global-rules'
$CiWorkflow = 'ci.yml'
$CiJob = 'ci-green'
$Title = 'chore: sync the IntelliSDLC.ai global rules'
$Source = 'from GLOBAL-INSTRUCTIONS.md on the deployed branch of IntelliTect-Samples/IntelliSDLC.ai'

function Invoke-Git {
    <# Runs git in the checkout. Throws on failure, unless -AllowFailure. #>
    param([Parameter(Mandatory)][string[]]$Arguments, [switch]$AllowFailure)
    # Not git config: a self-hosted runner keeps the checkout for later jobs.
    # The runner account's own settings must not sign the commit, which can wait
    # for a passphrase, or run a hook that refuses the branch.
    $output = & git -C $RepoRoot `
        -c user.name='github-actions[bot]' `
        -c user.email='41898282+github-actions[bot]@users.noreply.github.com' `
        -c commit.gpgsign=false -c core.hooksPath=/dev/null @Arguments 2>&1 | ForEach-Object { "$_" }
    $ok = $LASTEXITCODE -eq 0
    $global:LASTEXITCODE = 0   # GitHub ends the step with this code, also after an expected failure
    if (-not $ok -and -not $AllowFailure) { throw "git $($Arguments -join ' ') failed: $($output -join ' ')" }
    [pscustomobject]@{ Ok = $ok; Text = ($output -join "`n").Trim() }
}

function Invoke-GitHubApi {
    <# Calls the REST API. Returns Ok, the HTTP status of a failure, and Data. #>
    param([Parameter(Mandatory)][string[]]$Arguments)
    $all = @(& gh api @Arguments 2>&1)
    $ok = $LASTEXITCODE -eq 0
    $global:LASTEXITCODE = 0   # as in Invoke-Git
    $text = ($all | ForEach-Object { "$_" }) -join "`n"
    # A notice that gh writes to the error stream is not part of the answer.
    $json = if ($ok) { ($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n" } else { '' }
    [pscustomobject]@{
        Ok     = $ok
        Status = if (-not $ok -and $text -match '\(HTTP (\d{3})\)') { [int]$Matches[1] } else { 0 }
        Text   = $text
        Data   = if ($json.Trim()) { $json | ConvertFrom-Json } else { $null }
    }
}

function New-Result([string]$Status, [string]$Commit) {
    [pscustomobject]@{ Status = $Status; Commit = $Commit }
}

function Stop-WithoutCi([string]$Reason, [string]$Commit) {
    # Host output, so that the caller still gets one result object.
    Write-Host "::warning::The update of $File waits on the branch ${Branch}: $Reason"
    New-Result 'NoCi' $Commit
}

function Get-SyncCommit([string]$Base) {
    <# The commit on the sync branch when it is exactly this update on top of $Base, else $null. #>
    if (-not (Invoke-Git 'fetch', '--no-tags', '--depth=2', 'origin', "refs/heads/$Branch" -AllowFailure).Ok) { return }
    $parents = (Invoke-Git 'rev-list', '--parents', '-n', '1', 'FETCH_HEAD').Text -split ' '
    if ($parents.Count -ne 2 -or $parents[1] -cne $Base) { return }
    # The staged tree is the default branch plus the new rules file, and nothing else.
    if ((Invoke-Git 'rev-parse', 'FETCH_HEAD^{tree}').Text -cne (Invoke-Git 'write-tree').Text) { return }
    $parents[0]
}

function Test-DefaultBranchMoved {
    # A pull request pins only its own commit. On a branch that moved, it would
    # land a combination that CI never tested.
    $tip = ((Invoke-Git 'ls-remote', 'origin', "refs/heads/$DefaultBranch").Text -split '\s')[0]
    if ($tip -ceq $base) { return $false }
    Write-Host "$DefaultBranch moved to $tip after CI ran. The next run tests the update again."
    $true
}

function Remove-SyncBranch {
    # Fails when there is no such branch, which is the usual case.
    Invoke-Git 'push', 'origin', '--delete', $Branch -AllowFailure | Out-Null
}

function Publish-RequiredCheck([object[]]$Jobs, [string]$Commit, [string]$RunUrl) {
    <# Reports each check that the default branch requires, when every job of that
       name passed in the CI run on $Commit. Never reports a check without such a
       job, so GitHub still refuses a commit that CI did not pass. #>
    $rules = Invoke-GitHubApi "repos/$Repository/rules/branches/${DefaultBranch}?per_page=100"
    if (-not $rules.Ok) {
        Write-Host "Could not read the rules of ${DefaultBranch}: $($rules.Text)"
        return
    }
    $gitHubActions = 15368   # the app that sets a status with a workflow's token
    $required = @($rules.Data | Where-Object { $_.type -ceq 'required_status_checks' } |
            ForEach-Object { $_.parameters.required_status_checks } |
            Where-Object { -not $_.integration_id -or $_.integration_id -eq $gitHubActions } |
            ForEach-Object { $_.context } | Select-Object -Unique)
    foreach ($name in $required) {
        $named = @($Jobs | Where-Object { $_.name -ceq $name })
        if (-not $named -or ($named | Where-Object { $_.conclusion -cne 'success' })) { continue }
        $status = Invoke-GitHubApi '-X', 'POST', "repos/$Repository/statuses/$Commit", '-f', 'state=success', '-f', "context=$name", `
            '-f', "target_url=$RunUrl", '-f', 'description=Passed in the CI run that the rules sync started'
        if ($status.Status -eq 403) { throw "$DefaultBranch requires the check $name. To report it, the caller workflow must grant `"statuses: write`". $($status.Text)" }
        if (-not $status.Ok) { throw "Could not report the check ${name}: $($status.Text)" }
        Write-Host "Reported $name, which passed in $RunUrl."
    }
}

# -f: some repositories ignore .claude/; this one file must still land.
Invoke-Git 'add', '-f', '--', $File | Out-Null
if ((Invoke-Git 'diff', '--cached', '--quiet' -AllowFailure).Ok) {
    Write-Host "$File is current on $DefaultBranch."
    Remove-SyncBranch
    return New-Result 'Current'
}

$base = (Invoke-Git 'rev-parse', 'HEAD').Text
$commit = Get-SyncCommit $base
if (-not $commit) {
    Invoke-Git 'commit', '-m', $Title, '-m', "Generated by the Sync Global Rules workflow $Source." | Out-Null
    $commit = (Invoke-Git 'rev-parse', 'HEAD').Text
    # The branch belongs to this workflow alone.
    Invoke-Git 'push', '--force', 'origin', "${commit}:refs/heads/$Branch" | Out-Null
    Write-Host "Pushed $commit to $Branch."
}

$runs = Invoke-GitHubApi "repos/$Repository/actions/workflows/$CiWorkflow/runs?head_sha=$commit&event=workflow_dispatch&per_page=1"
if ($runs.Status -eq 404) {
    return Stop-WithoutCi "this repository has no .github/workflows/$CiWorkflow." $commit
}
if ($runs.Status -eq 403) {
    return Stop-WithoutCi 'the caller workflow must grant "actions: write".' $commit
}
if (-not $runs.Ok) { throw "Could not read the CI runs: $($runs.Text)" }

$run = @($runs.Data.workflow_runs) | Select-Object -First 1
if ($run -and $run.status -ne 'completed') {
    Write-Host "CI is still running on ${commit}: $($run.html_url)"
    return New-Result 'CiRunning' $commit
}

$passed = $false
if ($run) {
    $jobs = Invoke-GitHubApi "repos/$Repository/actions/runs/$($run.id)/jobs?per_page=100"
    if (-not $jobs.Ok) { throw "Could not read the jobs of $($run.html_url): $($jobs.Text)" }
    $summary = @($jobs.Data.jobs | Where-Object { $_.name -ceq $CiJob })
    if (-not $summary) {
        return Stop-WithoutCi "$CiWorkflow has no job named $CiJob. $($run.html_url)" $commit
    }
    $passed = @($summary | Where-Object { $_.conclusion -ceq 'success' }).Count -gt 0
}

if (-not $passed) {
    $start = Invoke-GitHubApi '-X', 'POST', "repos/$Repository/actions/workflows/$CiWorkflow/dispatches", '-f', "ref=$Branch"
    if ($start.Status -eq 403) {
        return Stop-WithoutCi 'the caller workflow must grant "actions: write".' $commit
    }
    if ($start.Status -eq 422) {
        return Stop-WithoutCi "GitHub could not start .github/workflows/$CiWorkflow. It needs a workflow_dispatch trigger. $($start.Text)" $commit
    }
    if (-not $start.Ok) { throw "Could not start CI on ${Branch}: $($start.Text)" }
    if ($run) {
        throw "The job $CiJob did not pass on $commit, so $DefaultBranch stays as it is: $($run.html_url) This run started CI again."
    }
    Write-Host "Started CI on $commit. A later run lands it when $CiJob passes."
    return New-Result 'CiStarted' $commit
}

$status = 'Landed'
$pushArguments = 'push', 'origin', "${commit}:refs/heads/$DefaultBranch"
$push = Invoke-Git $pushArguments -AllowFailure
if (-not $push.Ok) {
    if (Test-DefaultBranchMoved) { return New-Result 'Outdated' $commit }
    Publish-RequiredCheck $jobs.Data.jobs $commit $run.html_url
    $push = Invoke-Git $pushArguments -AllowFailure
}
if ($push.Ok) {
    Write-Host "CI passed. Fast-forwarded $DefaultBranch to $commit."
}
else {
    Write-Host "$DefaultBranch refused the push; using a pull request. $($push.Text)"
    $owner = ($Repository -split '/')[0]
    $open = Invoke-GitHubApi "repos/$Repository/pulls?state=open&head=${owner}:$Branch&base=$DefaultBranch"
    if (-not $open.Ok) { throw "Could not list the pull requests: $($open.Text)" }
    $pull = @($open.Data) | Select-Object -First 1
    if (-not $pull) {
        $created = Invoke-GitHubApi "repos/$Repository/pulls", '-f', "title=$Title", '-f', "head=$Branch", '-f', "base=$DefaultBranch", `
            '-f', "body=Generated by the Sync Global Rules workflow. Updates ``$File`` $Source. CI passed: $($run.html_url). Edit the rules upstream, not here."
        if (-not $created.Ok) {
            throw "Could not open the pull request. Turn on Settings > Actions > General > 'Allow GitHub Actions to create and approve pull requests', or merge the branch $Branch by hand. $($created.Text)"
        }
        $pull = $created.Data
    }
    if (Test-DefaultBranchMoved) { return New-Result 'Outdated' $commit }
    # Only one of these can be allowed. The sha pins the commit that CI tested.
    $merged = $false
    $refusals = @()
    foreach ($method in 'rebase', 'squash', 'merge') {
        $merge = Invoke-GitHubApi '-X', 'PUT', "repos/$Repository/pulls/$($pull.number)/merge", '-f', "merge_method=$method", '-f', "sha=$commit"
        if ($merge.Ok) { $merged = $true; break }
        $refusals += "${method}: $($merge.Text)"
    }
    if (-not $merged) { throw "CI passed, but GitHub refused to merge $($pull.html_url): $($refusals -join '; ')" }
    Write-Host "CI passed. Merged $($pull.html_url)."
    $status = 'Merged'
}

Remove-SyncBranch
New-Result $status $commit
