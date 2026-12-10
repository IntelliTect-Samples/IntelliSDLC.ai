#Requires -Version 7.3
<#
    The machine updater (issue #642). One script owns this machine's
    IntelliSDLC.ai setup and brings it to the `deployed` branch:

      1. a dedicated clone of `deployed`, which nobody edits
      2. the shared user settings (allow rules, plugin source)
      3. the Claude Code plugin, at user scope and every project scope
      4. the rules copies for Copilot, Codex and Gemini (Install-GlobalSkills.ps1)
      5. the scheduled task that runs this at logon and every 4 hours (Windows)
      6. a stamp: the commit, the time and each step's result

    Nothing here prompts or waits for input. Every step runs even when an
    earlier one fails; the stamp records which failed.

    The plugin's SessionStart hook (Show-RulesVersion.ps1) reads the stamp,
    compares the loaded rules with `deployed`, and starts the task when this
    machine is behind.
#>
Set-StrictMode -Version Latest

$script:Repo = 'IntelliTect-Samples/IntelliSDLC.ai'
$script:Branch = 'deployed'
$script:Marketplace = 'intellisdlc-ai'
$script:PluginId = 'intellisdlc@intellisdlc-ai'
$script:TaskFullName = '\IntelliSDLC\Update'
$script:TaskInterval = 'PT4H'
$script:DeployedCacheMinutes = 60
$script:LsRemoteTimeoutMs = 3000

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------

function Get-MachineUpdatePaths {
    <#
        Where the updater keeps its clone, stamp, log and cache. The clone is
        under LOCALAPPDATA on Windows and ~/.local/share elsewhere. The rest
        sit in Claude Code's user configuration folder.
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
    }
}

function Write-Utf8File {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.UTF8Encoding]::new($false))
}

# ---------------------------------------------------------------------------
# Step 1: the dedicated clone
# ---------------------------------------------------------------------------

function Invoke-Git {
    <# Run git without any prompt. Throws with git's output when it fails. #>
    param([Parameter(Mandatory)][string[]]$Arguments)
    $env:GIT_TERMINAL_PROMPT = '0'
    $output = & git @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' ') exited $LASTEXITCODE`: $($output -join ' ')" }
    return $output
}

function Sync-DeployedClone {
    <#
        Make $CloneDir an exact copy of the `deployed` branch of $RemoteUrl:
        clone it when missing, otherwise fetch and reset hard. The clone is
        the updater's own; local changes in it are discarded. Returns the
        commit it now holds.
    #>
    param(
        [Parameter(Mandatory)][string]$CloneDir,
        [string]$RemoteUrl = "https://github.com/$script:Repo.git",
        [string]$Branch = $script:Branch
    )
    if (-not (Test-Path -LiteralPath (Join-Path $CloneDir '.git'))) {
        New-Item -ItemType Directory -Path (Split-Path $CloneDir -Parent) -Force | Out-Null
        Invoke-Git @('clone', '--quiet', '--branch', $Branch, '--single-branch', $RemoteUrl, $CloneDir) | Out-Null
    }
    else {
        Invoke-Git @('-C', $CloneDir, 'fetch', '--quiet', 'origin', $Branch) | Out-Null
        Invoke-Git @('-C', $CloneDir, 'reset', '--quiet', '--hard', 'FETCH_HEAD') | Out-Null
        Invoke-Git @('-C', $CloneDir, 'clean', '--quiet', '-fd') | Out-Null
    }
    return ((Invoke-Git @('-C', $CloneDir, 'rev-parse', 'HEAD')) | Select-Object -Last 1).Trim()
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
    <# Run the claude CLI in $WorkingDirectory. Returns its exit code and output. #>
    param(
        [Parameter(Mandatory)][string]$Claude,
        [Parameter(Mandatory)][string[]]$Arguments,
        [string]$WorkingDirectory
    )
    $ErrorActionPreference = 'Stop'
    if ($WorkingDirectory) { Push-Location -LiteralPath $WorkingDirectory }
    try {
        $output = & $Claude @Arguments 2>&1
        $code = $LASTEXITCODE
    }
    catch {
        $output = $_.Exception.Message
        $code = -1
    }
    finally { if ($WorkingDirectory) { Pop-Location } }
    [pscustomobject]@{ ExitCode = $code; Output = ($output | Out-String).Trim() }
}

function Get-ProjectPluginInstalls {
    <#
        The project-scope installs of the plugin that Claude Code records in
        installed_plugins.json, each with its project folder. A repo that
        enables the plugin in its own settings gets one per clone and
        worktree, pinned to the commit current when it was made.
    #>
    param([Parameter(Mandatory)][string]$ConfigDir, [string]$PluginId = $script:PluginId)
    $path = Join-Path $ConfigDir 'plugins/installed_plugins.json'
    if (-not (Test-Path -LiteralPath $path)) { return }
    $registry = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
    $plugins = if ($registry -is [System.Collections.IDictionary] -and $registry.Contains('plugins')) { $registry['plugins'] } else { $registry }
    if ($plugins -isnot [System.Collections.IDictionary] -or -not $plugins.Contains($PluginId)) { return }
    foreach ($install in @($plugins[$PluginId])) {
        if ($install -is [System.Collections.IDictionary] -and $install['scope'] -eq 'project' -and $install['projectPath']) {
            [pscustomobject]@{ ProjectPath = [string]$install['projectPath']; Version = [string]$install['version'] }
        }
    }
}

function Update-PluginInstalls {
    <#
        Refresh the marketplace, update the user-scope install, and update
        every project-scope install whose folder still exists. An update in a
        project folder changes the cached copy only, not the repo's settings.
        Returns one result per action.
    #>
    param(
        [Parameter(Mandatory)][string]$Claude,
        [Parameter(Mandatory)][string]$ConfigDir
    )
    $actions = @(
        @{ Name = 'marketplace update'; Args = @('plugin', 'marketplace', 'update', $script:Marketplace); Dir = $null }
        @{ Name = 'plugin update (user)'; Args = @('plugin', 'update', $script:PluginId); Dir = $null }
    )
    $seen = @{}
    foreach ($install in Get-ProjectPluginInstalls -ConfigDir $ConfigDir) {
        if ($seen.ContainsKey($install.ProjectPath)) { continue }
        $seen[$install.ProjectPath] = $true
        if (-not (Test-Path -LiteralPath $install.ProjectPath -PathType Container)) {
            [pscustomobject]@{ Action = "plugin update (project $($install.ProjectPath))"; Status = 'Skipped'; Detail = 'folder no longer exists' }
            continue
        }
        $actions += @{ Name = "plugin update (project $($install.ProjectPath))"; Args = @('plugin', 'update', $script:PluginId, '--scope', 'project'); Dir = $install.ProjectPath }
    }
    foreach ($action in $actions) {
        $result = Invoke-ClaudeCli -Claude $Claude -Arguments $action.Args -WorkingDirectory $action.Dir
        $status = if ($result.ExitCode -eq 0) { 'OK' } else { 'Failed' }
        [pscustomobject]@{ Action = $action.Name; Status = $status; Detail = $result.Output }
    }
}

# ---------------------------------------------------------------------------
# Step 5: the scheduled task (Windows)
# ---------------------------------------------------------------------------

function New-UpdateTaskXml {
    <#
        The task definition: run the updater as $UserId, without a window or
        a prompt, at logon and every 4 hours, never two at once, and catch up
        on a run missed while the machine was off.
    #>
    param(
        [Parameter(Mandatory)][string]$PwshPath,
        [Parameter(Mandatory)][string]$ScriptPath,
        [Parameter(Mandatory)][string]$UserId,
        [datetime]$Start = (Get-Date).Date
    )
    $esc = { param($s) [System.Security.SecurityElement]::Escape($s) }
    $arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`""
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
    </LogonTrigger>
    <TimeTrigger>
      <Repetition>
        <Interval>$script:TaskInterval</Interval>
        <StopAtDurationEnd>false</StopAtDurationEnd>
      </Repetition>
      <StartBoundary>$($Start.ToString('yyyy-MM-ddTHH:mm:ss'))</StartBoundary>
      <Enabled>true</Enabled>
    </TimeTrigger>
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
      <Command>$(& $esc $PwshPath)</Command>
      <Arguments>$(& $esc $arguments)</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

function Register-UpdateTask {
    <#
        Make sure the scheduled task exists and runs $ScriptPath. Registers it
        with schtasks.exe for the current user, which needs no elevation.
        Leaves a task that already runs $ScriptPath every 4 hours alone.
    #>
    param([Parameter(Mandatory)][string]$ScriptPath)
    if (-not $IsWindows) { return [pscustomobject]@{ Status = 'Skipped'; Detail = 'scheduled task is Windows only' } }
    $schtasks = Join-Path $env:SystemRoot 'System32/schtasks.exe'
    $existing = & $schtasks /Query /TN $script:TaskFullName /XML 2>$null
    if ($LASTEXITCODE -eq 0) {
        $text = $existing -join "`n"
        if ($text.Contains($ScriptPath) -and $text.Contains($script:TaskInterval)) {
            return [pscustomobject]@{ Status = 'Unchanged'; Detail = $script:TaskFullName }
        }
    }
    $pwsh = (Get-Process -Id $PID).Path
    $user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $file = Join-Path ([System.IO.Path]::GetTempPath()) "intellisdlc-task-$PID.xml"
    try {
        [System.IO.File]::WriteAllText($file, (New-UpdateTaskXml -PwshPath $pwsh -ScriptPath $ScriptPath -UserId $user), [System.Text.Encoding]::Unicode)
        $output = & $schtasks /Create /TN $script:TaskFullName /XML $file /F 2>&1
        if ($LASTEXITCODE -ne 0) { throw "schtasks /Create exited $LASTEXITCODE`: $($output -join ' ')" }
    }
    finally { Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue }
    [pscustomobject]@{ Status = 'Registered'; Detail = $script:TaskFullName }
}

function Start-UpdateTask {
    <#
        Start the updater now, in the background. Uses the scheduled task when
        it exists, so a run already in progress is not doubled. Otherwise
        starts the dedicated clone's updater directly. Returns what it did.
    #>
    param([Parameter(Mandatory)][string]$CloneDir)
    if ($IsWindows) {
        $schtasks = Join-Path $env:SystemRoot 'System32/schtasks.exe'
        & $schtasks /Run /TN $script:TaskFullName *> $null
        if ($LASTEXITCODE -eq 0) { return 'started the scheduled task' }
    }
    $script = Join-Path $CloneDir 'Update-IntelliSDLC.ps1'
    if (-not (Test-Path -LiteralPath $script)) { return $null }
    $pwsh = (Get-Process -Id $PID).Path
    $arguments = @('-NoProfile', '-NonInteractive', '-File', $script)
    if ($IsWindows) { Start-Process -FilePath $pwsh -ArgumentList $arguments -WindowStyle Hidden | Out-Null }
    else { Start-Process -FilePath $pwsh -ArgumentList $arguments | Out-Null }
    return 'started the updater'
}

# ---------------------------------------------------------------------------
# The run
# ---------------------------------------------------------------------------

function Invoke-UpdateStep {
    <# Run one step; record OK, Skipped or Failed, and never let it stop the run. #>
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][scriptblock]$Body)
    try {
        $detail = & $Body
        $status = 'OK'
        if ($detail -is [pscustomobject] -and $detail.PSObject.Properties['Status'] -and $detail.Status -eq 'Skipped') { $status = 'Skipped' }
        $failed = @($detail | Where-Object { $_ -is [pscustomobject] -and $_.PSObject.Properties['Status'] -and $_.Status -eq 'Failed' })
        if ($failed) { $status = 'Failed' }
        [pscustomobject]@{ Step = $Name; Status = $status; Detail = ($detail | Out-String).Trim() }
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
    $now = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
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
    return [pscustomobject]$stamp
}

function Invoke-MachineUpdate {
    <#
        Steps 2 to 6, from the dedicated clone at $Paths.CloneDir, which step 1
        (Update-IntelliSDLC.ps1) has already brought to `deployed`. Returns
        the stamp it wrote.
    #>
    param([Parameter(Mandatory)][pscustomobject]$Paths, [Parameter(Mandatory)][string]$Commit)
    $clone = $Paths.CloneDir
    $steps = @()

    $claude = Find-ClaudeCli -HomeDir $Paths.HomeDir
    if ($claude) {
        # Invoke-SharedSettingsSync looks the CLI up on PATH.
        $dir = Split-Path $claude -Parent
        if (-not (($env:PATH -split [System.IO.Path]::PathSeparator) -contains $dir)) {
            $env:PATH = $dir + [System.IO.Path]::PathSeparator + $env:PATH
        }
    }

    $steps += Invoke-UpdateStep 'shared settings' {
        Import-Module (Join-Path $clone '.claude-plugin/hooks/SharedSettings.psm1') -Force
        Invoke-SharedSettingsSync -PluginRoot $clone -HomeDir $Paths.HomeDir
    }
    $steps += Invoke-UpdateStep 'plugin' {
        if (-not $claude) { throw 'The claude CLI was not found on PATH, in ~/.local/bin or in the WinGet links folder.' }
        Update-PluginInstalls -Claude $claude -ConfigDir $Paths.ConfigDir
    }
    $steps += Invoke-UpdateStep 'rules copies' {
        $pwsh = (Get-Process -Id $PID).Path
        $output = & $pwsh -NoProfile -NonInteractive -File (Join-Path $clone 'Install-GlobalSkills.ps1') *>&1
        if ($LASTEXITCODE -ne 0) { throw "Install-GlobalSkills.ps1 exited $LASTEXITCODE`: $($output -join ' ')" }
        $output
    }
    $steps += Invoke-UpdateStep 'scheduled task' {
        Register-UpdateTask -ScriptPath (Join-Path $clone 'Update-IntelliSDLC.ps1')
    }
    return Write-UpdateStamp -Paths $Paths -Commit $Commit -Steps $steps
}

# ---------------------------------------------------------------------------
# The SessionStart check
# ---------------------------------------------------------------------------

function Read-JsonOrNull {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try { return Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable }
    catch { return $null }
}

function Invoke-LsRemote {
    <# The commit `deployed` points at on GitHub, or $null after $TimeoutMs or any failure. #>
    param([string]$RemoteUrl = "https://github.com/$script:Repo.git", [int]$TimeoutMs = $script:LsRemoteTimeoutMs)
    try {
        $info = [System.Diagnostics.ProcessStartInfo]::new('git')
        foreach ($a in @('ls-remote', $RemoteUrl, "refs/heads/$script:Branch")) { $info.ArgumentList.Add($a) }
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.UseShellExecute = $false
        $info.Environment['GIT_TERMINAL_PROMPT'] = '0'
        $process = [System.Diagnostics.Process]::Start($info)
        $read = $process.StandardOutput.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutMs)) { $process.Kill($true); return $null }
        if ($process.ExitCode -ne 0) { return $null }
        $line = $read.Result.Trim()
        if ($line -match '^([0-9a-f]{40})\s') { return $Matches[1] }
    }
    catch { }
    return $null
}

function Get-DeployedCommit {
    <# The deployed commit, from a cache younger than an hour, or else from GitHub (cached again). #>
    param([Parameter(Mandatory)][string]$CachePath, [datetime]$Now = (Get-Date).ToUniversalTime())
    $cache = Read-JsonOrNull $CachePath
    if ($cache -and $cache['commit'] -and $cache['checked']) {
        $checked = [datetime]::Parse($cache['checked'], [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal)
        if (($Now - $checked).TotalMinutes -lt $script:DeployedCacheMinutes) { return [string]$cache['commit'] }
    }
    $commit = Invoke-LsRemote
    if ($commit) {
        try { Write-Utf8File -Path $CachePath -Text (@{ commit = $commit; checked = $Now.ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json) } catch { }
    }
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
    $head = & git -C $PluginRoot rev-parse HEAD 2>$null
    if ($LASTEXITCODE -eq 0 -and $head) { return ($head | Select-Object -Last 1).Trim() }
    return $null
}

function Get-RulesVersionReport {
    <#
        The SessionStart line: which rules commit this session loaded and
        which is deployed. When the session is behind, or the stamp is missing
        or older than a day, it says so and starts the updater ($StartUpdate).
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
    $behind = $Loaded -and $Deployed -and -not $Deployed.StartsWith($Loaded, [System.StringComparison]::OrdinalIgnoreCase)

    $stale = $null
    if (-not $Stamp -or -not $Stamp['updated']) { $stale = 'The machine updater has never run on this machine.' }
    else {
        $updated = [datetime]::Parse($Stamp['updated'], [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal)
        if (($Now - $updated).TotalHours -gt 24) { $stale = "The machine updater last ran $($updated.ToString('yyyy-MM-dd HH:mm')) UTC." }
        elseif ($Stamp['ok'] -eq $false) {
            $failed = @($Stamp['steps'] | Where-Object { $_['status'] -eq 'Failed' } | ForEach-Object { $_['step'] }) -join ', '
            $stale = "The machine updater's last run failed: $failed. See intellisdlc-update.log in the Claude configuration folder."
        }
    }

    if ($behind) { $lines += 'This session loaded rules from a different commit than the deployed one.' }
    if ($stale) { $lines += $stale }
    if ($behind -or $stale) {
        $started = & $StartUpdate
        if ($started) { $lines += "It $started in the background; new rules load at the next launch. Tell the user." }
        else { $lines += 'The machine updater is not installed. Tell the user to run Update-IntelliSDLC.ps1 from a clone of IntelliSDLC.ai once.' }
    }
    return $lines -join "`n"
}

Export-ModuleMember -Function Get-MachineUpdatePaths, Sync-DeployedClone, Find-ClaudeCli, Get-ProjectPluginInstalls,
    Update-PluginInstalls, New-UpdateTaskXml, Register-UpdateTask, Start-UpdateTask, Invoke-UpdateStep,
    Write-UpdateStamp, Invoke-MachineUpdate, Get-DeployedCommit, Get-LoadedRulesCommit, Get-RulesVersionReport
