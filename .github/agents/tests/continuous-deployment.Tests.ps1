#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "merge and deploy continuously" (issue #670).
#
# Merging a finished PR was pre-authorized, but nothing covered deployment, so
# a session stopped to ask whenever the merge also updated a live service.
# These tests pin each clause of the rule in the global rules and in CLAUDE.md,
# and the pointers to it at the other places where a session decides to merge.

BeforeAll {
    $script:RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '../../..') | Select-Object -ExpandProperty Path

    # A section is its heading line plus every line up to the next heading of
    # the same or a higher level.
    function Get-Section {
        param([string]$File, [string]$HeadingPattern)
        $lines = Get-Content -LiteralPath (Join-Path $script:RepoRoot $File)
        $start = -1; $level = 0
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match "^(#{1,6})\s+$HeadingPattern") {
                $start = $i; $level = $Matches[1].Length; break
            }
        }
        if ($start -lt 0) { return $null }
        $end = $lines.Count
        for ($j = $start + 1; $j -lt $lines.Count; $j++) {
            if ($lines[$j] -match '^(#{1,6})\s' -and $Matches[1].Length -le $level) { $end = $j; break }
        }
        return ($lines[$start..($end - 1)]) -join "`n"
    }
}

Describe '<File> makes deployment continuous' -ForEach @(
    @{ File = 'GLOBAL-INSTRUCTIONS.md' }
    @{ File = 'CLAUDE.md' }
) {
    BeforeAll { $script:Text = Get-Section -File $File -HeadingPattern 'Deployment\s+Is\s+Continuous' }

    It 'covers the deployment with the approval of the merge, without asking' {
        $script:Text | Should -Match '(?i)approval\s+to\s+merge\s+also\s+covers\s+the\s+deployment'
        $script:Text | Should -Match '(?i)without\s+asking'
        $script:Text | Should -Match '(?i)the\s+user\s+owns\s+or\s+maintains'
    }

    It 'says that a live service or a restart is not a reason to ask' {
        $script:Text | Should -Match '(?i)live\s+service,\s+a\s+restart\s+or\s+a\s+brief\s+interruption\s+is\s+not\s+a\s+reason\s+to\s+ask'
    }

    It 'covers a merge that deploys, a separate step, and no documented deployment' {
        $script:Text | Should -Match '(?i)If\s+the\s+merge\s+deploys\s+by\s+itself:'
        $script:Text | Should -Match '(?i)If\s+the\s+repository\s+documents\s+a\s+separate\s+deployment\s+step:'
        $script:Text | Should -Match '(?i)If\s+it\s+documents\s+no\s+deployment:\s+stop\s+after\s+the\s+merge'
    }

    It 'checks the result, and restores the earlier version when it failed' {
        $script:Text | Should -Match '(?i)health\s+check'
        $script:Text | Should -Match '(?i)If\s+it\s+failed:'
        $script:Text | Should -Match '(?i)rollback'
        $script:Text | Should -Match '(?i)revert'
    }

    It 'lets only the project''s committed instructions or the user make deployment timed' {
        $script:Text | Should -Match '(?i)committed\s+instructions,\s+or\s+the\s+user,\s+say\s+that\s+deployment\s+is\s+timed'
        $script:Text | Should -Match '`## Deployment`'
        $script:Text | Should -Match '(?i)Without\s+such\s+a\s+statement,\s+deployment\s+is\s+continuous'
    }

    It 'holds the merge of a timed project only when the merge itself deploys' {
        $script:Text | Should -Match '(?i)If\s+the\s+merge\s+itself\s+deploys:\s+hold\s+the\s+merge'
        $script:Text | Should -Match '(?i)Otherwise:\s+merge,\s+and\s+hold\s+only\s+the\s+deployment'
        $script:Text | Should -Match '(?i)Needs\s+you'
    }

    It 'does not work around a platform safety check' {
        $script:Text | Should -Match '(?i)safety\s+check\s+blocks\s+the\s+merge\s+or\s+the\s+deployment:\s+do\s+not\s+work\s+around\s+it'
    }
}

Describe '<File> makes unit tests in CI a condition of the merge' -ForEach @(
    @{ File = 'GLOBAL-INSTRUCTIONS.md' }
    @{ File = 'CLAUDE.md' }
) {
    BeforeAll { $script:Text = Get-Section -File $File -HeadingPattern 'Merging\s+a\s+Finished\s+PR\s+Is\s+Pre-Authorized' }

    It 'names the unit tests in the CI gate' {
        $script:Text | Should -Match '(?i)CI\s+runs\s+the\s+unit\s+tests'
    }

    It 'says what to do for each kind of repository without them' {
        $script:Text | Should -Match '(?i)When\s+CI\s+runs\s+no\s+unit\s+tests'
        $script:Text | Should -Match '(?i)add\s+them\s+to\s+CI\s+first'
        $script:Text | Should -Match '(?i)has\s+no\s+unit\s+tests\s+yet:'
        $script:Text | Should -Match '(?i)holds\s+no\s+code\s+to\s+test'
        $script:Text | Should -Match '(?i)cannot\s+add\s+them:\s+do\s+not\s+merge'
    }

    It 'still requires the independent review' {
        $script:Text | Should -Match '(?i)independent\s+review'
    }
}

Describe 'every other merge checkpoint carries the rule' {
    It '<File> <Heading> requires unit tests in CI and points at the canonical rule' -ForEach @(
        @{ File = '.github/copilot-instructions.md';     Heading = 'Merge\s+Step' }
        @{ File = '.github/agents/dev-loop.agent.md';    Heading = 'Phase\s+8\b' }
        @{ File = '.claude/skills/wrap-up/SKILL.md';     Heading = 'Step\s+2\b' }
    ) {
        $text = Get-Section -File $File -HeadingPattern $Heading
        $text | Should -Match '(?i)CI\s+runs\s+the\s+unit\s+tests'
        $text | Should -Match '(?i)\*\*Deployment\s+Is\s+Continuous\*\*'
        $text | Should -Match '(?i)timed'
    }

    It 'the project template has a Deployment section that shows how to opt out' {
        $text = Get-Section -File '.github/instructions/project.instructions.md.template' -HeadingPattern 'Deployment\s*$'
        $text | Should -Match '(?i)Deployment\s+is\s+timed:'
        $text | Should -Match '(?i)leave\s+(it|this\s+section)\s+empty'
    }
}
