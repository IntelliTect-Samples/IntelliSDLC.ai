#!/usr/bin/env pwsh
#Requires -Version 7.0

<#
.SYNOPSIS
    Make this repository's portable skills and global working rules
    available in every directory, to every installed AI engine, straight from
    this clone.

.DESCRIPTION
    A consuming repository gets these skills by pulling IntelliSDLC.ai. A bare
    directory gets nothing. This script closes that gap without a repository
    (issue #552): it links each skill folder into the personal skills folder of
    every AI engine installed on this machine.

      ~/.claude/skills   Claude Code
      ~/.agents/skills   GitHub Copilot, OpenAI Codex, Gemini CLI and Grok
                         Build -- the shared, engine-neutral location they read

    A folder is linked only when its engine is present (~/.claude for the
    first; any of ~/.copilot, ~/.codex, ~/.gemini, ~/.grok or ~/.agents for
    the second).

    LINKS, NOT COPIES. Each link points at the skill in this clone's MAIN
    working tree -- never a linked worktree, which is disposable -- so an edit
    shows up at once and `git pull` is the whole update. On another machine:
    clone, run this once.

    WHICH SKILLS: the ones the Claude Code plugin ships, read from
    .claude-plugin/plugin.json. NOT LINKED: skills whose value depends on
    this repository's own layout (the dev-loop gate, evidence capture) and
    web-api-discovery, which is installed from its own repository.

    CLAUDE CODE AND THE PLUGIN (issue #609): the Claude Code plugin (README,
    "Claude Code Plugin") delivers the same skills and rules without a clone.
    When it is installed for your user and enabled, this script leaves Claude
    Code to it: nothing goes into ~/.claude, and the links and the managed
    block an earlier run put there are removed. The other engines are served
    as usual. A project-scope install or a disabled plugin does not count --
    and disabling or uninstalling it, then rerunning, puts the Claude copies
    back.

    GLOBAL INSTRUCTIONS (issue #593). GLOBAL-INSTRUCTIONS.md -- the working
    rules that apply in every repository and folder -- is wired into the
    user-level instructions file of every installed engine, inside a
    marker-delimited managed block. Text outside the block is never touched.

      ~/.claude/CLAUDE.md                 an @-import of the file: live
      ~/.copilot/copilot-instructions.md  the file's text, refreshed per run
      ~/.codex/AGENTS.md                  the file's text, refreshed per run
      ~/.gemini/GEMINI.md                 the file's text, refreshed per run
      ~/.grok/AGENTS.md                   the file's text, refreshed per run (Grok Build)

    After a `git pull`, rerun this to refresh the inlined copies.

    PERSONAL RULES (issue #666). When ~/.intellisdlc/PERSONAL-INSTRUCTIONS.md
    exists, it goes into the same files, in a managed block of its own. The
    machine updater copies it there from your private repository. Claude Code
    gets this block with the plugin too, because the plugin holds only the
    shared rules. Without the file, the block is removed.

    Twice-runnable: a second run reports every link and block unchanged. A
    real folder of the same name is never replaced; a link this clone owns
    whose skill no longer exists is removed.

.EXAMPLE
    ./Install-GlobalSkills.ps1
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-PortableSkills {
    <#
        The skills that work in any folder, relative to the repository root.
        Read from the Claude Code plugin manifest (issue #599), which ships the
        same skills, so the plugin and this installer cannot drift apart.
    #>
    param([Parameter(Mandatory)][string]$Root)

    $manifest = Get-Content -LiteralPath (Join-Path $Root '.claude-plugin/plugin.json') -Raw | ConvertFrom-Json
    $manifest.skills | ForEach-Object { $_ -replace '^\./', '' }
}

$script:SkillSources = @(Get-PortableSkills -Root $PSScriptRoot)

function Get-PluginId {
    <# This repository's Claude Code plugin as Claude Code names it: plugin@marketplace. #>
    param([Parameter(Mandatory)][string]$Root)

    $plugin = Get-Content -LiteralPath (Join-Path $Root '.claude-plugin/plugin.json') -Raw | ConvertFrom-Json
    $marketplace = Get-Content -LiteralPath (Join-Path $Root '.claude-plugin/marketplace.json') -Raw | ConvertFrom-Json
    return "$($plugin.name)@$($marketplace.name)"
}

function Test-ClaudePluginActive {
    <#
        True when Claude Code already gets the skills and rules from the plugin
        $PluginId: installed at user scope -- every folder, not one project --
        and enabled. Read from Claude Code's own records under $HomeDir/.claude.
        Anything missing or unreadable counts as "not active", which keeps the
        global install serving Claude Code as it always has.
    #>
    param(
        [Parameter(Mandatory)][string]$HomeDir,
        [Parameter(Mandatory)][string]$PluginId
    )

    try {
        $registry = Get-Content -LiteralPath (Join-Path $HomeDir '.claude/plugins/installed_plugins.json') -Raw -ErrorAction Stop |
            ConvertFrom-Json -AsHashtable -ErrorAction Stop
        $settings = Get-Content -LiteralPath (Join-Path $HomeDir '.claude/settings.json') -Raw -ErrorAction Stop |
            ConvertFrom-Json -AsHashtable -ErrorAction Stop
    }
    catch { return $false }

    $plugins = if ($registry -is [System.Collections.IDictionary]) { $registry['plugins'] }
    $installs = if ($plugins -is [System.Collections.IDictionary]) { @($plugins[$PluginId]) } else { @() }
    $forUser = $installs | Where-Object { $_ -is [System.Collections.IDictionary] -and $_['scope'] -eq 'user' }
    $enabled = if ($settings -is [System.Collections.IDictionary] -and $settings['enabledPlugins'] -is [System.Collections.IDictionary]) {
        $settings['enabledPlugins'][$PluginId]
    }
    return [bool]($forUser -and $enabled -eq $true)
}

# Personal skills folders, and the home-folder entries that mean the engine
# reading each one is installed.
$script:SkillTargets = @(
    [pscustomobject]@{ Folder = '.claude/skills'; EngineHomes = @('.claude') }
    [pscustomobject]@{ Folder = '.agents/skills'; EngineHomes = @('.copilot', '.codex', '.gemini', '.grok', '.agents') }
)

function Get-MainCheckout {
    <#
        The main working tree of the repository containing $Path. A link into
        a linked worktree would break when the worktree is cleaned up.
    #>
    param([Parameter(Mandatory)][string]$Path)

    # In a linked worktree the git dir differs from the common dir, whose
    # parent is the main tree. Otherwise -- a plain clone or a submodule,
    # whose common dir lives in the superproject's .git/modules -- this IS
    # the main tree, and --show-toplevel names it.
    $dirs = @(& git -C $Path rev-parse --path-format=absolute --git-dir --git-common-dir --show-toplevel 2>$null)
    if ($LASTEXITCODE -ne 0 -or $dirs.Count -ne 3) {
        throw "'$Path' is not inside a git clone of IntelliSDLC.ai. Clone it, then run this from the clone."
    }
    $main = if ($dirs[0] -ne $dirs[1]) { Split-Path $dirs[1] -Parent } else { $dirs[2] }
    return [System.IO.Path]::GetFullPath($main)
}

function Get-SkillFolders {
    <# The personal skills folders to link into, for the engines present under $HomeDir. #>
    param([Parameter(Mandatory)][string]$HomeDir)

    foreach ($target in $script:SkillTargets) {
        if ($target.EngineHomes | Where-Object { Test-Path -LiteralPath (Join-Path $HomeDir $_) }) {
            Join-Path $HomeDir $target.Folder
        }
    }
}

function Install-SkillLinks {
    <#
        Point $SkillsDir/<name> at each skill under $Root. Replaces a link that
        points elsewhere; never touches a real folder of the same name. Removes
        a link into $Root whose skill is gone. Returns one result per link.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string[]]$Skills,
        [Parameter(Mandatory)][string]$SkillsDir
    )

    New-Item -ItemType Directory -Path $SkillsDir -Force | Out-Null
    $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }

    foreach ($relative in $Skills) {
        $source = [System.IO.Path]::GetFullPath((Join-Path $Root $relative))
        $name = Split-Path $source -Leaf
        if (-not (Test-Path -LiteralPath (Join-Path $source 'SKILL.md'))) {
            [pscustomobject]@{ Skill = $name; Status = 'Missing'; Detail = "no SKILL.md in '$source'" }
            continue
        }

        $link = Join-Path $SkillsDir $name
        $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
        if ($item) {
            if (-not $item.LinkType) {
                [pscustomobject]@{ Skill = $name; Status = 'Skipped'; Detail = "'$link' is a real folder, not a link -- left alone" }
                continue
            }
            if ([System.IO.Path]::TrimEndingDirectorySeparator($item.Target) -eq
                [System.IO.Path]::TrimEndingDirectorySeparator($source)) {
                [pscustomobject]@{ Skill = $name; Status = 'Unchanged'; Detail = $link }
                continue
            }
            # Removing a junction or symlink removes the link, not its target.
            $item.Delete()
        }
        New-Item -ItemType $linkType -Path $link -Target $source | Out-Null
        [pscustomobject]@{ Skill = $name; Status = 'Linked'; Detail = "$link -> $source" }
    }

    # A link into one of this clone's skill folders whose skill is gone would
    # otherwise dangle.
    foreach ($item in Get-OwnedSkillLinks -Root $Root -Skills $Skills -SkillsDir $SkillsDir) {
        if (-not (Test-Path -LiteralPath $item.Target)) {
            $item.Delete()
            [pscustomobject]@{ Skill = $item.Name; Status = 'Removed'; Detail = "'$($item.FullName)' pointed at a skill no longer in this clone" }
        }
    }
}

function Get-OwnedSkillLinks {
    <#
        The links in $SkillsDir that point into one of this clone's skill
        folders -- every folder a listed skill can live in, so a skill dropped
        from the list is still recognised as this clone's. A link of your own
        into some other part of the clone, or anywhere else, is not one of them.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string[]]$Skills,
        [Parameter(Mandatory)][string]$SkillsDir
    )

    if (-not (Test-Path -LiteralPath $SkillsDir)) { return }
    $owned = @($script:SkillSources) + $Skills | ForEach-Object {
        [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath((Join-Path $Root (Split-Path $_ -Parent)))) +
            [System.IO.Path]::DirectorySeparatorChar
    } | Sort-Object -Unique
    foreach ($item in Get-ChildItem -LiteralPath $SkillsDir -Force | Where-Object LinkType) {
        $target = $item.Target
        if ($target -and ($owned | Where-Object { $target.StartsWith($_, [System.StringComparison]::OrdinalIgnoreCase) })) {
            $item
        }
    }
}

function Remove-SkillLinks {
    <#
        Remove the links this script makes for $Skills from $SkillsDir, for an
        engine that now gets those skills another way. Only a link whose target
        is exactly one of those skills goes: a real folder, a link of your own
        -- even to another skill in this clone -- and anything else is left
        alone. Returns one result per link removed.
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string[]]$Skills,
        [Parameter(Mandatory)][string]$SkillsDir
    )

    if (-not (Test-Path -LiteralPath $SkillsDir)) { return }
    $ours = $Skills | ForEach-Object {
        [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath((Join-Path $Root $_)))
    }
    foreach ($item in Get-ChildItem -LiteralPath $SkillsDir -Force | Where-Object LinkType) {
        $target = if ($item.Target) { [System.IO.Path]::TrimEndingDirectorySeparator($item.Target) }
        if ($target -and ($ours | Where-Object { [string]::Equals($_, $target, [System.StringComparison]::OrdinalIgnoreCase) })) {
            # Removing a junction or symlink removes the link, not its target.
            $item.Delete()
            [pscustomobject]@{ Skill = $item.Name; Status = 'Removed'; Detail = $item.FullName }
        }
    }
}

# The global working rules (issue #593), and each engine's user-level
# instructions file. Claude Code can @-import a file, so an edit or `git pull`
# is live at once; the others get the text itself, refreshed on every run.
$script:InstructionsSource = 'GLOBAL-INSTRUCTIONS.md'
$script:InstructionTargets = @(
    [pscustomobject]@{ File = '.claude/CLAUDE.md'; EngineHome = '.claude'; Mode = 'Import' }
    [pscustomobject]@{ File = '.copilot/copilot-instructions.md'; EngineHome = '.copilot'; Mode = 'Inline' }
    [pscustomobject]@{ File = '.codex/AGENTS.md'; EngineHome = '.codex'; Mode = 'Inline' }
    [pscustomobject]@{ File = '.gemini/GEMINI.md'; EngineHome = '.gemini'; Mode = 'Inline' }
    [pscustomobject]@{ File = '.grok/AGENTS.md'; EngineHome = '.grok'; Mode = 'Inline' }
)
$script:BlockBegin = '<!-- BEGIN IntelliSDLC.ai global instructions -- managed by Install-GlobalSkills.ps1; edits inside this block are overwritten -->'
$script:BlockEnd = '<!-- END IntelliSDLC.ai global instructions -->'

# The user's own rules (issue #666), in a second block of the same files.
$script:PersonalSource = '.intellisdlc/PERSONAL-INSTRUCTIONS.md'
$script:PersonalBegin = '<!-- BEGIN personal instructions -- managed by Install-GlobalSkills.ps1; edit them in your personal-config repository -->'
$script:PersonalEnd = '<!-- END personal instructions -->'

function Get-BlockPattern {
    param([Parameter(Mandatory)][string]$Begin, [Parameter(Mandatory)][string]$End)
    return [regex]::Escape($Begin) + '[\s\S]*?' + [regex]::Escape($End)
}

function Test-ManagedBlockDamaged {
    <#
        Exactly one BEGIN followed by one END, or neither, is intact. Anything
        else is a hand-damaged block, and guessing its extent could swallow the
        user's text.
    #>
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
        [string]$Begin = $script:BlockBegin,
        [string]$End = $script:BlockEnd
    )

    $begins = [regex]::Matches($Text, [regex]::Escape($Begin))
    $ends = [regex]::Matches($Text, [regex]::Escape($End))
    return ($begins.Count -gt 1 -or $ends.Count -gt 1 -or $begins.Count -ne $ends.Count -or
        ($begins.Count -eq 1 -and $ends[0].Index -lt $begins[0].Index))
}

function Get-InstructionFiles {
    <# The user-level instructions files to wire, for the engines present under $HomeDir. #>
    param([Parameter(Mandatory)][string]$HomeDir)

    foreach ($target in $script:InstructionTargets) {
        if (Test-Path -LiteralPath (Join-Path $HomeDir $target.EngineHome)) {
            [pscustomobject]@{ Path = Join-Path $HomeDir $target.File; Mode = $target.Mode }
        }
    }
}

function Get-InstructionBlock {
    <# What goes inside the managed block: an @-import of $Source, or its text. #>
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][ValidateSet('Import', 'Inline')][string]$Mode
    )

    if ($Mode -eq 'Import') { return '@' + ($Source -replace '\\', '/') }
    return (Get-Content -LiteralPath $Source -Raw).TrimEnd()
}

function Set-ManagedBlock {
    <#
        Put $Content between the managed markers in $Path. Creates the file,
        appends the block to a file without one, or replaces the existing
        block -- never touching any text outside it. Writes nothing when the
        block already holds $Content.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content,
        [string]$Begin = $script:BlockBegin,
        [string]$End = $script:BlockEnd
    )

    # A marker of either block inside the content would make the next run see
    # that block as damaged.
    if ($script:BlockBegin, $script:BlockEnd, $script:PersonalBegin, $script:PersonalEnd | Where-Object { $Content.Contains($_) }) {
        Write-Warning "The text for '$Path' holds an IntelliSDLC.ai block marker -- left alone. Remove the marker line from the source, then rerun."
        return [pscustomobject]@{ Path = $Path; Status = 'Skipped' }
    }
    $pattern = Get-BlockPattern -Begin $Begin -End $End
    $block = "$Begin`n$($Content -replace "`r`n", "`n")`n$End"
    $existing = if (Test-Path -LiteralPath $Path) { Get-Content -LiteralPath $Path -Raw } else { $null }

    if ($existing -and (Test-ManagedBlockDamaged $existing -Begin $Begin -End $End)) {
        Write-Warning "'$Path' has damaged IntelliSDLC.ai markers -- left alone. Remove the partial block by hand, then rerun."
        return [pscustomobject]@{ Path = $Path; Status = 'Skipped' }
    }

    if ($null -eq $existing) {
        $status, $text = 'Created', "$block`n"
    }
    elseif ($existing -match $pattern) {
        if ($Matches[0] -replace "`r`n", "`n" -ceq $block) { return [pscustomobject]@{ Path = $Path; Status = 'Unchanged' } }
        $status = 'Updated'
        $text = [regex]::new($pattern).Replace($existing, { $block }, 1)
    }
    else {
        $status, $text = 'Added', ($existing.TrimEnd() + "`n`n$block`n")
    }

    New-Item -ItemType Directory -Path (Split-Path $Path -Parent) -Force | Out-Null
    [System.IO.File]::WriteAllText($Path, $text, [System.Text.UTF8Encoding]::new($false))
    [pscustomobject]@{ Path = $Path; Status = $status }
}

function Remove-ManagedBlock {
    <#
        Take the managed block out of $Path, keeping every line of the user's
        own above and below it. A file that held nothing but the block is
        deleted. Damaged markers are reported and the file left alone.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Begin = $script:BlockBegin,
        [string]$End = $script:BlockEnd
    )

    $existing = if (Test-Path -LiteralPath $Path) { Get-Content -LiteralPath $Path -Raw }
    if (-not $existing) { return [pscustomobject]@{ Path = $Path; Status = 'Absent' } }
    if (Test-ManagedBlockDamaged $existing -Begin $Begin -End $End) {
        Write-Warning "'$Path' has damaged IntelliSDLC.ai markers -- left alone. Remove the partial block by hand, then rerun."
        return [pscustomobject]@{ Path = $Path; Status = 'Skipped' }
    }
    $match = [regex]::Match($existing, (Get-BlockPattern -Begin $Begin -End $End))
    if (-not $match.Success) { return [pscustomobject]@{ Path = $Path; Status = 'Absent' } }

    $before = $existing.Substring(0, $match.Index).TrimEnd()
    $after = $existing.Substring($match.Index + $match.Length).Trim("`r", "`n").TrimEnd()
    $rest = @($before, $after) | Where-Object { $_ }
    if (-not $rest) {
        Remove-Item -LiteralPath $Path
    }
    else {
        [System.IO.File]::WriteAllText($Path, (($rest -join "`n`n") + "`n"), [System.Text.UTF8Encoding]::new($false))
    }
    [pscustomobject]@{ Path = $Path; Status = 'Removed' }
}

function Install-PersonalInstructions {
    <#
        Put the user's personal rules into every engine's instructions file,
        or take them out when the user has none. An empty file counts as none.
    #>
    param([Parameter(Mandatory)][string]$HomeDir)

    $source = Join-Path $HomeDir $script:PersonalSource
    $markers = @{ Begin = $script:PersonalBegin; End = $script:PersonalEnd }
    $has = (Test-Path -LiteralPath $source) -and -not [string]::IsNullOrWhiteSpace((Get-Content -LiteralPath $source -Raw))
    if ($has) { Write-Information "Personal instructions ($source)" -InformationAction Continue }
    foreach ($file in Get-InstructionFiles -HomeDir $HomeDir) {
        $result = if ($has) { Set-ManagedBlock -Path $file.Path -Content (Get-InstructionBlock -Source $source -Mode $file.Mode) @markers }
        else { Remove-ManagedBlock -Path $file.Path @markers }
        if ($has -or $result.Status -ne 'Absent') {
            Write-Information "  $($result.Path): personal rules $($result.Status)" -InformationAction Continue
        }
    }
}

function Invoke-GlobalInstall {
    <#
        The install: link the skills and wire the global rules for every
        engine present under $HomeDir, from the clone at $Root. When this
        repository's Claude Code plugin is installed for the user and enabled,
        Claude Code gets both from the plugin instead, so ~/.claude gets
        nothing and the copies an earlier run put there are removed (#609).
    #>
    param(
        [Parameter(Mandatory)][string]$HomeDir,
        [Parameter(Mandatory)][string]$Root
    )

    $folders = @(Get-SkillFolders -HomeDir $HomeDir)
    if (-not $folders) {
        Write-Warning 'No AI engine found in your home folder (looked for .claude, .copilot, .codex, .gemini, .grok, .agents). Nothing linked.'
        return
    }

    $pluginId = Get-PluginId -Root $Root
    $viaPlugin = Test-ClaudePluginActive -HomeDir $HomeDir -PluginId $pluginId
    $claudeSkills = Join-Path $HomeDir '.claude/skills'
    $claudeInstructions = Join-Path $HomeDir '.claude/CLAUDE.md'

    foreach ($folder in $folders) {
        if ($viaPlugin -and $folder -eq $claudeSkills) {
            Write-Information "$folder -- left to the $pluginId Claude Code plugin (installed and enabled)" -InformationAction Continue
            Remove-SkillLinks -Root $Root -Skills $script:SkillSources -SkillsDir $folder |
                ForEach-Object { Write-Information "  $($_.Skill): Removed -- the plugin provides it" -InformationAction Continue }
            continue
        }
        Write-Information "$folder" -InformationAction Continue
        Install-SkillLinks -Root $Root -Skills $script:SkillSources -SkillsDir $folder |
            ForEach-Object { Write-Information "  $($_.Skill): $($_.Status) -- $($_.Detail)" -InformationAction Continue }
    }

    $source = Join-Path $Root $script:InstructionsSource
    if (-not (Test-Path -LiteralPath $source)) {
        Write-Warning "No '$source' in this clone -- `git pull` it, then rerun. No instructions wired."
        return
    }
    Write-Information "Global instructions ($source)" -InformationAction Continue
    foreach ($file in Get-InstructionFiles -HomeDir $HomeDir) {
        if ($viaPlugin -and $file.Path -eq $claudeInstructions) {
            $result = Remove-ManagedBlock -Path $file.Path
            Write-Information "  $($result.Path): $($result.Status) -- left to the $pluginId plugin" -InformationAction Continue
            continue
        }
        $result = Set-ManagedBlock -Path $file.Path -Content (Get-InstructionBlock -Source $source -Mode $file.Mode)
        Write-Information "  $($result.Path): $($result.Status) ($($file.Mode.ToLower()))" -InformationAction Continue
    }
    Install-PersonalInstructions -HomeDir $HomeDir
}

# Dot-sourced (by the tests): load the functions, run nothing.
if ($MyInvocation.InvocationName -eq '.') { return }

Invoke-GlobalInstall -HomeDir $HOME -Root (Get-MainCheckout $PSScriptRoot)
