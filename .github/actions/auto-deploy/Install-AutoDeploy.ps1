#Requires -Version 7.4

<#
.SYNOPSIS
    Makes this Linux server deploy a project by itself after green CI on main.

.DESCRIPTION
    Run it on the server, as the account that runs the project. It needs git,
    ssh-keygen and systemd, and no admin rights. Run it again to add a project,
    or to update the installed copy of the job. It keeps every key and state.

    It installs the job in ~/auto-deploy, adds the project to projects.json,
    makes a key for the project when it has none, and starts a systemd user
    timer that runs the job every 5 minutes. It prints the public key. Add that
    to the GitHub repository as a deploy key without write access. Until then,
    the job cannot read the repository and changes nothing.

.PARAMETER Name
    A short name for the project: its folder name in ~/auto-deploy/projects.

.PARAMETER Url
    The repository's SSH address, for example git@github.com:me/app.git.

.PARAMETER Script
    The project's deploy script, relative to the repository's root. README.md
    has the exit codes it must give.

.EXAMPLE
    ./Install-AutoDeploy.ps1 -Name app -Url git@github.com:me/app.git -Script deploy/auto-deploy.sh
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('\A[A-Za-z0-9][A-Za-z0-9._-]*\z')][string]$Name,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Url,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Script)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

$linger = loginctl show-user (id -un) -p Linger --value
if ($linger -ne 'yes') {
    throw "This account does not linger, so its timers stop at logout. Ask an admin to run: loginctl enable-linger $(id -un)"
}

$root = Join-Path $HOME 'auto-deploy'
$folder = Join-Path $root 'projects' $Name
New-Item -ItemType Directory -Path $folder -Force | Out-Null
chmod 700 $root
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'AutoDeploy.psm1') -Destination $root -Force

# GitHub's host key, from GitHub's own list over HTTPS, so that the first connection trusts nothing blindly.
$keys = (Invoke-RestMethod -Uri 'https://api.github.com/meta' -TimeoutSec 30).ssh_keys
Set-Content -LiteralPath (Join-Path $root 'known_hosts') -Value @($keys | ForEach-Object { "github.com $_" })

$key = Join-Path $folder 'key'
if (-not (Test-Path -LiteralPath $key)) { ssh-keygen -q -t ed25519 -N '' -C "auto-deploy $Name" -f $key }

$list = Join-Path $root 'projects.json'
$projects = @(if (Test-Path -LiteralPath $list) { Get-Content -LiteralPath $list -Raw | ConvertFrom-Json -AsHashtable | Where-Object { $_.name -ne $Name } })
$projects += @{ name = $Name; url = $Url; script = $Script }
ConvertTo-Json -InputObject $projects | Set-Content -LiteralPath "$list.new"
Move-Item -LiteralPath "$list.new" -Destination $list -Force

$units = Join-Path $HOME '.config/systemd/user'
New-Item -ItemType Directory -Path $units -Force | Out-Null
$pwsh = @(Get-Command pwsh -CommandType Application)[0].Source
Set-Content -LiteralPath (Join-Path $units 'auto-deploy.service') -Value @"
# Written by Install-AutoDeploy.ps1 (IntelliSDLC.ai).
[Unit]
Description=Deploy each project's newest green commit of main

[Service]
Type=oneshot
Environment=PATH=%h/.local/bin:$(Split-Path $pwsh):/usr/local/bin:/usr/bin:/bin
ExecStart=$pwsh -NoProfile -NonInteractive -Command "Import-Module %h/auto-deploy/AutoDeploy.psm1; Invoke-AutoDeploy -Root %h/auto-deploy"
StandardInput=null
# The job stops a script after an hour. This ends a job that waits for a process its script left behind.
TimeoutStartSec=4h
"@
Set-Content -LiteralPath (Join-Path $units 'auto-deploy.timer') -Value @'
# Written by Install-AutoDeploy.ps1 (IntelliSDLC.ai).
[Unit]
Description=Look for a new green commit every 5 minutes

[Timer]
OnBootSec=2min
OnUnitInactiveSec=5min

[Install]
WantedBy=timers.target
'@
systemctl --user daemon-reload
systemctl --user enable --quiet auto-deploy.timer
systemctl --user restart auto-deploy.timer
systemctl --user start --no-block auto-deploy.service

Write-Output "Installed. The log: journalctl --user -u auto-deploy"
Write-Output "Add this key to the repository as a deploy key, without write access:"
Get-Content -LiteralPath "$key.pub"
