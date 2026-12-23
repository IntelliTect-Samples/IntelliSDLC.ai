#Requires -Version 7.3
<#
    SessionStart hook (issue #642): prints which IntelliSDLC.ai rules commit
    this session loaded and which is deployed. When this machine is behind,
    or its updater has not run for two days or failed, it says so and starts the
    machine updater in the background. Then it names every other machine
    updater that failed or went stale (issue #660, docs/updater-status.md).
#>
$ErrorActionPreference = 'Stop'
try {
    Import-Module (Join-Path $PSScriptRoot 'MachineUpdate.psm1') -Force
    $paths = Get-MachineUpdatePaths
    $pluginRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $stampFile = $paths.StampPath
    $stamp = if (Test-Path -LiteralPath $stampFile) { try { Get-Content -LiteralPath $stampFile -Raw | ConvertFrom-Json -AsHashtable } catch { $null } }
    if ($stamp -isnot [System.Collections.IDictionary]) { $stamp = $null }  # a corrupt stamp counts as missing
    $report = Get-RulesVersionReport -Loaded (Get-LoadedRulesCommit -PluginRoot $pluginRoot) `
        -Deployed (Get-DeployedCommit -CachePath $paths.DeployedCache) -Stamp $stamp `
        -StartUpdate { Start-UpdateTask -Paths $paths }
    Write-Output $report
}
catch {
    Write-Output "IntelliSDLC.ai rules-version check failed: $($_.Exception.Message). Tell the user."
}
try {
    $paths = Get-MachineUpdatePaths
    Get-UpdaterStatusReport -StatusDir $paths.StatusDir -SeenPath $paths.StaleSeen
}
catch { Write-Output "The updater status check failed: $($_.Exception.Message). Tell the user." }
exit 0
