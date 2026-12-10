#Requires -Version 7.3
<#
    SessionStart hook (issue #642): prints which IntelliSDLC.ai rules commit
    this session loaded and which is deployed. When this machine is behind,
    or its updater has not run for a day or failed, it says so and starts the
    machine updater in the background.
#>
$ErrorActionPreference = 'Stop'
try {
    Import-Module (Join-Path $PSScriptRoot 'MachineUpdate.psm1') -Force
    $paths = Get-MachineUpdatePaths
    $pluginRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $stampFile = $paths.StampPath
    $stamp = if (Test-Path -LiteralPath $stampFile) { try { Get-Content -LiteralPath $stampFile -Raw | ConvertFrom-Json -AsHashtable } catch { $null } }
    $report = Get-RulesVersionReport -Loaded (Get-LoadedRulesCommit -PluginRoot $pluginRoot) `
        -Deployed (Get-DeployedCommit -CachePath $paths.DeployedCache) -Stamp $stamp `
        -StartUpdate { Start-UpdateTask -CloneDir $paths.CloneDir }
    Write-Output $report
}
catch {
    Write-Output "IntelliSDLC.ai rules-version check failed: $($_.Exception.Message). Tell the user."
}
exit 0
