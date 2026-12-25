#Requires -Version 7.5

<#
    Deploys a project by itself after green CI on main (issue #702). README.md
    in this folder explains both halves:

      - in CI, Publish-GreenCommit records the commit on the branch ci-green-main;
      - on the server, Invoke-AutoDeploy fetches that branch and runs the
        project's own deploy script for a new commit.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:MarkBranch = 'ci-green-main'
$script:MarkFile = 'commit'
$script:CommitPattern = '\A[0-9a-f]{40}\z'

# A deploy script's exit code for "not now, nothing changed" (EX_TEMPFAIL).
$script:NotNow = 75
# The pause after the first "not now" grows by this much each time, up to the longest one.
$script:PauseStep = [TimeSpan]::FromMinutes(5)
$script:LongestPause = [TimeSpan]::FromMinutes(30)
# How long a commit may wait before a person hears of it.
$script:Patience = [TimeSpan]::FromHours(3)
# The longest a deploy script may run, for `timeout`.
$script:ScriptLimit = '1h'

function Invoke-GitHubApi {
    # `gh api` with an optional JSON body; the parsed answer, or $null for a 404 with -AllowMissing.
    param([string]$Path, [string]$Method = 'GET', [hashtable]$Body, [switch]$AllowMissing)
    $arguments = @('api', $Path, '--method', $Method)
    if ($Body) {
        $output = $Body | ConvertTo-Json -Depth 5 -Compress | gh @arguments --input - 2>&1
    }
    else { $output = gh @arguments 2>&1 }
    $failed = $LASTEXITCODE -ne 0
    # Without a failure, stderr holds only gh's own remarks, which are not part of the answer.
    $text = ($output | Where-Object { $failed -or $_ -isnot [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n"
    if ($failed) {
        if ($AllowMissing -and $text -match 'HTTP 404') { return $null }
        throw "GitHub refused $Method ${Path}: $text"
    }
    return $text | ConvertFrom-Json
}

function Set-GreenMark {
    # One try to record the commit; the line that says what happened.
    param([string]$Repository, [string]$Commit)
    $head = Invoke-GitHubApi "repos/$Repository/git/ref/heads/$script:MarkBranch" -AllowMissing
    $parents = @()
    if ($head) {
        $parents = @($head.object.sha)
        $file = Invoke-GitHubApi "repos/$Repository/contents/$($script:MarkFile)?ref=$($head.object.sha)"
        $marked = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($file.content)).Trim()
        $status = (Invoke-GitHubApi "repos/$Repository/compare/$marked...$Commit").status
        if ($status -in 'identical', 'behind') {
            Write-Output "Nothing to mark: $Commit is not newer than $marked."
            return
        }
        if ($status -ne 'ahead') { throw "$Commit does not follow $marked, the last commit marked green." }
    }
    $tree = Invoke-GitHubApi "repos/$Repository/git/trees" -Method POST -Body @{
        tree = @(@{ path = $script:MarkFile; mode = '100644'; type = 'blob'; content = "$Commit`n" })
    }
    $new = Invoke-GitHubApi "repos/$Repository/git/commits" -Method POST -Body @{
        message = "ci: $Commit is green"; tree = $tree.sha; parents = $parents
    }
    # Not forced: if another run moved the branch meanwhile, GitHub refuses this one with 422.
    if ($head) {
        Invoke-GitHubApi "repos/$Repository/git/refs/heads/$script:MarkBranch" -Method PATCH -Body @{ sha = $new.sha; force = $false } | Out-Null
    }
    else {
        Invoke-GitHubApi "repos/$Repository/git/refs" -Method POST -Body @{ ref = "refs/heads/$script:MarkBranch"; sha = $new.sha } | Out-Null
    }
    Write-Output "Marked $Commit as green."
}

function Publish-GreenCommit {
    <#
        Records -Commit as the newest commit of main on which CI passed. A
        commit that is older than the recorded one changes nothing, because a
        late CI run must not move the mark back.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Repository,
        [Parameter(Mandatory)][ValidatePattern('\A[0-9a-f]{40}\z')][string]$Commit)
    # Two runs can end at the same time. The one that GitHub refuses looks again at what is marked now.
    for ($try = 1; ; $try++) {
        try { return Set-GreenMark $Repository $Commit }
        catch {
            if ($try -eq 5 -or $_.Exception.Message -notmatch 'HTTP (409|422)') { throw }
            Start-Sleep -Seconds $try
        }
    }
}

function Invoke-Git {
    # git in -Repository; its output. Throws with git's own words when it fails.
    param([string]$Repository, [string[]]$Arguments)
    $output = & git -C $Repository @Arguments 2>&1
    $text = ($output | ForEach-Object { "$_" }) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments[0]) failed: $text" }
    return $text.Trim()
}

function Test-GitAncestor {
    param([string]$Repository, [string]$Older, [string]$Newer)
    & git -C $Repository merge-base --is-ancestor $Older $Newer 2>&1 | Out-Null
    if ($LASTEXITCODE -gt 1) { throw "git cannot compare $Older with $Newer." }
    return $LASTEXITCODE -eq 0
}

function Send-AutoDeployNotice {
    # One Pushover message, when <root>/pushover.env has the two keys. Without the file, the log is all there is.
    param([string]$Root, [string]$Message)
    # Pushover refuses more than 1024 characters.
    if ($Message.Length -gt 1000) { $Message = $Message.Substring(0, 1000) }
    Write-Host "NOTICE: $Message"
    $file = Join-Path $Root 'pushover.env'
    if (-not (Test-Path -LiteralPath $file)) { return }
    $keys = @{}
    foreach ($line in Get-Content -LiteralPath $file) {
        if ($line -match '^\s*(PUSHOVER_\w+)\s*=\s*[''"]?([^''"\s]+)') { $keys[$Matches[1]] = $Matches[2] }
    }
    try {
        $body = @{ token = $keys['PUSHOVER_APP_TOKEN']; user = $keys['PUSHOVER_USER_KEY']; title = 'Automatic deployment'; message = $Message }
        Invoke-RestMethod -Uri 'https://api.pushover.net/1/messages.json' -Method Post -Body $body -TimeoutSec 30 | Out-Null
    }
    # The type only: an error's text can hold the request.
    catch { Write-Host "The notice was not sent ($($_.Exception.GetType().Name))." }
}

function Send-LateNotice {
    # Tells the owner once that a commit has waited too long.
    param([string]$Root, [string]$Name, [hashtable]$State, [DateTimeOffset]$Now, [string]$Reason)
    $waited = $Now - [DateTimeOffset]::Parse($State.since, [cultureinfo]::InvariantCulture)
    if ($State.told -or $waited -lt $script:Patience) { return }
    $State.told = $true
    Send-AutoDeployNotice $Root "$Name could not be deployed for $([int]$waited.TotalHours) hours. It keeps trying. $Reason"
}

function Read-ProjectState {
    param([string]$Path)
    $state = @{ live = $null; settled = $null; since = $null; tries = 0; next = $null; told = $false; running = $false }
    if (Test-Path -LiteralPath $Path) {
        $saved = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable -DateKind String
        foreach ($key in @($state.Keys)) { if ($saved.ContainsKey($key)) { $state[$key] = $saved[$key] } }
    }
    return $state
}

function Add-Try {
    # Counts a try that has not succeeded yet, and says when the next one may start.
    param([hashtable]$State, [DateTimeOffset]$Now)
    if (-not $State.since) { $State.since = $Now.ToString('o') }
    $pause = [Math]::Min($script:PauseStep.Ticks * $State.tries, $script:LongestPause.Ticks)
    $State.next = $Now.AddTicks($pause).ToString('o')
    $State.tries++
}

function Clear-Try {
    param([hashtable]$State)
    $State.since = $State.next = $null; $State.tries = 0; $State.told = $false
}

function Save-ProjectState {
    param([string]$Path, [hashtable]$State)
    $State | ConvertTo-Json | Set-Content -LiteralPath "$Path.new"
    Move-Item -LiteralPath "$Path.new" -Destination $Path -Force
}

function Get-GreenCommit {
    # Fetches the project; the commit that CI marked green, or $null when none is marked yet.
    param([string]$Repository, [string]$Url, [string]$SshCommand)
    if (-not (Test-Path -LiteralPath (Join-Path $Repository '.git'))) {
        New-Item -ItemType Directory -Path $Repository -Force | Out-Null
        Invoke-Git $Repository @('init', '--quiet') | Out-Null
        Invoke-Git $Repository @('remote', 'add', 'origin', $Url) | Out-Null
    }
    # Left behind when a run was cut off. No other git runs here: Invoke-AutoDeploy holds the lock.
    Get-ChildItem -LiteralPath (Join-Path $Repository '.git') -Filter '*.lock' -File -Recurse -Force | Remove-Item -Force
    # The installer can change the address.
    Invoke-Git $Repository @('remote', 'set-url', 'origin', $Url) | Out-Null
    Invoke-Git $Repository @('-c', "core.sshCommand=$SshCommand", 'fetch', '--quiet', '--prune', '--no-tags', 'origin',
        '+refs/heads/main:refs/remotes/origin/main', "+refs/heads/$script:MarkBranch*:refs/remotes/origin/$script:MarkBranch*") | Out-Null
    & git -C $Repository rev-parse --verify --quiet "refs/remotes/origin/$script:MarkBranch" | Out-Null
    if ($LASTEXITCODE -ne 0) { return $null }
    $commit = Invoke-Git $Repository @('show', "refs/remotes/origin/${script:MarkBranch}:$script:MarkFile")
    if ($commit -notmatch $script:CommitPattern) { throw "The branch $script:MarkBranch does not name a commit." }
    # CI's own job writes the mark, but any workflow in the project could. Only what is on main may run here.
    & git -C $Repository cat-file -e "$commit^{commit}" 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-GitAncestor $Repository $commit 'refs/remotes/origin/main')) {
        throw "The commit $commit is marked green, but it is not on main."
    }
    return $commit
}

function Invoke-ProjectScript {
    # Checks out -Commit and runs the project's deploy script with the live commit as its argument.
    param([string]$Repository, [string]$Commit, [string]$Script, [AllowNull()][string]$Live)
    Invoke-Git $Repository @('checkout', '--quiet', '--force', '--detach', $Commit) | Out-Null
    Invoke-Git $Repository @('clean', '-ffdxq') | Out-Null
    if (Test-Path -LiteralPath (Join-Path $Repository '.gitmodules')) {
        Invoke-Git $Repository @('submodule', '--quiet', 'update', '--init', '--recursive', '--force') | Out-Null
        Invoke-Git $Repository @('submodule', '--quiet', 'foreach', '--recursive', 'git clean -ffdxq') | Out-Null
    }
    $path = Join-Path $Repository $Script
    if (-not (Test-Path -LiteralPath $path)) { throw "The commit has no $Script." }
    $last = ''
    Push-Location $Repository
    try {
        # Every line goes to the log; the last one says why in a notice.
        # A .ps1 gets a process of its own, so that its errors end it and not this job.
        $command, $arguments = $path -like '*.ps1' ? ((Get-Command pwsh -CommandType Application)[0].Source, @('-NoProfile', '-NonInteractive', '-File', $path, "$Live")) : ($path, @("$Live"))
        & timeout --kill-after=1m $script:ScriptLimit $command @arguments 2>&1 | ForEach-Object { if ("$_".Trim()) { $last = "$_".Trim() }; Write-Host "  $_" }
        # `timeout` gives 124, or 137 when it had to kill the script. Like a run that a restart cut off, it is tried again.
        if ($LASTEXITCODE -in 124, 137) { return @{ ExitCode = $script:NotNow; Last = "The script was stopped after $script:ScriptLimit. $last" } }
        return @{ ExitCode = $LASTEXITCODE; Last = $last }
    }
    finally { Pop-Location }
}

function Update-AutoDeployProject {
    <#
        One project's turn. Returns what happened: Current, Waiting, Deployed,
        NotNow or Failed. State is kept in <root>/projects/<name>/state.json.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][hashtable]$Project,
        [DateTimeOffset]$Now = [DateTimeOffset]::UtcNow)
    $name = $Project.name
    $folder = Join-Path $Root 'projects' $name
    $repository = Join-Path $folder 'repo'
    $statePath = Join-Path $folder 'state.json'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $state = Read-ProjectState $statePath
    if ($state.next -and $Now -lt [DateTimeOffset]::Parse($state.next, [cultureinfo]::InvariantCulture)) { return 'Waiting' }

    $ssh = "ssh -i '$(Join-Path $folder 'key')' -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20 " +
        "-o StrictHostKeyChecking=yes -o UserKnownHostsFile='$(Join-Path $Root 'known_hosts')'"
    $counted = $false
    try {
        $commit = Get-GreenCommit $repository $Project.url $ssh
        # A mark that is older than the live commit is a late one, not a wish to go back: revert on main for that.
        if (-not $commit -or ($state.settled -and (Test-GitAncestor $repository $commit $state.settled))) {
            if ($state.since) { Clear-Try $state; Save-ProjectState $statePath $state }
            return 'Current'
        }
        Write-Host "${name}: deploying $commit (live: $($state.live ?? 'unknown'))."
        # Counted before the script starts, so that a run that is cut off counts as a try, and is told too.
        if ($state.running) { Send-LateNotice $Root $name $state $Now 'The last try did not finish.' }
        Add-Try $state $Now
        $counted = $state.running = $true
        Save-ProjectState $statePath $state
        $run = Invoke-ProjectScript $repository $commit $Project.script $state.live
    }
    catch {
        # The script did not run, for example because GitHub did not answer.
        if (-not $counted) { Add-Try $state $Now }
        $run = @{ ExitCode = $script:NotNow; Last = $_.Exception.Message }
    }

    $state.running = $false
    if ($run.ExitCode -eq $script:NotNow) {
        Write-Host "${name}: not now, try $($state.tries): $($run.Last)"
        Send-LateNotice $Root $name $state $Now $run.Last
        Save-ProjectState $statePath $state
        return 'NotNow'
    }

    $state.settled = $commit
    if ($run.ExitCode -eq 0) { $state.live = $commit }
    Clear-Try $state
    Save-ProjectState $statePath $state
    if ($run.ExitCode -eq 0) {
        Write-Host "${name}: $commit is live."
        return 'Deployed'
    }
    Send-AutoDeployNotice $Root "$name $($commit.Substring(0, 7)) failed, and does not run again. The next commit on main does. $($run.Last)"
    return 'Failed'
}

function Invoke-AutoDeploy {
    <# Every project in <root>/projects.json, one after the other. One run at a time. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)
    $lockPath = Join-Path $Root 'lock'
    try { $lock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] { Write-Host 'Another run is in progress.'; return }
    try {
        foreach ($project in Get-Content -LiteralPath (Join-Path $Root 'projects.json') -Raw | ConvertFrom-Json -AsHashtable) {
            # One project's trouble must not keep the others from their turn.
            try { Update-AutoDeployProject -Root $Root -Project $project | Out-Null }
            catch { Write-Host "$($project.name): $($_.Exception.Message)" }
        }
    }
    finally { $lock.Dispose() }
}

Export-ModuleMember -Function Publish-GreenCommit, Update-AutoDeployProject, Invoke-AutoDeploy
