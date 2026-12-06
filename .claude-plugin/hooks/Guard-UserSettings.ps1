#Requires -Version 7.0
<#
    PreToolUse hook (issue #621): asks the user to approve any call that
    writes the Claude Code user settings. Reads the hook input from stdin and
    prints a hook decision, or nothing.

    If the guard itself fails, it still asks when the call mentions the
    settings or the sync, and stays out of the way otherwise.
#>
$ErrorActionPreference = 'Stop'
$raw = [Console]::In.ReadToEnd()
try {
    Import-Module (Join-Path $PSScriptRoot 'SharedSettings.psm1') -Force
    $hookInput = $raw | ConvertFrom-Json -AsHashtable
    $decision = Get-SettingsGuardDecision -HookInput $hookInput -PluginRoot (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
}
catch {
    $decision = $null
    if ($raw -match '(?i)settings\.json|Sync-SharedSettings|intellisdlc-shared-settings') {
        $decision = @{ hookSpecificOutput = @{ hookEventName = 'PreToolUse'; permissionDecision = 'ask'
                permissionDecisionReason = "IntelliSDLC.ai: the user-settings guard failed ($($_.Exception.Message)). This call may change your user settings. Approve only if you expect it." } }
    }
}
if ($decision) { $decision | ConvertTo-Json -Depth 10 -Compress }
exit 0
