#Requires -Version 7.0
<#
.SYNOPSIS
    Write GLOBAL-INSTRUCTIONS.md to .claude-plugin/rules/ in parts that each
    fit in one Claude Code hook output (issue #656), and its Reporting section
    to CHAT-INSTRUCTIONS.md for chats that load no rules file (issue #714).

.DESCRIPTION
    Claude Code replaces a hook output over 10,000 characters with a
    2,000-character preview, so the plugin's SessionStart hook prints the
    rules in parts. The parts are committed, so the hook needs only `cat` and
    works on a machine without PowerShell 7.

    A chat without a repository reads its rules from the web before its first
    reply. The whole file would slow that reply, so CHAT-INSTRUCTIONS.md holds
    only the section that every reply needs.

    Run this after every edit to GLOBAL-INSTRUCTIONS.md, and commit the parts
    and CHAT-INSTRUCTIONS.md.
    ClaudePlugin.Tests.ps1 fails when they are out of date. When the number of
    parts changes, also give .claude-plugin/hooks.json one SessionStart command
    per part.

.EXAMPLE
    ./.claude-plugin/Split-GlobalRules.ps1
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Below the 10,000-character cap, with room for the header line.
$limit = 9500

$source = Join-Path $PSScriptRoot '../GLOBAL-INSTRUCTIONS.md'
$target = Join-Path $PSScriptRoot 'rules'
$text = ((Get-Content -LiteralPath $source -Raw) -replace "`r`n", "`n").TrimEnd()

# One section per level-2 heading; a "## " line inside a code fence is content.
$sections = [System.Collections.Generic.List[string]]::new()
$current = [System.Collections.Generic.List[string]]::new()
$inFence = $false
foreach ($line in $text -split "`n") {
    if ($line -match '^\s*```') { $inFence = -not $inFence }
    if (-not $inFence -and $line.StartsWith('## ') -and $current.Count -gt 0) {
        $sections.Add(($current -join "`n").TrimEnd())
        $current.Clear()
    }
    $current.Add($line)
}
$sections.Add(($current -join "`n").TrimEnd())

$parts = [System.Collections.Generic.List[string]]::new()
foreach ($section in $sections) {
    if ($section.Length -gt $limit) {
        throw "The section '$(($section -split "`n")[0])' is $($section.Length) characters; one hook output holds $limit. Split it into two level-2 sections."
    }
    if ($parts.Count -gt 0 -and ($parts[-1].Length + 2 + $section.Length) -le $limit) {
        $parts[$parts.Count - 1] = $parts[-1] + "`n`n" + $section
    }
    else { $parts.Add($section) }
}

$reporting = @($sections | Where-Object { $_ -match '\A## Reporting\n' })
if ($reporting.Count -ne 1) {
    throw "Expected one '## Reporting' section in GLOBAL-INSTRUCTIONS.md, found $($reporting.Count)."
}

New-Item -ItemType Directory -Path $target -Force | Out-Null
Get-ChildItem -LiteralPath $target -Filter 'GLOBAL-INSTRUCTIONS.part*.md' | Remove-Item
for ($i = 0; $i -lt $parts.Count; $i++) {
    $header = "<!-- IntelliSDLC.ai global rules, part $($i + 1) of $($parts.Count). Every part applies in every repository and folder. -->"
    $path = Join-Path $target "GLOBAL-INSTRUCTIONS.part$($i + 1).md"
    [System.IO.File]::WriteAllText($path, "$header`n$($parts[$i])`n", [System.Text.UTF8Encoding]::new($false))
    Write-Output "$path ($($parts[$i].Length) characters)"
}

$chatHeader = @'
# IntelliSDLC.ai -- Rules for a Chat

<!-- Generated from GLOBAL-INSTRUCTIONS.md by .claude-plugin/Split-GlobalRules.ps1. Do not edit. -->

This is the part of the shared rules that every reply needs. A bold rule name
that is not here is in the full rules:
<https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/deployed/GLOBAL-INSTRUCTIONS.md>.
The full rules are long, so read them only before you do one of these yourself:
change a repository, finish a document or an analysis, run a command or ask the
user to run one, choose or use one of the user's computers, or file an issue. If
the user says that a chat did not follow a rule: read them too, because they say
how to request a change. If you hand the work to a thread: the thread reads them,
and you do not.
'@ -replace "`r`n", "`n"
$chatPath = Join-Path $PSScriptRoot '../CHAT-INSTRUCTIONS.md'
$chat = "$chatHeader`n`n$($reporting[0])`n"
[System.IO.File]::WriteAllText($chatPath, $chat, [System.Text.UTF8Encoding]::new($false))
Write-Output "$chatPath ($($chat.Length) characters)"
