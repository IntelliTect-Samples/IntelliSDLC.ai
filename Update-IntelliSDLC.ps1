#!/usr/bin/env pwsh
#Requires -Version 7.3

<#
.SYNOPSIS
    Bring this machine's IntelliSDLC.ai setup to the `deployed` branch.

.DESCRIPTION
    Issue #642. The one updater for a machine. It never prompts, so a
    scheduled task can run it. Each run:

      1. makes a dedicated clone of the `deployed` branch current
         (%LOCALAPPDATA%\IntelliSDLC.ai, or ~/.local/share/IntelliSDLC.ai);
      2. applies the shared user settings (Sync-SharedSettings.ps1's sync);
      3. updates the Claude Code plugin at user scope and every project scope;
      4. copies your personal rules from your private personal-config
         repository, when gh is signed in and the repository exists;
      5. refreshes the shared and personal rules copies for every agent
         (Install-GlobalSkills.ps1, from the dedicated clone);
      6. registers the scheduled task \IntelliSDLC\Update, which runs this
         at logon and once a day, with no window (Windows only);
      7. writes intellisdlc-stamp.json and appends to intellisdlc-update.log
         in the Claude configuration folder.

    Run it once from any clone to install it. After that the scheduled task
    runs the dedicated clone's copy. To run it now, in the background with
    no window:
      Start-ScheduledTask -TaskPath '\IntelliSDLC\' -TaskName 'Update'

    When the clone moves to a new commit, the run hands over to the new
    commit's copy of this script, so a fix to the updater applies at once.
    Exits 1 when any step failed; the stamp and log name the step.

.EXAMPLE
    pwsh -NoProfile -File ./Update-IntelliSDLC.ps1
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '.claude-plugin/hooks/MachineUpdate.psm1') -Force
$paths = Get-MachineUpdatePaths

# Under the scheduled task, exit when the task's windowless conhost is
# stopped (its time limit, or someone ending it), as pwsh would if the task
# ran it directly. A failure here only loses that safety net.
try { Start-TaskHostWatch | Out-Null }
catch { Write-Warning "Could not watch the scheduled task's console host: $($_.Exception.Message)" }

function Stop-WithFailedStamp([string]$Step, [string]$Message, [string]$Commit) {
    Write-UpdateStamp -Paths $paths -Commit $Commit -Steps @([pscustomobject]@{ Step = $Step; Status = 'Failed'; Detail = $Message }) | Out-Null
    Write-Error $Message -ErrorAction Continue
    exit 1
}

$before = ''
try {
    $before = "$(Get-CloneCommit -CloneDir $paths.CloneDir)"
    $commit = Sync-DeployedClone -CloneDir $paths.CloneDir
}
catch {
    Stop-WithFailedStamp 'clone' "Could not update $($paths.CloneDir): $($_.Exception.Message)" $before
}

# Hand over to the dedicated clone's own copy of this script: on the first
# run from another clone, and when the fetch brought a new commit. The
# handed-over run finds the clone already at that commit, so it does the
# work itself: at most one hand-over per run.
$cloneScript = Join-Path $paths.CloneDir 'Update-IntelliSDLC.ps1'
if (-not (Test-Path -LiteralPath $cloneScript -PathType Leaf)) {
    Stop-WithFailedStamp 'clone' "The deployed branch has no Update-IntelliSDLC.ps1 yet (commit $commit). Run this again after the deploy that adds it." $commit
}
$isCloneCopy = [string]::Equals([System.IO.Path]::GetFullPath($PSCommandPath), [System.IO.Path]::GetFullPath($cloneScript),
    $(if ($IsLinux) { [System.StringComparison]::Ordinal } else { [System.StringComparison]::OrdinalIgnoreCase }))
if (-not $isCloneCopy -or $before -ne $commit) {
    $pwsh = (Get-Process -Id $PID).Path
    $null | & $pwsh -NoProfile -NonInteractive -File $cloneScript
    exit $LASTEXITCODE
}

$stamp = Invoke-MachineUpdate -Paths $paths -Commit $commit
foreach ($s in $stamp.steps) { Write-Output "$($s.step): $($s.status)" }
Write-Output "IntelliSDLC.ai is at $($commit.Substring(0, 12)). Stamp: $($paths.StampPath)"
if (-not $stamp.ok) { exit 1 }
