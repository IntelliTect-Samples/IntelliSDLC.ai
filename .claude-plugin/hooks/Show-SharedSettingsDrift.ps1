#Requires -Version 7.0
<#
    SessionStart hook (issue #621): when this machine has drifted from the
    IntelliSDLC.ai shared settings, prints context naming the exact changes
    and telling the agent to offer the sync. Prints nothing when in sync.
#>
$ErrorActionPreference = 'Stop'
try {
    Import-Module (Join-Path $PSScriptRoot 'SharedSettings.psm1') -Force
    $text = Get-SharedSettingsDrift -PluginRoot (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    if ($text) { Write-Output $text }
}
catch {
    Write-Output "IntelliSDLC.ai shared-settings check failed: $($_.Exception.Message). Tell the user."
}
exit 0
