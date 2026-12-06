#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "rebase a behind or conflicting PR without asking"
# (issue #626).
#
# Sessions stopped to ask the owner whether to rebase a PR that had fallen
# behind its default branch or conflicted with it. Two gaps let them: the merge
# rule's stop list ("the PR belongs to another session or another author") read
# as covering a rebase of that PR too, and no rule said who rebases a PR that
# belongs to another session.
#
# The owner's direction: a rebase is automatic. Rebase onto the default branch,
# resolve the conflicts, re-run the tests and gates, and push with
# --force-with-lease. Hand another session's rebase to that session, and do it
# yourself when that session cannot be resumed. Never ask the user. A
# hand-applied rebase is still new authorship and needs a fresh independent
# review; a rebase that applies cleanly does not. Every stop list says it
# governs merging, not rebasing.
#
# Each assertion is scoped to the section or paragraph that states the clause,
# with line wraps collapsed, so a revert of any one file fails here and a match
# elsewhere cannot satisfy it.

BeforeAll {
    $script:RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '../../..') | Select-Object -ExpandProperty Path

    # A section is its heading line plus every line up to the next heading of
    # the same or a higher level.
    function script:Get-Section {
        param([string]$Relative, [string]$HeadingPattern)
        $lines = Get-Content -LiteralPath (Join-Path $script:RepoRoot $Relative)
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

    # One paragraph, by its bold lead-in, up to the next blank line.
    function script:Get-Paragraph {
        param([string]$Text, [string]$LeadIn)
        $m = [regex]::Match([string]$Text, "(?ms)^\*\*$LeadIn.*?(?=^\s*$|\z)")
        if ($m.Success) { return $m.Value } else { return $null }
    }

    # One top-level bullet, by its leading text, up to the next top-level
    # bullet or blank line.
    function script:Get-Bullet {
        param([string]$Text, [string]$LeadIn)
        $m = [regex]::Match([string]$Text, "(?ms)^-\s+$LeadIn.*?(?=^-\s|^\s*$|\z)")
        if ($m.Success) { return $m.Value } else { return $null }
    }

    function script:Get-Flat([string]$Text) { ([string]$Text) -replace '\s+', ' ' }
    function script:Get-WordCount([string]$Text) { @((Get-Flat $Text).Trim() -split ' ').Count }

    $script:MergeHeading  = 'Merging\s+a\s+Finished\s+PR\s+Is\s+Pre-Authorized'
    $script:RebaseHeading = 'Rebasing\s+a\s+PR\s+Is\s+Pre-Authorized'
}

Describe 'the global floor: rebase without asking (issue #626)' {
    BeforeAll {
        $script:GMerge  = Get-Section -Relative 'GLOBAL-INSTRUCTIONS.md' -HeadingPattern $script:MergeHeading
        $script:GRebase = Get-Paragraph -Text $script:GMerge -LeadIn 'Rebasing needs no approval either'
        $script:GFlat   = Get-Flat $script:GRebase
    }

    It 'has the rebase paragraph inside the merge rule' {
        $script:GRebase | Should -Not -BeNullOrEmpty
    }

    It 'stays short, because the global floor is loaded in every repository' {
        Get-WordCount $script:GRebase | Should -BeLessOrEqual 110
    }

    It 'rebases a PR that falls behind or conflicts onto the default branch, without asking' {
        $script:GFlat | Should -Match '(?i)when your PR falls behind its default branch or conflicts with it'
        $script:GFlat | Should -Match '(?i)rebase it onto the default branch and resolve the conflicts, without asking'
    }

    It 're-runs the tests and gates, then pushes with --force-with-lease' {
        $script:GFlat | Should -Match '(?i)re-run the tests and gates, then push with `--force-with-lease`'
    }

    It 'hands another session''s rebase to that session, and does it when that session cannot be resumed' {
        $script:GFlat | Should -Match '(?i)when another session''s PR blocks your work and needs a rebase, hand the rebase to that session, which has the context'
        $script:GFlat | Should -Match '(?i)if it cannot be resumed, rebase it yourself'
    }

    It 'never asks the user about a rebase' {
        $script:GFlat | Should -Match '(?i)never ask the user about a rebase'
    }

    It 'keeps hand-resolved conflicts as new authorship that needs a fresh review, and exempts a clean rebase' {
        $script:GFlat | Should -Match '(?i)conflicts resolved by hand are new authorship'
        $script:GFlat | Should -Match '(?i)they need a fresh independent review before the PR merges'
        $script:GFlat | Should -Match '(?i)a rebase that applies cleanly does not'
    }

    It 'says the stop list governs merging, not rebasing' {
        Get-Flat $script:GMerge | Should -Match '(?i)the PR belongs to someone else, or the change is outside the agreed design\. That list governs merging, not rebasing\.'
    }
}

Describe 'copilot-instructions.md: the canonical rebase rule (issue #626)' {
    BeforeAll {
        $script:CRebase = Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern $script:RebaseHeading
        $script:CFlat   = Get-Flat $script:CRebase
    }

    It 'has a Rebasing a PR Is Pre-Authorized section' {
        $script:CRebase | Should -Not -BeNullOrEmpty
    }

    It 'calls a rebase upkeep, done without asking, when the PR falls behind or conflicts' {
        $script:CFlat | Should -Match '(?i)\*\*Rebase without asking\.\*\* A rebase is upkeep, not a decision for the user'
        $script:CFlat | Should -Match '(?i)when your PR falls behind its default branch or conflicts with it'
    }

    It 'rebases onto the default branch and resolves the conflicts' {
        $script:CFlat | Should -Match '(?i)`git rebase origin/<default-branch>`'
        $script:CFlat | Should -Match '(?i)resolve the conflicts'
    }

    It 're-runs the tests and every gate the PR already passed' {
        $script:CFlat | Should -Match '(?i)re-run the tests and every gate the PR already passed'
    }

    It 'pushes with --force-with-lease, never a bare --force' {
        $script:CFlat | Should -Match '(?i)push with `git push --force-with-lease`'
        $script:CFlat | Should -Match '(?i)never use a bare `--force`'
    }

    It 'hands another session''s rebase to that session, found from its claim' {
        $script:CFlat | Should -Match '(?i)when another session''s PR blocks your work and needs a rebase, hand the rebase to that session without asking'
        $script:CFlat | Should -Match '(?i)it has the context'
        $script:CFlat | Should -Match '(?i)see \*\*Claims\*\*'
        Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern 'Claims' | Should -Not -BeNullOrEmpty
    }

    It 'does the rebase itself when that session cannot be resumed, and never asks the user' {
        $script:CFlat | Should -Match '(?i)if that session cannot be resumed, do the rebase yourself'
        $script:CFlat | Should -Match '(?i)never raise the rebase as a question for the user'
    }

    It 'keeps the review after a clean rebase, and requires a fresh one after hand-resolved conflicts' {
        $script:CFlat | Should -Match '(?i)a rebase that applies cleanly keeps the independent review the PR already has'
        $script:CFlat | Should -Match '(?i)conflicts resolved by hand do not'
        $script:CFlat | Should -Match '(?i)fresh independent review'
        $script:CFlat | Should -Match '(?i)before the PR merges'
        $script:CFlat | Should -Match '(?i)\*\*Concurrent Session Safety\*\*'
    }

    It 'says rebasing is not merging, and the stop list still governs the merge' {
        $script:CFlat | Should -Match '(?i)\*\*Rebasing is not merging\.\*\*'
        $script:CFlat | Should -Match '(?i)governs merging\. It does not stop a rebase'
        $script:CFlat | Should -Match '(?i)still governs the merge of a PR you rebased for another session'
    }

    It 'points the Merge Step stop list at the rebase rule' {
        $step = Get-Flat (Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern 'Merge\s+Step')
        $step | Should -Match '(?i)or the change is outside the approved design\. This list governs merging\. It never stops a rebase: see \*\*Rebasing a PR Is Pre-Authorized\*\*'
    }

    It 'keeps "a hand-applied rebase is new authorship" and adds that a clean rebase is not' {
        $safety = Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern 'Concurrent\s+Session\s+Safety'
        $bullet = Get-Flat (Get-Bullet -Text $safety -LeadIn '\*\*A hand-applied rebase is new authorship\.\*\*')
        $bullet | Should -Match '(?i)needs a fresh independent review, not the one the pre-rebase diff received'
        $bullet | Should -Match '(?i)a rebase that applies cleanly is not new authorship: it keeps that review'
        $bullet | Should -Match '(?i)rebasing itself needs no approval'
    }
}

Describe 'CLAUDE.md: the rebase rule beside the merge rule (issue #626)' {
    BeforeAll {
        $script:LRebase = Get-Section -Relative 'CLAUDE.md' -HeadingPattern $script:RebaseHeading
        $script:LFlat   = Get-Flat $script:LRebase
    }

    It 'has a Rebasing a PR Is Pre-Authorized section' {
        $script:LRebase | Should -Not -BeNullOrEmpty
    }

    It 'rebases a behind or conflicting PR without asking, and pushes with --force-with-lease' {
        $script:LFlat | Should -Match '(?i)when your PR falls behind its default branch or conflicts with it, rebase it onto the default branch and resolve the conflicts without asking'
        $script:LFlat | Should -Match '(?i)re-run the tests and gates, then push with `git push --force-with-lease`'
    }

    It 'hands another session''s rebase to that session, or does it when that session cannot be resumed' {
        $script:LFlat | Should -Match '(?i)hand the rebase to that session without asking'
        $script:LFlat | Should -Match '(?i)if it cannot be resumed, rebase it yourself'
        $script:LFlat | Should -Match '(?i)never raise a rebase as a question for the user'
    }

    It 'keeps hand-resolved conflicts as new authorship, and exempts a clean rebase' {
        $script:LFlat | Should -Match '(?i)rebasing is not merging'
        $script:LFlat | Should -Match '(?i)\*\*A hand-applied rebase is new authorship\*\*'
        $script:LFlat | Should -Match '(?i)fresh independent review'
        $script:LFlat | Should -Match '(?i)a rebase that applies cleanly does not'
    }

    It 'points at the canonical rule in copilot-instructions.md' {
        $script:LFlat | Should -Match ([regex]::Escape('[`.github/copilot-instructions.md`](./.github/copilot-instructions.md)'))
    }

    It 'says the merge stop list governs merging that PR, never rebasing it' {
        $merge = Get-Flat (Get-Section -Relative 'CLAUDE.md' -HeadingPattern $script:MergeHeading)
        $merge | Should -Match '(?i)the PR belongs to another session or another author -- this governs merging that PR, never rebasing it'
    }
}

Describe 'dev-loop.agent.md: rebase without asking in Phase 7 and Phase 8 (issue #626)' {

    It 'Phase 7 Step 1 rebases without asking, now and whenever the PR falls behind later' {
        $step = Get-Flat (Get-Section -Relative '.github/agents/dev-loop.agent.md' -HeadingPattern 'Step\s+1:\s+Rebase')
        $step | Should -Match '(?i)rebase \*\*without asking\*\* -- here, and whenever the PR later falls behind `main` or conflicts with it'
        $step | Should -Match '(?i)push a rebased PR branch with `git push --force-with-lease`'
        $step | Should -Match '(?i)conflicts resolved by hand are new authorship'
        $step | Should -Match '(?i)a rebase that applies cleanly keeps the earlier review'
        $step | Should -Match '(?i)\*\*Rebasing a PR Is Pre-Authorized\*\*'
    }

    It 'Phase 8 says its stop list governs merging, never rebasing' {
        $phase8 = Get-Flat (Get-Section -Relative '.github/agents/dev-loop.agent.md' -HeadingPattern 'Phase\s+8\b')
        $phase8 | Should -Match '(?i)or the change is outside the approved design\. This list governs merging, never rebasing'
    }
}

Describe 'wrap-up allows the lease push a rebase needs (issue #626)' {

    It 'its Never list still bans a force-push, except --force-with-lease after a rebase' {
        $never = Get-Section -Relative '.claude/skills/wrap-up/SKILL.md' -HeadingPattern 'Never'
        $bullet = Get-Flat (Get-Bullet -Text $never -LeadIn 'Delete unmerged work')
        $bullet | Should -Match '(?i)or force-push -- except `--force-with-lease` after rebasing a PR onto the default branch'
    }
}

Describe 'no stop list reads as covering a rebase (issue #626)' {
    # The stop list that made sessions ask about a rebase: every paragraph that
    # says "the PR belongs to another session" (or "to someone else") must also
    # say that the list governs merging.
    It '<File> qualifies every belongs-to-another stop list' -ForEach @(
        @{ File = 'GLOBAL-INSTRUCTIONS.md' }
        @{ File = 'CLAUDE.md' }
        @{ File = '.github/copilot-instructions.md' }
        @{ File = '.github/agents/dev-loop.agent.md' }
    ) {
        $raw = Get-Content -LiteralPath (Join-Path $script:RepoRoot $File) -Raw
        $paragraphs = @($raw -split '(?:\r?\n){2,}' | Where-Object { $_ -match '(?i)PR\s+belongs\s+to\s+(another\s+session|someone\s+else)' })
        $paragraphs.Count | Should -BeGreaterThan 0 -Because "$File states the merge rule's stop list"
        $offending = @($paragraphs | Where-Object { $_ -notmatch '(?i)governs\s+merging' })
        $offending | Should -BeNullOrEmpty -Because "each stop list in $File must say it governs merging, not rebasing"
    }
}
