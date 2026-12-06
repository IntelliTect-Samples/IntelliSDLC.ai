#!/usr/bin/env pwsh
#Requires -Version 7.0

<#
.SYNOPSIS
    Bring this machine's Claude Code user settings in line with the
    IntelliSDLC.ai shared settings.

.DESCRIPTION
    Issue #621. Run by an agent in a session; the owner approves it there.
    The plugin's PreToolUse hook makes every call to this script, and every
    other write to the user settings, ask for approval in a permission prompt
    that lists the changes. Nothing here prompts or waits for input.

    It changes only these parts of the user settings (~/.claude/settings.json,
    or settings.json in CLAUDE_CONFIG_DIR):

      permissions.allow   adds the shared allow rules (this repository's
                          .claude/settings.json) that are missing, and removes
                          the rules an earlier sync added that the shared list
                          no longer has. The user's own rules stay.
      extraKnownMarketplaces.intellisdlc-ai
                          follows the `deployed` branch with autoUpdate on.

    It records the rules it manages in intellisdlc-shared-settings.json next
    to the settings. The first run adopts the shared rules that are already
    there. It backs up the settings before it changes them, writes UTF-8
    without a BOM, prints what it changed, and changes nothing when the
    settings are already in sync.

.EXAMPLE
    pwsh -NoProfile -File ./Sync-SharedSettings.ps1
#>
# intellisdlc-shared-settings-sync -- marks this script for the settings guard hook, renamed copies included.
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '.claude-plugin/hooks/SharedSettings.psm1') -Force
Invoke-SharedSettingsSync -PluginRoot $PSScriptRoot
