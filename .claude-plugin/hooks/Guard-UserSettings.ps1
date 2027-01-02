#Requires -Version 7.3
<#
    PreToolUse hook (issue #621): asks the user to approve any call that
    writes the Claude Code user settings. Reads the hook input from stdin and
    prints a hook decision, or nothing.

    If the guard itself fails, it still asks when the call mentions the
    settings or the sync, and stays out of the way otherwise.

    It refuses a command that would ask without a full explanation, or with
    long code, and tells Claude to send it again (issue #722).
#>
$ErrorActionPreference = 'Stop'
# Read stdin as UTF-8: [Console]::In uses the OEM code page for redirected input on Windows.
$reader = [System.IO.StreamReader]::new([Console]::OpenStandardInput(), [System.Text.UTF8Encoding]::new($false))
$raw = $reader.ReadToEnd()
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
try {
    Import-Module (Join-Path $PSScriptRoot 'SharedSettings.psm1') -Force
    $hookInput = $raw | ConvertFrom-Json -AsHashtable
    $decision = Get-SettingsGuardDecision -HookInput $hookInput -PluginRoot (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    if ($decision -and $hookInput.tool_name -in 'Bash', 'PowerShell') {
        # This prompt comes from the guard, so the PermissionRequest hook may not
        # run. Refuse a command that does not explain itself here (issue #722).
        try {
            Import-Module (Join-Path $PSScriptRoot 'CommandDescription.psm1') -Force
            $refusal = Get-CommandRefusal -Command $hookInput.tool_input.command -Tool $hookInput.tool_name
        }
        catch { $refusal = $null }
        if ($refusal) {
            $decision = @{ hookSpecificOutput = @{ hookEventName = 'PreToolUse'; permissionDecision = 'deny'; permissionDecisionReason = $refusal } }
        }
    }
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
