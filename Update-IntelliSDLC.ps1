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
      4. refreshes the rules copies for Copilot, Codex and Gemini
         (Install-GlobalSkills.ps1, from the dedicated clone);
      5. registers the scheduled task \IntelliSDLC\Update, which runs this
         at logon and every 4 hours (Windows only);
      6. writes intellisdlc-stamp.json and appends to intellisdlc-update.log
         in the Claude configuration folder.

    Run it once from any clone to install it. After that the scheduled task
    runs the dedicated clone's copy. To run it now:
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

$before = if (Test-Path -LiteralPath (Join-Path $paths.CloneDir '.git')) { (& git -C $paths.CloneDir rev-parse HEAD 2>$null) }
try {
    $commit = Sync-DeployedClone -CloneDir $paths.CloneDir
}
catch {
    $step = [pscustomobject]@{ Step = 'clone'; Status = 'Failed'; Detail = $_.Exception.Message }
    $previous = if ($before) { "$before".Trim() } else { '' }
    Write-UpdateStamp -Paths $paths -Commit $previous -Steps @($step) | Out-Null
    Write-Error "Could not update $($paths.CloneDir): $($_.Exception.Message)" -ErrorAction Continue
    exit 1
}

# Run the dedicated clone's own copy of this script: the first run from
# another clone, and any run whose fetch brought a new commit.
$self = [System.IO.Path]::GetFullPath($PSScriptRoot)
if ($self -ne $paths.CloneDir -or "$before".Trim() -ne $commit) {
    $pwsh = (Get-Process -Id $PID).Path
    & $pwsh -NoProfile -NonInteractive -File (Join-Path $paths.CloneDir 'Update-IntelliSDLC.ps1')
    exit $LASTEXITCODE
}

$stamp = Invoke-MachineUpdate -Paths $paths -Commit $commit
foreach ($s in $stamp.steps) { Write-Output "$($s.step): $($s.status)" }
Write-Output "IntelliSDLC.ai is at $($commit.Substring(0, 12)). Stamp: $($paths.StampPath)"
if (-not $stamp.ok) { exit 1 }
