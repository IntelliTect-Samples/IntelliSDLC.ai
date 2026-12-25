#Requires -Version 7.0

<#
    The logic behind the Deploy workflow (issue #621, item 7) and the
    root-test change detection it depends on. Kept here, not inline in YAML,
    so it is unit-tested (.github/ci/tests/Deploy.Tests.ps1).

    Deploy channel: every machine's marketplace follows the `deployed` branch
    with autoUpdate on. A deploy moves `deployed` to a `main` commit whose
    required checks all passed -- a plain fast-forward push of exactly that
    commit, never a force push and never the tip of `main`.
#>

Set-StrictMode -Version Latest

# The CI jobs, by check name, that must pass on a commit before it deploys.
# The `deployed` and `main` rulesets require the same names.
$script:RequiredChecks = @(
    'validate'
    'Pester tests (.github/)'
    'Pester tests (repo root, Windows)'
    'Claude plugin validate'
)

# What the root-test jobs exercise or read. A change elsewhere skips them; a
# skipped job still reports, and counts as passed.
$script:RootTestPatterns = @(
    '^[^/]+$'                                  # every root-level file, dotfiles included
    '^\.githooks/'
    '^templates/'
    '^\.github/ci/'
    '^\.claude-plugin/'
    '^\.claude/skills/'
    '^\.claude/settings\.json$'                # the shared allow list the sync tests read
    '^\.github/skills/'
    '^\.github/workflows/root-tests\.yml$'
    '^\.github/workflows/sync-global-rules\.yml$' # pinned by Sync-GlobalRules.Tests.ps1
    '^\.github/actions/sync-global-rules/'      # pinned there, too
    '^\.claude/CLAUDE\.md$'                     # its import is pinned by Sync-GlobalRules.Tests.ps1
)

function Get-RequiredCheck {
    <# The names of the required checks. #>
    return $script:RequiredChecks
}

function Test-RootTestsNeeded {
    <#
        True when any changed path is one the root tests exercise, or when the
        changed paths are unknown ($null: a new branch, a force push).
    #>
    param([AllowNull()][AllowEmptyCollection()][string[]]$ChangedPath)
    if ($null -eq $ChangedPath) { return $true }
    foreach ($path in $ChangedPath) {
        $p = ($path -replace '\\', '/').Trim()
        if (-not $p) { continue }
        foreach ($pattern in $script:RootTestPatterns) { if ($p -match $pattern) { return $true } }
    }
    return $false
}

function Get-ChangedPath {
    <# The paths changed between two commits, or $null when the range cannot be read. #>
    param([string]$Base, [Parameter(Mandatory)][string]$Head)
    if (-not $Base -or $Base -match '^0+$') { return $null }
    $output = & git diff --name-only --no-renames $Base $Head 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    return [string[]]@($output)
}

function Get-DeployVerdict {
    <#
        Whether every required check passed on a commit, judged by the latest
        run of each check. Success and skipped count as passed.
    #>
    param([AllowEmptyCollection()][object[]]$CheckRun)
    $missing = @(); $pending = @(); $failed = @()
    foreach ($name in $script:RequiredChecks) {
        $latest = @($CheckRun | Where-Object { $_.name -eq $name } | Sort-Object { [long]$_.id } -Descending) | Select-Object -First 1
        if (-not $latest) { $missing += $name; continue }
        if ($latest.status -ne 'completed') { $pending += $name; continue }
        if ($latest.conclusion -notin 'success', 'skipped') { $failed += "$name ($($latest.conclusion))" }
    }
    [pscustomobject]@{
        Ready   = ($missing.Count + $pending.Count + $failed.Count) -eq 0
        Missing = $missing
        Pending = $pending
        Failed  = $failed
    }
}

function Invoke-DeployGit {
    <# git, wrapped so the tests can stand in for it. Sets $LASTEXITCODE. #>
    param([Parameter(ValueFromRemainingArguments)][string[]]$Arguments)
    & git @Arguments
}

function Get-CommitCheckRun {
    <# Every check run on $Sha, through the GitHub API. #>
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Sha)
    $json = & gh api --paginate "repos/$Repository/commits/$Sha/check-runs?per_page=100" --jq '.check_runs[] | {name, status, conclusion, id}'
    if ($LASTEXITCODE -ne 0) { throw "Could not read the check runs of $Sha." }
    @($json | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json })
}

function Invoke-Deploy {
    <#
        Move `deployed` to $HeadSha when it is on `main`, every required check
        passed on it, deploys are not paused, and `deployed` is behind it.

        Returns what it did. A check still pending is not an error: the CI run
        that finishes last deploys. A failed check, or a `deployed` that a
        fast-forward cannot reach, throws so the run shows red.
    #>
    param(
        [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$HeadSha,
        [Parameter(Mandatory)][string]$Repository,
        [AllowEmptyString()][string]$Paused = '',
        [string]$Branch = 'main',
        [string]$DeployBranch = 'deployed'
    )
    function Skip([string]$Reason) {
        Write-Host "Not deployed: $Reason"
        return [pscustomobject]@{ Deployed = $false; Reason = $Reason }
    }

    if ($Paused -match '^(?i:true|1|yes)$') { return (Skip "deploys are paused (DEPLOY_PAUSED=$Paused).") }

    Invoke-DeployGit fetch --quiet origin $Branch $DeployBranch | Out-Null
    Invoke-DeployGit merge-base --is-ancestor $HeadSha "origin/$Branch" | Out-Null
    if ($LASTEXITCODE -ne 0) { return (Skip "$HeadSha is not on $Branch.") }

    $verdict = Get-DeployVerdict -CheckRun @(Get-CommitCheckRun -Repository $Repository -Sha $HeadSha)
    if ($verdict.Failed.Count -gt 0) { throw "Required checks failed on $HeadSha`: $($verdict.Failed -join ', ')." }
    if (-not $verdict.Ready) {
        return (Skip "required checks not finished on $HeadSha`: $(@($verdict.Pending) + @($verdict.Missing) -join ', '). The last CI run to finish deploys.")
    }

    Invoke-DeployGit merge-base --is-ancestor $HeadSha "origin/$DeployBranch" | Out-Null
    if ($LASTEXITCODE -eq 0) { return (Skip "$DeployBranch already contains $HeadSha.") }
    Invoke-DeployGit merge-base --is-ancestor "origin/$DeployBranch" $HeadSha | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "$DeployBranch is not an ancestor of $HeadSha, so a fast-forward push cannot reach it. Move $DeployBranch by hand after checking why." }

    Invoke-DeployGit push origin "$($HeadSha):refs/heads/$DeployBranch" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "git push of $HeadSha to $DeployBranch failed." }
    Write-Host "Deployed $HeadSha to $DeployBranch."
    return [pscustomobject]@{ Deployed = $true; Reason = "moved $DeployBranch to $HeadSha" }
}

Export-ModuleMember -Function Get-RequiredCheck, Test-RootTestsNeeded, Get-ChangedPath, Get-DeployVerdict,
    Invoke-DeployGit, Get-CommitCheckRun, Invoke-Deploy
