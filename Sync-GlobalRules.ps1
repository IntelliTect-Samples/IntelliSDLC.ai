#Requires -Version 7
<#
.SYNOPSIS
    Writes the IntelliSDLC.ai global working rules into a repository as a
    Claude Code rules file, so cloud sessions load them (issue #638).

.DESCRIPTION
    A Claude project's cloud thread loads every repository's CLAUDE.md,
    .claude/CLAUDE.md and .claude/rules/*.md, but not the intellisdlc plugin
    and not the user's ~/.claude. This script copies GLOBAL-INSTRUCTIONS.md to
    .claude/rules/intellisdlc-global.md in the target repository, under a
    header that marks the file as generated.

    The reusable workflow .github/workflows/sync-global-rules.yml runs it in
    every repository that opts in, then commits the file when it changed.

    Writes only the one rules file. Writes nothing when the content is
    already current. Never prompts.

.PARAMETER Source
    Path of the GLOBAL-INSTRUCTIONS.md to copy. Defaults to the one next to
    this script.

.PARAMETER RepoRoot
    Root of the repository to write into. Defaults to the current directory.

.OUTPUTS
    [pscustomobject] with Path (the rules file) and Status: Created, Updated
    or Unchanged.

.EXAMPLE
    ./Sync-GlobalRules.ps1 -RepoRoot ../other-repository
#>
[CmdletBinding()]
param(
    [string]$Source = (Join-Path $PSScriptRoot 'GLOBAL-INSTRUCTIONS.md'),
    [string]$RepoRoot = (Get-Location).Path
)

$ErrorActionPreference = 'Stop'

$script:RulesRelativePath = '.claude/rules/intellisdlc-global.md'
$script:Header = @'
<!--
  GENERATED FILE -- do not edit. Copied from GLOBAL-INSTRUCTIONS.md on the
  `deployed` branch of https://github.com/IntelliTect-Samples/IntelliSDLC.ai
  by its Sync Global Rules workflow. Change the rules there; local edits are
  overwritten on the next sync.
-->

'@

if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) {
    throw "Source rules file not found: $Source"
}
if (-not (Test-Path -LiteralPath $RepoRoot -PathType Container)) {
    throw "Repository root not found: $RepoRoot"
}
# .NET file calls resolve a relative path against the process directory, not
# PowerShell's location, so resolve it first.
$RepoRoot = (Resolve-Path -LiteralPath $RepoRoot).ProviderPath
$Source = (Resolve-Path -LiteralPath $Source).ProviderPath

$rules = (Get-Content -Raw -LiteralPath $Source) -replace "`r`n", "`n"
$content = ($script:Header -replace "`r`n", "`n") + "`n" + $rules.TrimEnd("`n") + "`n"

$target = Join-Path $RepoRoot $script:RulesRelativePath
$status = 'Created'
if (Test-Path -LiteralPath $target -PathType Leaf) {
    $existing = [System.IO.File]::ReadAllText($target)
    if ($existing -ceq $content) {
        $status = 'Unchanged'
    }
    else {
        $status = 'Updated'
    }
}

if ($status -ne 'Unchanged') {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
    [System.IO.File]::WriteAllText($target, $content, [System.Text.UTF8Encoding]::new($false))
}

[pscustomobject]@{ Path = $target; Status = $status }
