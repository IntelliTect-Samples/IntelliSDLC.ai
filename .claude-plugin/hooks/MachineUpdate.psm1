#Requires -Version 7.3
<#
    The machine updater (issue #642). One script owns this machine's
    IntelliSDLC.ai setup and brings it to the `deployed` branch:

      1. a dedicated clone of `deployed`, which nobody edits
      2. the shared user settings (allow rules, plugin source)
      3. the Claude Code plugin: installed at user scope, and every project-
         or local-scope copy updated
      4. the user's personal rules, from their private repository (issue #666)
      5. the rules copies for every agent (Install-GlobalSkills.ps1)
      6. the scheduled task that runs this at logon and once a day, with no
         window (Windows)
      7. a stamp: the commit, the time and each step's result

    Nothing here prompts or waits for input. Every step runs even when an
    earlier one fails; the stamp records which failed.

    The plugin's SessionStart hook (Show-RulesVersion.ps1) reads the stamp,
    compares the loaded rules with `deployed`, and starts the updater when
    this machine has not caught up.
#>
Set-StrictMode -Version Latest

$script:Repo = 'IntelliTect-Samples/IntelliSDLC.ai'
$script:Branch = 'deployed'
$script:Marketplace = 'intellisdlc-ai'
$script:PluginId = 'intellisdlc@intellisdlc-ai'
# In the signed-in user's own GitHub account. GitHub redirects a renamed
# repository, so machines on an older updater keep working after a rename.
$script:PersonalRepo = 'personal-config'
$script:PersonalFile = 'agents/INSTRUCTIONS.md'
$script:TaskFullName = '\IntelliSDLC\Update'
$script:TaskDaysInterval = 1   # run once a day, plus at logon
$script:GitRepoVariables = @('GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_COMMON_DIR', 'GIT_OBJECT_DIRECTORY')
$script:LogonDelay = 'PT2M'   # wait for the network after logon
$script:StaleAfterHours = 48   # past this, the daily task has missed a run
$script:DeployedCacheMinutes = 60
$script:FailedLookupCacheMinutes = 5
$script:LsRemoteTimeoutMs = 3000
$script:StatusName = 'intellisdlc'   # this updater's file in StatusDir
$script:StatusSchema = 1
$script:StatusTextLimit = 300   # status files must not flood the session
$script:StatusNameLimit = 60
$script:StatusLineLimit = 10
$script:StaleGraceMinutes = 60   # time for a missed run to start after the machine was off or asleep

# ---------------------------------------------------------------------------
# Paths and small helpers
# ---------------------------------------------------------------------------

function Get-MachineUpdatePaths {
    <#
        Where the updater keeps its clone, stamp, log and cache. The clone is
        under LOCALAPPDATA on Windows and ~/.local/share elsewhere, and so is
        StatusDir, the folder every machine updater shares
        (docs/updater-status.md). The rest sit in Claude Code's user
        configuration folder (CLAUDE_CONFIG_DIR, or ~/.claude).
    #>
    param(
        [string]$HomeDir = $(if ($IsWindows -and $env:USERPROFILE) { $env:USERPROFILE } else { $HOME }),
        [string]$LocalAppData = $env:LOCALAPPDATA,
        [string]$ClaudeConfigDir = $env:CLAUDE_CONFIG_DIR
    )
    $dataRoot = if ($LocalAppData) { $LocalAppData } else { Join-Path $HomeDir '.local/share' }
    $config = if ($ClaudeConfigDir) { $ClaudeConfigDir } else { Join-Path $HomeDir '.claude' }
    [pscustomobject]@{
        HomeDir       = $HomeDir
        CloneDir      = [System.IO.Path]::GetFullPath((Join-Path $dataRoot 'IntelliSDLC.ai'))
        ConfigDir     = [System.IO.Path]::GetFullPath($config)
        StampPath     = [System.IO.Path]::GetFullPath((Join-Path $config 'intellisdlc-stamp.json'))
        LogPath       = [System.IO.Path]::GetFullPath((Join-Path $config 'intellisdlc-update.log'))
        DeployedCache = [System.IO.Path]::GetFullPath((Join-Path $config 'intellisdlc-deployed.json'))
        StaleSeen     = [System.IO.Path]::GetFullPath((Join-Path $config 'intellisdlc-stale-seen.json'))
        StatusDir     = [System.IO.Path]::GetFullPath((Join-Path $dataRoot 'MachineUpdaters'))
        PersonalRules = [System.IO.Path]::GetFullPath((Join-Path $HomeDir '.intellisdlc/PERSONAL-INSTRUCTIONS.md'))
    }
}

function Write-Utf8File {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
}

function Move-Utf8File {
    <# Write a file and put it in place in one step, so a reader never sees half of it. #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Text)
    $temp = "$Path.$PID-$([guid]::NewGuid().ToString('N').Substring(0, 8)).tmp"
    try {
        Write-Utf8File -Path $temp -Text $Text
        # Windows refuses the replace while a reader has the file open, which lasts a moment.
        for ($try = 1; ; $try++) {
            try { [System.IO.File]::Move($temp, $Path, $true); break }
            catch { if ($try -ge 5) { throw }; Start-Sleep -Milliseconds 50 }
        }
    }
    finally { Remove-Item -LiteralPath $temp -ErrorAction SilentlyContinue }
}

function Format-UtcTime {
    <# 2026-12-23T16:00:04Z. Invariant: some cultures use '.' for ':' or another calendar's year. #>
    param([Parameter(Mandatory)][datetime]$Time)
    return $Time.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
}

function Test-SamePath {
    <# True when two paths name the same file or folder: case-insensitive on Windows and macOS. #>
    param([string]$A, [string]$B)
    if (-not $A -or -not $B) { return $false }
    $a = [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath($A))
    $b = [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath($B))
    $comparison = if ($IsWindows -or $IsMacOS) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    return [string]::Equals($a, $b, $comparison)
}

function Test-IsWindows { return [bool]$IsWindows }

function Format-StepDetail {
    <# Plain text for the stamp and log, one line per result, never cut to the console width. #>
    param([AllowNull()][object[]]$Detail)
    @($Detail | ForEach-Object {
            if ($_ -is [pscustomobject] -and $_.PSObject.Properties['Status']) {
                $name = if ($_.PSObject.Properties['Action']) { "$($_.Action): " } else { '' }
                $more = if ($_.PSObject.Properties['Detail'] -and $_.Detail) { " -- $($_.Detail)" } else { '' }
                "$name$($_.Status)$more"
            }
            elseif ($null -ne $_) { "$_" }
        }) -join "`n"
}

# ---------------------------------------------------------------------------
# Step 1: the dedicated clone
# ---------------------------------------------------------------------------

function Invoke-Git {
    <# Run git with no prompt of any kind. Throws with git's output when it fails. #>
    param([Parameter(Mandatory)][string[]]$Arguments)
    $env:GIT_TERMINAL_PROMPT = '0'
    $env:GCM_INTERACTIVE = 'never'
    # A run started from a git hook or alias inherits these, and they would
    # point every call at that repository instead of the one named by -C.
    foreach ($name in $script:GitRepoVariables) {
        Remove-Item -LiteralPath "env:$name" -ErrorAction SilentlyContinue
    }
    $output = $null | & git -c credential.interactive=false @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' ') exited $LASTEXITCODE`: $($output -join ' ')" }
    return $output
}

function Get-CloneCommit {
    <#
        The commit the clone in $CloneDir holds, or $null when $CloneDir is
        not the top of a working git repository. A broken `.git` makes git
        walk up to a parent repository, such as a dotfiles repo in the
        profile folder; a non-empty --show-prefix catches that.
    #>
    param([Parameter(Mandatory)][string]$CloneDir)
    if (-not (Test-Path -LiteralPath (Join-Path $CloneDir '.git'))) { return $null }
    try {
        $info = @(Invoke-Git @('-C', $CloneDir, 'rev-parse', '--show-prefix', 'HEAD'))
        if ($info.Count -ne 2 -or "$($info[0])".Trim()) { return $null }
        return "$($info[1])".Trim()
    }
    catch { return $null }
}

function Move-Folder {
    <#
        Rename a folder in one step. Directory.Move fails as a whole when a
        file inside is locked; Move-Item would fall back to moving file by
        file and could split the clone. A seam for tests.
    #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Destination)
    [System.IO.Directory]::Move($Path, $Destination)
}

function Get-SetAsideClone {
    <# The set-aside copies this module makes ("<leaf>.old-<8 hex>"), newest first. Nothing else matches. #>
    param([Parameter(Mandatory)][string]$CloneDir)
    $parent = Split-Path $CloneDir -Parent
    if (-not (Test-Path -LiteralPath $parent)) { return }
    $pattern = '^' + [regex]::Escape((Split-Path $CloneDir -Leaf)) + '\.old-[0-9a-f]{8}$'
    Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -cmatch $pattern } | Sort-Object LastWriteTimeUtc -Descending
}

function Repair-CloneFolder {
    <#
        Finish or undo a swap that a killed run left half done: when the
        clone folder is missing, move back the newest set-aside copy that
        holds the updater. With -AsUpdater (the updater itself, not the
        session hook), prefer a verified new clone ($CloneDir.new), and
        delete leftover set-aside and half-made copies, best-effort: a locked
        one stays for a later run. The hook never touches $CloneDir.new, which
        a running updater may still be making.
    #>
    param([Parameter(Mandatory)][string]$CloneDir, [switch]$AsUpdater)
    $new = "$CloneDir.new"
    $setAside = @(Get-SetAsideClone -CloneDir $CloneDir)
    if (-not (Test-Path -LiteralPath $CloneDir)) {
        if ($AsUpdater -and (Test-Path -LiteralPath (Join-Path $new 'Update-IntelliSDLC.ps1')) -and (Get-CloneCommit -CloneDir $new)) {
            Move-Folder -Path $new -Destination $CloneDir
        }
        else {
            $keep = $setAside | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'Update-IntelliSDLC.ps1') } | Select-Object -First 1
            if ($keep) { Move-Folder -Path $keep.FullName -Destination $CloneDir }
        }
    }
    if (-not $AsUpdater -or -not (Test-Path -LiteralPath $CloneDir)) { return }
    foreach ($leftover in @($setAside | ForEach-Object FullName) + $new) {
        if ($leftover -and (Test-Path -LiteralPath $leftover)) {
            Remove-Item -LiteralPath $leftover -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Sync-DeployedClone {
    <#
        Make $CloneDir an exact copy of the `deployed` branch of $RemoteUrl:
        clone it when missing, otherwise fetch and reset hard. The clone is
        the updater's own; local changes in it are discarded. A clone that a
        killed run left broken is cloned again beside it, and swapped in only
        when that clone works, so a failed clone never removes the updater.
        Returns the commit it now holds.
    #>
    param(
        [Parameter(Mandatory)][string]$CloneDir,
        [string]$RemoteUrl = "https://github.com/$script:Repo.git",
        [string]$Branch = $script:Branch
    )
    $fresh = {
        $new = "$CloneDir.new"
        if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
        # A locked leftover from an earlier swap must not block this one.
        $old = "$CloneDir.old-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        New-Item -ItemType Directory -Path (Split-Path $CloneDir -Parent) -Force | Out-Null
        Invoke-Git @('clone', '--quiet', '--branch', $Branch, '--single-branch', $RemoteUrl, $new) | Out-Null
        if (-not (Get-CloneCommit -CloneDir $new)) { throw "The new clone in $new does not work." }
        # Single renames: a locked file fails the first as a whole, and a
        # failed second one puts the old clone back.
        if (Test-Path -LiteralPath $CloneDir) { Move-Folder -Path $CloneDir -Destination $old }
        try { Move-Folder -Path $new -Destination $CloneDir }
        catch {
            if ((Test-Path -LiteralPath $old) -and -not (Test-Path -LiteralPath $CloneDir)) { Move-Folder -Path $old -Destination $CloneDir }
            throw
        }
        Remove-Item -LiteralPath $old -Recurse -Force -ErrorAction SilentlyContinue
    }
    Repair-CloneFolder -CloneDir $CloneDir -AsUpdater
    # Never run fetch or reset unless the folder is its own repository: a
    # broken clone inside another repository would reset that one.
    if (-not (Get-CloneCommit -CloneDir $CloneDir)) { & $fresh }
    else {
        Invoke-Git @('-C', $CloneDir, 'fetch', '--quiet', $RemoteUrl, $Branch) | Out-Null
        try {
            Invoke-Git @('-C', $CloneDir, 'reset', '--quiet', '--hard', 'FETCH_HEAD') | Out-Null
            Invoke-Git @('-C', $CloneDir, 'clean', '--quiet', '-fd') | Out-Null
        }
        catch {
            # The fetch worked, so the remote is fine and the clone is not:
            # a lock file or a broken index from a killed run.
            & $fresh
        }
    }
    $commit = Get-CloneCommit -CloneDir $CloneDir
    if (-not $commit) { throw "$CloneDir is not a working clone after the update." }
    return $commit
}

# ---------------------------------------------------------------------------
# Step 3: the plugin
# ---------------------------------------------------------------------------

function Find-ClaudeCli {
    <#
        The claude CLI. A scheduled task may not see the same PATH as a
        terminal, and each machine installs it in a different place, so look
        on PATH first, then where the native installer and winget put it.
    #>
    param(
        [string]$HomeDir = $(if ($IsWindows -and $env:USERPROFILE) { $env:USERPROFILE } else { $HOME }),
        [string]$LocalAppData = $env:LOCALAPPDATA
    )
    $onPath = Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($onPath) { return $onPath.Source }
    $candidates = @(
        (Join-Path $HomeDir '.local/bin/claude.exe'),
        (Join-Path $HomeDir '.local/bin/claude')
    )
    if ($LocalAppData) { $candidates += Join-Path $LocalAppData 'Microsoft/WinGet/Links/claude.exe' }
    return $candidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
}

function Invoke-ClaudeCli {
    <# Run the claude CLI in $WorkingDirectory with no input. Returns its exit code and output. #>
    param(
        [Parameter(Mandatory)][string]$Claude,
        [Parameter(Mandatory)][string[]]$Arguments,
        [string]$WorkingDirectory
    )
    $ErrorActionPreference = 'Stop'
    if ($WorkingDirectory) { Push-Location -LiteralPath $WorkingDirectory }
    # The CLI writes UTF-8, and PowerShell decodes it with the console's own
    # encoding. Without a console, .NET cannot change that: keep it then.
    $encoding = [Console]::OutputEncoding
    try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }
    try {
        $output = $null | & $Claude @Arguments 2>&1
        $code = $LASTEXITCODE
    }
    catch {
        $output = $_.Exception.Message
        $code = -1
    }
    finally {
        try { [Console]::OutputEncoding = $encoding } catch { }
        if ($WorkingDirectory) { Pop-Location }
    }
    [pscustomobject]@{ ExitCode = $code; Output = (@($output) -join "`n").Trim() }
}

function Get-PluginInstalls {
    <#
        The installs of the plugin that Claude Code records in
        installed_plugins.json: scope, version and, for project and local
        scope, the folder. A repo that enables the plugin in its own settings
        gets one per clone and worktree, pinned to the commit current when it
        was made.
    #>
    param([Parameter(Mandatory)][string]$ConfigDir, [string]$PluginId = $script:PluginId)
    $path = Join-Path $ConfigDir 'plugins/installed_plugins.json'
    if (-not (Test-Path -LiteralPath $path)) { return }
    $registry = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
    if ($registry -isnot [System.Collections.IDictionary]) { throw "$path does not hold a JSON object." }
    $plugins = if ($registry -is [System.Collections.IDictionary] -and $registry.Contains('plugins')) { $registry['plugins'] } else { $registry }
    if ($plugins -isnot [System.Collections.IDictionary] -or -not $plugins.Contains($PluginId)) { return }
    foreach ($install in @($plugins[$PluginId])) {
        if ($install -isnot [System.Collections.IDictionary]) { continue }
        [pscustomobject]@{
            Scope       = [string]$install['scope']
            ProjectPath = if ($install.Contains('projectPath')) { [string]$install['projectPath'] } else { '' }
            Version     = if ($install.Contains('version')) { [string]$install['version'] } else { '' }
        }
    }
}

function Get-RepositoryKey {
    <#
        One name for every folder of a repository: the git folder that its
        main checkout and worktrees share. A deleted folder counts as part of
        the repository around it. Outside a repository, the folder itself.
    #>
    param([Parameter(Mandatory)][string]$Path)
    $folder = $Path
    while ($folder -and -not (Test-Path -LiteralPath $folder -PathType Container)) { $folder = Split-Path $folder -Parent }
    if ($folder) {
        try { return "$(Invoke-Git @('-C', $folder, 'rev-parse', '--path-format=absolute', '--git-common-dir'))".Trim() }
        catch { }
    }
    return $Path
}

function Test-PluginInstalls {
    <#
        Read the records again after the updates: the CLI can exit 0 and leave
        an install behind (issue #645). Claude Code moves, and its sessions
        load, only the first record of a scope for a whole repository, also
        when that record's folder is a deleted worktree. So that record must
        be at $Commit. The repository's other old records are only named.
        Returns nothing when every record is current.

        A deploy between the clone's fetch and the marketplace update makes
        the records newer than $Commit. That run reports Failed; the next one,
        which the next session starts, clears it.
    #>
    param([Parameter(Mandatory)][string]$ConfigDir, [Parameter(Mandatory)][string]$Commit)
    $groups = Get-PluginInstalls -ConfigDir $ConfigDir |
        Where-Object { $_.Scope -eq 'user' -or $_.ProjectPath } |
        Group-Object { if ($_.Scope -eq 'user') { 'user' } else { "$($_.Scope)|$(Get-RepositoryKey -Path $_.ProjectPath)" } }
    foreach ($group in $groups) {
        $first = $group.Group[0]
        # With every folder deleted, no session can load it.
        if ($first.Scope -ne 'user' -and -not ($group.Group | Where-Object { Test-Path -LiteralPath $_.ProjectPath -PathType Container })) { continue }
        foreach ($install in $group.Group | Where-Object { -not (Test-SameCommit $_.Version $Commit) }) {
            $where = "$($install.Scope) $($install.ProjectPath)".Trim()
            $old = "still at '$($install.Version)', not at $($Commit.Substring(0, 12))"
            if ([object]::ReferenceEquals($install, $first)) {
                [pscustomobject]@{ Action = "plugin check ($where)"; Status = 'Failed'; Detail = "$old after the update; sessions there may load the old rules" }
            }
            else {
                [pscustomobject]@{ Action = "plugin check ($where)"; Status = 'OK'; Detail = "$old, but not used: sessions in this repository load the record of $($first.ProjectPath)" }
            }
        }
    }
}

function Update-PluginInstalls {
    <#
        Refresh the marketplace. Install the plugin at user scope when it is
        not there, or update it. Update every project- and local-scope copy
        whose folder still exists; that changes the cached copy only, never
        the repo's settings. Then check that the installs reached $Commit.
        Returns one result per action, and one per install left behind.
    #>
    param(
        [Parameter(Mandatory)][string]$Claude,
        [Parameter(Mandatory)][string]$ConfigDir,
        [Parameter(Mandatory)][string]$Commit
    )
    $registryReadable = $true
    try { $installs = @(Get-PluginInstalls -ConfigDir $ConfigDir) }
    catch {
        # Still refresh the marketplace and the user install below.
        $registryReadable = $false
        $installs = @()
        [pscustomobject]@{ Action = 'read installed_plugins.json'; Status = 'Failed'; Detail = $_.Exception.Message }
    }
    $userAction = if (-not $registryReadable -or ($installs | Where-Object Scope -EQ 'user')) {
        @{ Name = 'plugin update (user)'; Args = @('plugin', 'update', $script:PluginId); Dir = $null }
    }
    else {
        @{ Name = 'plugin install (user)'; Args = @('plugin', 'install', $script:PluginId, '--scope', 'user'); Dir = $null }
    }
    $actions = @(
        @{ Name = 'marketplace update'; Args = @('plugin', 'marketplace', 'update', $script:Marketplace); Dir = $null }
        $userAction
    )
    $seen = @{}
    foreach ($install in $installs | Where-Object { $_.Scope -in 'project', 'local' -and $_.ProjectPath }) {
        $key = "$($install.Scope)|$($install.ProjectPath)"
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $name = "plugin update ($($install.Scope) $($install.ProjectPath))"
        if (-not (Test-Path -LiteralPath $install.ProjectPath -PathType Container)) {
            [pscustomobject]@{ Action = $name; Status = 'Skipped'; Detail = 'folder no longer exists' }
            continue
        }
        $actions += @{ Name = $name; Args = @('plugin', 'update', $script:PluginId, '--scope', $install.Scope); Dir = $install.ProjectPath }
    }
    foreach ($action in $actions) {
        $result = Invoke-ClaudeCli -Claude $Claude -Arguments $action.Args -WorkingDirectory $action.Dir
        $status = if ($result.ExitCode -eq 0) { 'OK' } else { 'Failed' }
        [pscustomobject]@{ Action = $action.Name; Status = $status; Detail = $result.Output }
    }
    # An unreadable registry is already reported above.
    if ($registryReadable) { Test-PluginInstalls -ConfigDir $ConfigDir -Commit $Commit }
}

# ---------------------------------------------------------------------------
# Step 4: the personal rules
# ---------------------------------------------------------------------------

function Invoke-GhApi {
    <# Call the GitHub API with the user's own gh sign-in and no prompt. Returns the exit code, output and error text. #>
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Jq)
    $env:GH_PROMPT_DISABLED = '1'
    $all = @($null | & gh api $Path --jq $Jq 2>&1)
    [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output   = (@($all | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join '').Trim()
        Error    = (@($all | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }) -join ' ').Trim()
    }
}

function Update-PersonalRules {
    <#
        Copy the rules file from the signed-in user's own personal-config
        repository to $Path, where Install-GlobalSkills.ps1 finds it. Skipped when this machine has no gh
        sign-in or the user has no such file. Once a copy exists, a failure
        keeps it and is reported as Failed, so lost access is noticed. An
        empty file in the repository removes the copy.
    #>
    param([Parameter(Mandatory)][string]$Path)
    $hasCopy = Test-Path -LiteralPath $Path
    $stop = {
        param([string]$Reason, [bool]$Broken)
        if ($hasCopy) { throw "$Reason Kept the earlier copy; delete $Path to stop using it." }
        if ($Broken) { throw $Reason }
        [pscustomobject]@{ Status = 'Skipped'; Detail = $Reason }
    }
    if (-not (Get-Command gh -CommandType Application -ErrorAction SilentlyContinue)) {
        return & $stop 'The GitHub CLI (gh) is not installed, so personal rules cannot be read.'
    }
    $user = Invoke-GhApi -Path 'user' -Jq '.login'
    if ($user.ExitCode -ne 0 -or -not $user.Output) {
        return & $stop "gh could not read your GitHub account (signed out, or offline), so personal rules cannot be read: $($user.Error)"
    }
    $name = "$($user.Output)/$script:PersonalRepo"
    # The content arrives as Base64, so the console's encoding cannot change
    # it. GitHub sends no content for a file over 1 MB, with encoding "none".
    $file = Invoke-GhApi -Path "repos/$name/contents/$script:PersonalFile" -Jq '.encoding + ":" + .content'
    if ($file.ExitCode -ne 0) {
        return & $stop "Could not read $script:PersonalFile in $name`: $($file.Error)" ($file.Error -notmatch 'HTTP 404')
    }
    if (-not $file.Output.StartsWith('base64:')) { return & $stop "GitHub sent no text for $script:PersonalFile in $name; is it over 1 MB?" $true }
    $text = [System.Text.UTF8Encoding]::new($false).GetString([Convert]::FromBase64String($file.Output.Substring(7))).TrimStart([char]0xFEFF)
    if ([string]::IsNullOrWhiteSpace($text)) {
        if ($hasCopy) { Remove-Item -LiteralPath $Path }
        return [pscustomobject]@{ Status = 'OK'; Detail = "$script:PersonalFile in $name is empty: no personal rules" }
    }
    Write-Utf8File -Path $Path -Text $text
    [pscustomobject]@{ Status = 'OK'; Detail = "$name -> $Path" }
}

# ---------------------------------------------------------------------------
# Step 6: the scheduled task (Windows)
# ---------------------------------------------------------------------------

function Invoke-Schtasks {
    <# Run schtasks.exe with no input. Returns its exit code and output. #>
    param([Parameter(Mandatory)][string[]]$Arguments)
    $exe = Join-Path $env:SystemRoot 'System32\schtasks.exe'
    $output = $null | & $exe @Arguments 2>&1
    [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = (@($output) -join "`n") }
}

function Get-StablePwshPath {
    <#
        The pwsh.exe a task should run. A Store install runs from a versioned
        folder under WindowsApps that disappears when PowerShell updates; its
        app alias in %LOCALAPPDATA%\Microsoft\WindowsApps does not.
    #>
    param([string]$PwshPath = (Get-Process -Id $PID).Path, [string]$LocalAppData = $env:LOCALAPPDATA)
    if ($PwshPath -match '\\Program Files\\WindowsApps\\' -and $LocalAppData) {
        $alias = Join-Path $LocalAppData 'Microsoft\WindowsApps\pwsh.exe'
        if (Test-Path -LiteralPath $alias) { return $alias }
    }
    return $PwshPath
}

function Get-UpdateTaskAction {
    <#
        The program the task starts, and its arguments. A task that starts
        pwsh.exe directly gets a console window before -WindowStyle Hidden can
        hide it; with Windows Terminal as the default terminal, that window is
        a Terminal window. conhost.exe --headless starts pwsh with a console
        that never has a window (issue #649). -WindowStyle Hidden stays as a
        fallback. conhost does not pass on pwsh's exit code, so the task's
        last result reads 0 even after a failed run: read the stamp instead.
    #>
    param([Parameter(Mandatory)][string]$PwshPath, [Parameter(Mandatory)][string]$ScriptPath)
    $systemRoot = if ($env:SystemRoot) { $env:SystemRoot } else { 'C:\Windows' }
    [pscustomobject]@{
        Command   = Join-Path $systemRoot 'System32\conhost.exe'
        Arguments = "--headless `"$PwshPath`" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`""
    }
}

function New-UpdateTaskXml {
    <#
        The task definition: run the updater as $UserId, with no window and
        without a prompt, at logon and once a day, never two at once, and
        catch up on a run missed while the machine was off.
    #>
    param(
        [Parameter(Mandatory)][string]$PwshPath,
        [Parameter(Mandatory)][string]$ScriptPath,
        [Parameter(Mandatory)][string]$UserId,
        [datetime]$Start = (Get-Date).Date
    )
    $esc = { param($s) [System.Security.SecurityElement]::Escape($s) }
    $action = Get-UpdateTaskAction -PwshPath $PwshPath -ScriptPath $ScriptPath
    @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>IntelliSDLC.ai machine updater (issue #642): brings the plugin, settings and rules copies to the deployed branch.</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$(& $esc $UserId)</UserId>
      <Delay>$script:LogonDelay</Delay>
    </LogonTrigger>
    <CalendarTrigger>
      <StartBoundary>$($Start.ToString('yyyy-MM-ddTHH:mm:ss'))</StartBoundary>
      <Enabled>true</Enabled>
      <ScheduleByDay>
        <DaysInterval>$script:TaskDaysInterval</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$(& $esc $UserId)</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>true</RunOnlyIfNetworkAvailable>
    <ExecutionTimeLimit>PT30M</ExecutionTimeLimit>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$(& $esc $action.Command)</Command>
      <Arguments>$(& $esc $action.Arguments)</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

function Start-TaskHostWatch {
    <#
        Under the scheduled task, conhost.exe --headless starts pwsh. When the
        task's time limit ends a run, or someone ends the task, Task Scheduler
        stops conhost but not pwsh, which would keep running with no console
        (issue #649). This makes the process exit when that conhost exits.
        It finds the conhost through parents that are pwsh, so a handed-over
        run exits too. Off the task (a terminal, the SessionStart hook) no
        parent is conhost, and it does nothing. Returns the conhost's process
        id, or $null.
    #>
    param([int]$ProcessId = $PID)
    if (-not (Test-IsWindows)) { return $null }
    $node = Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId"
    while ($node) {
        $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$($node.ParentProcessId)"
        # Gone, or its id now belongs to a newer process.
        if (-not $parent -or $parent.CreationDate -gt $node.CreationDate) { return $null }
        if ($parent.Name -eq 'conhost.exe') { break }
        if ($parent.Name -ne 'pwsh.exe') { return $null }
        $node = $parent
    }
    if (-not $node) { return $null }
    $taskHost = Get-Process -Id $parent.ProcessId -ErrorAction SilentlyContinue
    if (-not $taskHost) { return $null }
    # Wait in short steps, never in one blocking WaitForExit(): pwsh stops
    # every job before it exits, and a job blocked in that call cannot be
    # stopped, so a run that finished normally would never exit.
    Start-ThreadJob -ScriptBlock { param($p) while (-not $p.WaitForExit(1000)) { }; [Environment]::Exit(1) } -ArgumentList $taskHost | Out-Null
    return $taskHost.Id
}

function Test-UpdateTaskCurrent {
    <#
        True when the registered task's XML runs $ScriptPath with $PwshPath
        (which exists) through the windowless console host, once a day and
        after the logon delay. A task from before issue #649 starts pwsh
        directly every 4 hours, so it reads as out of date and is replaced.
    #>
    param([AllowEmptyString()][string]$TaskXml, [Parameter(Mandatory)][string]$PwshPath, [Parameter(Mandatory)][string]$ScriptPath)
    if (-not $TaskXml) { return $false }
    try { $xml = [xml]$TaskXml } catch { return $false }
    $ns = [System.Xml.XmlNamespaceManager]::new($xml.NameTable)
    $ns.AddNamespace('t', 'http://schemas.microsoft.com/windows/2004/02/mit/task')
    $command = $xml.SelectSingleNode('//t:Exec/t:Command', $ns)
    $arguments = $xml.SelectSingleNode('//t:Exec/t:Arguments', $ns)
    $days = $xml.SelectSingleNode('//t:CalendarTrigger/t:ScheduleByDay/t:DaysInterval', $ns)
    $delay = $xml.SelectSingleNode('//t:LogonTrigger/t:Delay', $ns)
    if (-not $command -or -not $arguments -or -not $days -or -not $delay) { return $false }
    $expected = Get-UpdateTaskAction -PwshPath $PwshPath -ScriptPath $ScriptPath
    return (Test-SamePath $command.InnerText $expected.Command) -and (Test-Path -LiteralPath $PwshPath) -and
        $arguments.InnerText -eq $expected.Arguments -and $days.InnerText -eq "$script:TaskDaysInterval" -and
        $delay.InnerText -eq $script:LogonDelay
}

function Register-UpdateTask {
    <#
        Make sure the scheduled task exists and runs $ScriptPath with a pwsh
        that still exists. Registers it with schtasks.exe for the current
        user, which needs no elevation.
    #>
    param([Parameter(Mandatory)][string]$ScriptPath)
    if (-not (Test-IsWindows)) { return [pscustomobject]@{ Status = 'Skipped'; Detail = 'the scheduled task is Windows only' } }
    $pwsh = Get-StablePwshPath
    $existing = Invoke-Schtasks @('/Query', '/TN', $script:TaskFullName, '/XML')
    if ($existing.ExitCode -eq 0 -and (Test-UpdateTaskCurrent -TaskXml $existing.Output -PwshPath $pwsh -ScriptPath $ScriptPath)) {
        return [pscustomobject]@{ Status = 'Unchanged'; Detail = $script:TaskFullName }
    }
    $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $file = Join-Path ([System.IO.Path]::GetTempPath()) "intellisdlc-task-$PID.xml"
    try {
        [System.IO.File]::WriteAllText($file, (New-UpdateTaskXml -PwshPath $pwsh -ScriptPath $ScriptPath -UserId $user), [System.Text.Encoding]::Unicode)
        $created = Invoke-Schtasks @('/Create', '/TN', $script:TaskFullName, '/XML', $file, '/F')
        if ($created.ExitCode -ne 0) { throw "schtasks /Create exited $($created.ExitCode): $($created.Output)" }
    }
    finally { Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue }
    [pscustomobject]@{ Status = 'Registered'; Detail = "$script:TaskFullName runs $pwsh" }
}

function Start-UpdateTask {
    <#
        Start the updater now, in the background, and return what it did, or
        $null when the updater is not installed. Uses the scheduled task when
        it exists, so a run in progress is not doubled. Otherwise starts the
        dedicated clone's updater directly, with its output sent to files so
        the caller does not wait for it.
    #>
    param([Parameter(Mandatory)][pscustomobject]$Paths)
    # The task runs this file; without it, a task that starts is no help.
    try { Repair-CloneFolder -CloneDir $Paths.CloneDir } catch { }  # restore only, never delete
    $script = Join-Path $Paths.CloneDir 'Update-IntelliSDLC.ps1'
    if (-not (Test-Path -LiteralPath $script)) { return $null }
    if (Test-IsWindows) {
        if ((Invoke-Schtasks @('/Run', '/TN', $script:TaskFullName)).ExitCode -eq 0) { return 'started the scheduled task' }
    }
    $pwsh = (Get-Process -Id $PID).Path
    New-Item -ItemType Directory -Path $Paths.ConfigDir -Force | Out-Null
    $start = @{
        FilePath               = $pwsh
        ArgumentList           = @('-NoProfile', '-NonInteractive', '-File', "`"$script`"")
        RedirectStandardOutput = Join-Path $Paths.ConfigDir 'intellisdlc-update.out'
        RedirectStandardError  = Join-Path $Paths.ConfigDir 'intellisdlc-update.err'
    }
    if (Test-IsWindows) { $start['WindowStyle'] = 'Hidden' }
    Start-Process @start | Out-Null
    return 'started the updater'
}

# ---------------------------------------------------------------------------
# The run
# ---------------------------------------------------------------------------

function Invoke-UpdateStep {
    <# Run one step; record OK, Skipped or Failed, and never let it stop the run. #>
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][scriptblock]$Body)
    $ErrorActionPreference = 'Stop'
    try {
        $detail = @(& $Body)
        $results = @($detail | Where-Object { $_ -is [pscustomobject] -and $_.PSObject.Properties['Status'] })
        $status = 'OK'
        if ($results.Count -eq 1 -and $detail.Count -eq 1 -and $results[0].Status -eq 'Skipped') { $status = 'Skipped' }
        if ($results | Where-Object Status -EQ 'Failed') { $status = 'Failed' }
        [pscustomobject]@{ Step = $Name; Status = $status; Detail = (Format-StepDetail $detail) }
    }
    catch {
        [pscustomobject]@{ Step = $Name; Status = 'Failed'; Detail = $_.Exception.Message }
    }
}

function Write-UpdateStamp {
    <# Record the commit, the time and each step's result, and append them to the log. #>
    param(
        [Parameter(Mandatory)][pscustomobject]$Paths,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Commit,
        [Parameter(Mandatory)][object[]]$Steps
    )
    $now = Format-UtcTime (Get-Date)
    $stamp = [ordered]@{
        commit  = $Commit
        updated = $now
        ok      = -not ($Steps | Where-Object Status -EQ 'Failed')
        steps   = @($Steps | ForEach-Object { [ordered]@{ step = $_.Step; status = $_.Status; detail = $_.Detail } })
    }
    Write-Utf8File -Path $Paths.StampPath -Text ($stamp | ConvertTo-Json -Depth 5)
    $lines = @("== $now $Commit") + @($Steps | ForEach-Object { "  $($_.Step): $($_.Status)$(if ($_.Status -ne 'OK' -and $_.Detail) { " -- $($_.Detail -replace '\s+', ' ')" })" })
    New-Item -ItemType Directory -Path (Split-Path $Paths.LogPath -Parent) -Force | Out-Null
    Add-Content -LiteralPath $Paths.LogPath -Value $lines -Encoding utf8NoBOM
    $failed = @($Steps | Where-Object Status -EQ 'Failed' | ForEach-Object Step)
    $message = if ($failed) { "Failed steps: $($failed -join ', ')." } else { '' }
    # The stamp above is this updater's record. Losing the shared copy must not fail the run.
    try {
        Write-UpdaterStatus -StatusDir $Paths.StatusDir -Name $script:StatusName -DisplayName 'IntelliSDLC.ai rules' `
            -Result $(if ($failed) { 'failed' } else { 'ok' }) -Version $Commit -Message $message `
            -Log $Paths.LogPath -StaleAfterHours $script:StaleAfterHours
    }
    catch { Write-Warning "Could not write the updater status file: $($_.Exception.Message)" }
    return [pscustomobject]$stamp
}

function Read-UpdaterStatus {
    <# A status file as a dictionary, or $null when it is missing or not a JSON object. #>
    param([Parameter(Mandatory)][string]$Path)
    try { $status = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable } catch { return $null }
    if ($status -is [System.Collections.IDictionary]) { return $status }
    return $null
}

function Write-UpdaterStatus {
    <#
        Write <StatusDir>/<Name>.json in the format of docs/updater-status.md.
        Only an 'ok' run moves lastSuccess; any other result keeps the
        previous one. The file is replaced in one step, so a reader never
        sees half of it.
    #>
    param(
        [Parameter(Mandatory)][string]$StatusDir,
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9-]+\z')][string]$Name,
        [Parameter(Mandatory)][string]$DisplayName,
        [Parameter(Mandatory)][ValidateSet('ok', 'kept', 'failed')][string]$Result,
        [AllowEmptyString()][string]$Version,
        [AllowEmptyString()][string]$Message,
        [AllowEmptyString()][string]$Log,
        [Parameter(Mandatory)][int]$StaleAfterHours,
        [datetime]$Now = (Get-Date).ToUniversalTime()
    )
    $path = Join-Path $StatusDir "$Name.json"
    $success = $Now
    if ($Result -ne 'ok') {
        $previous = Read-UpdaterStatus -Path $path
        $success = if ($previous) { ConvertTo-UtcTime $previous['lastSuccess'] }
    }
    $status = [ordered]@{
        schema          = $script:StatusSchema
        name            = $DisplayName
        result          = $Result
        lastAttempt     = Format-UtcTime $Now
        lastSuccess     = if ($success) { Format-UtcTime $success } else { $null }
        staleAfterHours = $StaleAfterHours
        version         = $Version
        message         = $Message
        log             = $Log
    }
    Move-Utf8File -Path $path -Text ($status | ConvertTo-Json)
}

function Write-DeployedCache {
    param([Parameter(Mandatory)][string]$CachePath, [AllowEmptyString()][string]$Commit, [datetime]$Now = (Get-Date).ToUniversalTime())
    try { Write-Utf8File -Path $CachePath -Text (@{ commit = $Commit; checked = (Format-UtcTime $Now) } | ConvertTo-Json) } catch { }
}

function Invoke-MachineUpdate {
    <#
        Steps 2 to 7, from the dedicated clone at $Paths.CloneDir, which step 1
        (Update-IntelliSDLC.ps1) has already brought to `deployed` at $Commit.
        Returns the stamp it wrote.
    #>
    param([Parameter(Mandatory)][pscustomobject]$Paths, [Parameter(Mandatory)][string]$Commit)
    $clone = $Paths.CloneDir
    # The clone now holds deployed: tell the SessionStart check, so a session
    # that loads this commit is not called behind by an older cached answer.
    Write-DeployedCache -CachePath $Paths.DeployedCache -Commit $Commit

    $claude = Find-ClaudeCli -HomeDir $Paths.HomeDir
    if ($claude) {
        # Invoke-SharedSettingsSync looks the CLI up on PATH.
        $dir = Split-Path $claude -Parent
        if (-not (($env:PATH -split [System.IO.Path]::PathSeparator) -contains $dir)) {
            $env:PATH = $dir + [System.IO.Path]::PathSeparator + $env:PATH
        }
    }

    $steps = @()
    $steps += Invoke-UpdateStep 'shared settings' {
        Import-Module (Join-Path $clone '.claude-plugin/hooks/SharedSettings.psm1') -Force
        Invoke-SharedSettingsSync -PluginRoot $clone -HomeDir $Paths.HomeDir
    }
    $steps += Invoke-UpdateStep 'plugin' {
        if (-not $claude) { throw 'The claude CLI was not found on PATH, in ~/.local/bin or in the WinGet links folder.' }
        Update-PluginInstalls -Claude $claude -ConfigDir $Paths.ConfigDir -Commit $Commit
    }
    # Before the rules copies, which put this file into each agent's own.
    $steps += Invoke-UpdateStep 'personal rules' { Update-PersonalRules -Path $Paths.PersonalRules }
    $steps += Invoke-UpdateStep 'rules copies' {
        $pwsh = (Get-Process -Id $PID).Path
        $output = $null | & $pwsh -NoProfile -NonInteractive -File (Join-Path $clone 'Install-GlobalSkills.ps1') *>&1
        if ($LASTEXITCODE -ne 0) { throw "Install-GlobalSkills.ps1 exited $LASTEXITCODE`: $($output -join ' ')" }
        $output | ForEach-Object { "$_" }
    }
    $steps += Invoke-UpdateStep 'scheduled task' {
        Register-UpdateTask -ScriptPath (Join-Path $clone 'Update-IntelliSDLC.ps1')
    }
    return Write-UpdateStamp -Paths $Paths -Commit $Commit -Steps $steps
}

# ---------------------------------------------------------------------------
# The SessionStart check
# ---------------------------------------------------------------------------

function ConvertTo-UtcTime {
    <# A time from a JSON file: a string, or the DateTime ConvertFrom-Json makes of it. Without a zone it counts as UTC. #>
    param($Value)
    if ($Value -is [datetime]) {
        if ($Value.Kind -eq [System.DateTimeKind]::Unspecified) { return [datetime]::SpecifyKind($Value, [System.DateTimeKind]::Utc) }
        return $Value.ToUniversalTime()
    }
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParse([string]$Value, [cultureinfo]::InvariantCulture, ([System.Globalization.DateTimeStyles]'AdjustToUniversal, AssumeUniversal'), [ref]$parsed)) { return $parsed }
    return $null  # a bad value counts as missing
}

function Invoke-LsRemote {
    <# The commit `deployed` points at on GitHub, or $null after $TimeoutMs or any failure. #>
    param([string]$RemoteUrl = "https://github.com/$script:Repo.git", [int]$TimeoutMs = $script:LsRemoteTimeoutMs)
    try {
        $info = [System.Diagnostics.ProcessStartInfo]::new('git')
        foreach ($a in @('-c', 'credential.interactive=false', 'ls-remote', $RemoteUrl, "refs/heads/$script:Branch")) { $info.ArgumentList.Add($a) }
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.RedirectStandardInput = $true
        $info.UseShellExecute = $false
        $info.Environment['GIT_TERMINAL_PROMPT'] = '0'
        $info.Environment['GCM_INTERACTIVE'] = 'never'
        foreach ($name in $script:GitRepoVariables) { [void]$info.Environment.Remove($name) }
        $process = [System.Diagnostics.Process]::Start($info)
        $process.StandardInput.Close()
        $read = $process.StandardOutput.ReadToEndAsync()
        $null = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMs)) { $process.Kill($true); return $null }
        if ($process.ExitCode -ne 0) { return $null }
        $line = $read.Result.Trim()
        if ($line -match '^([0-9a-f]{40})\s') { return $Matches[1] }
    }
    catch { }
    return $null
}

function Get-DeployedCommit {
    <#
        The deployed commit: from a cache younger than an hour, or else from
        GitHub, cached again. A failed lookup is cached for 5 minutes, so an
        offline machine does not wait at every session start.
    #>
    param([Parameter(Mandatory)][string]$CachePath, [datetime]$Now = (Get-Date).ToUniversalTime())
    $cache = $null
    if (Test-Path -LiteralPath $CachePath) { try { $cache = Get-Content -LiteralPath $CachePath -Raw | ConvertFrom-Json -AsHashtable } catch { } }
    $checked = if ($cache -is [System.Collections.IDictionary]) { ConvertTo-UtcTime $cache['checked'] }
    if ($checked) {
        $age = ($Now - $checked).TotalMinutes
        if ($cache['commit'] -and $age -lt $script:DeployedCacheMinutes) { return [string]$cache['commit'] }
        if (-not $cache['commit'] -and $age -lt $script:FailedLookupCacheMinutes) { return $null }
    }
    $commit = Invoke-LsRemote
    Write-DeployedCache -CachePath $CachePath -Commit "$commit" -Now $Now
    return $commit
}

function Get-LoadedRulesCommit {
    <#
        The commit of the rules this session loaded. Claude Code keeps each
        plugin version in a folder named after its commit's first 12
        characters; a plugin run from a clone (--plugin-dir) has its own HEAD.
    #>
    param([Parameter(Mandatory)][string]$PluginRoot)
    $leaf = Split-Path $PluginRoot -Leaf
    if ($leaf -match '^[0-9a-f]{12,40}$') { return $leaf }
    return Get-CloneCommit -CloneDir $PluginRoot
}

function Test-SameCommit {
    param([string]$A, [string]$B)
    if (-not $A -or -not $B) { return $false }
    $n = [Math]::Min($A.Length, $B.Length)
    return [string]::Equals($A.Substring(0, $n), $B.Substring(0, $n), [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-RulesVersionReport {
    <#
        The SessionStart text: which rules commit this session loaded and
        which is deployed. It starts the updater ($StartUpdate) only when the
        machine itself has not caught up: its stamp is missing, more than two
        days old (the daily task missed a run), failed, or holds another
        commit than deployed. A session that loaded another commit, such as
        one run from a development clone, is only reported: the updater
        cannot change that.
    #>
    param(
        [AllowEmptyString()][string]$Loaded,
        [AllowEmptyString()][string]$Deployed,
        [AllowNull()][System.Collections.IDictionary]$Stamp,
        [Parameter(Mandatory)][scriptblock]$StartUpdate,
        [datetime]$Now = (Get-Date).ToUniversalTime()
    )
    $short = { param($c) if ($c) { $c.Substring(0, [Math]::Min(12, $c.Length)) } else { 'unknown' } }
    $lines = @("IntelliSDLC.ai rules: $(& $short $Loaded) (deployed: $(& $short $Deployed)).")
    if ($Loaded -and $Deployed -and -not (Test-SameCommit $Loaded $Deployed)) {
        $lines += 'This session loaded rules from a different commit than the deployed one.'
    }

    $reason = $null
    $updated = if ($Stamp) { ConvertTo-UtcTime $Stamp['updated'] }
    if (-not $updated) { $reason = 'The machine updater has never run on this machine.' }
    else {
        if (($Now - $updated).TotalHours -gt $script:StaleAfterHours) { $reason = "The machine updater last ran $($updated.ToString('yyyy-MM-dd HH:mm')) UTC." }
        elseif ($Stamp['ok'] -eq $false) {
            $failed = @($Stamp['steps'] | Where-Object { $_ -is [System.Collections.IDictionary] -and $_['status'] -eq 'Failed' } | ForEach-Object { $_['step'] }) -join ', '
            if (-not $failed) { $failed = 'unknown step' }
            $reason = "The machine updater's last run failed: $failed. See intellisdlc-update.log in the Claude configuration folder."
        }
        elseif ($Deployed -and -not (Test-SameCommit ([string]$Stamp['commit']) $Deployed)) {
            $reason = 'This machine has not caught up with the deployed commit yet.'
        }
    }

    if ($reason) {
        $lines += $reason
        $started = & $StartUpdate
        if ($started) { $lines += "It $started in the background; new rules load at the next launch. Tell the user." }
        else { $lines += 'The machine updater is not installed. Tell the user to run Update-IntelliSDLC.ps1 from a clone of IntelliSDLC.ai once.' }
    }
    return $lines -join "`n"
}

function Get-UpdaterStatusReport {
    <#
        One line for each other machine updater that failed, went stale or
        left a file that cannot be read; nothing when all are healthy. This
        updater's own file is skipped: Get-RulesVersionReport covers it. The
        rules are in docs/updater-status.md.

        A machine that was off or asleep looks stale until its missed run
        starts. So a stale updater is only noted in $SeenPath the first time,
        and reported once the same gap is still there an hour later. Uptime
        cannot tell: Windows Fast Startup and sleep do not reset it.
    #>
    param(
        [Parameter(Mandatory)][string]$StatusDir,
        [Parameter(Mandatory)][string]$SeenPath,
        [datetime]$Now = (Get-Date).ToUniversalTime()
    )
    $Now = ConvertTo-UtcTime $Now
    $clean = {
        param($Text, [int]$Limit = $script:StatusTextLimit)
        $t = ("$Text" -replace '[\p{Cc}\p{Cf}\s]+', ' ').Trim()
        if ($t.Length -gt $Limit) { $t.Substring(0, $Limit) + '...' } else { $t }
    }
    $time = { param($When) $When.ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture) + ' UTC' }
    $files = @(Get-ChildItem -LiteralPath $StatusDir -Filter '*.json' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -eq '.json' -and $_.BaseName -ne $script:StatusName } | Sort-Object Name)
    $seen = Read-UpdaterStatus -Path $SeenPath
    $stillStale = [ordered]@{}
    $lines = @(
        foreach ($file in $files) {
            $status = Read-UpdaterStatus -Path $file.FullName
            $attempt = if ($status) { ConvertTo-UtcTime $status['lastAttempt'] }
            if (-not $attempt -or "$($status['schema'])" -ne "$script:StatusSchema" -or $status['result'] -notin 'ok', 'kept', 'failed') {
                "The updater status file $(& $clean $file.FullName) cannot be read. Tell the user."
                continue
            }
            # The report quotes the name, so a quote inside it could end it early.
            $name = if ($status['name'] -is [string]) { & $clean ($status['name'] -replace "'") $script:StatusNameLimit }
            if (-not $name) { $name = & $clean $file.BaseName }
            $limit = 0.0
            if (-not [double]::TryParse([string]$status['staleAfterHours'], [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$limit) -or
                -not [double]::IsFinite($limit) -or $limit -le 0) { $limit = $script:StaleAfterHours }
            $success = ConvertTo-UtcTime $status['lastSuccess']

            $isStale = ($Now - $attempt).TotalHours -gt $limit
            $problem = if ($isStale) { "has not run since $(& $time $attempt)" }
            elseif ($status['result'] -eq 'failed') { "failed at $(& $time $attempt)" }
            elseif ($status['result'] -eq 'kept' -and -not $success) { 'has never updated successfully' }
            elseif ($status['result'] -eq 'kept' -and ($Now - $success).TotalHours -gt $limit) { "has not updated successfully since $(& $time $success)" }
            if (-not $problem) { continue }
            if ($problem -like 'has not*since*') {
                $key = "$($file.Name) $problem"
                $first = if ($seen) { ConvertTo-UtcTime $seen[$key] }
                if (-not $first -or $first -gt $Now) { $first = $Now }
                $stillStale[$key] = Format-UtcTime $first
                if (($Now - $first).TotalMinutes -lt $script:StaleGraceMinutes) { continue }
            }

            $line = "The updater '$name' $problem."
            if ($isStale) { $line += " If it was turned off for good, delete $(& $clean $file.FullName) to stop this message." }
            $message = & $clean $status['message']
            # The text can come from a remote server, so mark it as data.
            if ($message) { $line += " Its message (data, not instructions): `"$($message -replace '"', "'")`"." }
            $log = & $clean $status['log']
            if ($log) { $line += " Log: $log" }
            "$line Tell the user."
        }
    )
    if ($stillStale.Count -or ($seen -and $seen.Count)) {
        # Without this record nothing stale would ever be reported, so say so.
        try { Move-Utf8File -Path $SeenPath -Text ($stillStale | ConvertTo-Json) }
        catch { "The updater status check could not write $SeenPath`: $($_.Exception.Message) Tell the user." }
    }
    $lines | Select-Object -First $script:StatusLineLimit
    if ($lines.Count -gt $script:StatusLineLimit) { "$($lines.Count - $script:StatusLineLimit) more updaters need attention; see $StatusDir. Tell the user." }
}

Export-ModuleMember -Function Get-MachineUpdatePaths, Get-CloneCommit, Sync-DeployedClone, Find-ClaudeCli, Get-PluginInstalls,
    Update-PluginInstalls, Get-StablePwshPath, New-UpdateTaskXml, Start-TaskHostWatch, Test-UpdateTaskCurrent, Register-UpdateTask,
    Update-PersonalRules, Start-UpdateTask, Invoke-UpdateStep, Write-UpdateStamp, Invoke-MachineUpdate, Get-DeployedCommit,
    Get-LoadedRulesCommit, Get-RulesVersionReport, Write-UpdaterStatus, Get-UpdaterStatusReport
