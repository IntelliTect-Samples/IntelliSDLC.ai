#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "check every change, then have another agent verify the
# finished work" (issue #618).
#
# The global floor said "Evidence over claims. Verify before declaring
# success" and nothing about how. Two gaps followed. An agent with no test,
# build, run or screenshot to check against "verified" its work by re-reading
# it. And the agent that did the work also judged it, in the same context, so
# it tended to confirm its own conclusions; the independent review covers a
# PR diff, but not other finished work, and it reads the diff rather than
# running the result.
#
# The owner's direction: give the agent a feedback loop, use it on every
# change, and have a background agent verify the work when it is done. The
# rule is two bullets in How Work Gets Done: one for the per-change check, one
# for the verifier.
#
# The independent review of the first draft (Fable 5.2) found four gaps, now
# pinned here: the report waits for the verifier's findings; an agent that
# cannot start one says so; a verifier, reviewer or delegated subagent does not
# start its own, so the rule cannot recurse; and the scope names deliverables,
# however small. It also found that the Precedence paragraph could be read as
# switching a floor-only rule off in a repository that pulled IntelliSDLC.ai;
# that paragraph now keeps any floor rule the repository does not cover.
#
# Every assertion is scoped to its bullet, with line wraps collapsed, so a
# revert of a clause fails here and a match elsewhere cannot satisfy it.

BeforeAll {
    $script:RepoRoot  = Resolve-Path (Join-Path $PSScriptRoot '../../..') | Select-Object -ExpandProperty Path
    $script:GlobalIns = Join-Path $script:RepoRoot 'GLOBAL-INSTRUCTIONS.md'

    # A section is its heading line plus every line up to the next heading of
    # the same or a higher level.
    function script:Get-Section {
        param([string]$Path, [string]$HeadingPattern)
        $lines = Get-Content -LiteralPath $Path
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

    # One top-level bullet of a markdown list, by its bold lead-in, up to the
    # next top-level bullet or blank line.
    function script:Get-Bullet {
        param([string]$Text, [string]$LeadIn)
        $m = [regex]::Match([string]$Text, "(?ms)^-\s+\*\*$LeadIn.*?(?=^-\s|^\s*$|\z)")
        if ($m.Success) { return $m.Value } else { return $null }
    }

    function script:Get-Flat([string]$Text) { ([string]$Text) -replace '\s+', ' ' }
    function script:Get-WordCount([string]$Text) { @((Get-Flat $Text).Trim() -split ' ').Count }

    $script:HowWork   = Get-Section -Path $script:GlobalIns -HeadingPattern 'How\s+Work\s+Gets\s+Done'
    $script:Check     = Get-Bullet -Text $script:HowWork -LeadIn 'Evidence over claims -- check every change'
    $script:Verify    = Get-Bullet -Text $script:HowWork -LeadIn 'Have another agent verify the finished work'
    $script:CheckFlat = Get-Flat $script:Check
    $script:VerFlat   = Get-Flat $script:Verify

    # The Precedence paragraph: from its bold label to the next blank line.
    $script:Precedence = Get-Flat ([regex]::Match((Get-Content -Raw -LiteralPath $script:GlobalIns), '(?ms)^\*\*Precedence\.\*\*.*?(?=^\s*$)').Value)
}

Describe 'the global floor: check every change (issue #618)' {

    It 'has the Evidence over claims bullet, now named for the per-change check' {
        $script:Check | Should -Not -BeNullOrEmpty
    }

    It 'stays short, because the global floor is loaded in every repository' {
        Get-WordCount $script:Check | Should -BeLessOrEqual 60
    }

    It 'requires a way to check the work, and names concrete checks' {
        $script:CheckFlat | Should -Match '(?i)have a way to check the work'
        $script:CheckFlat | Should -Match '(?i)a test, a build, a run, a screenshot'
    }

    It 'checks after every change and reads the real output' {
        $script:CheckFlat | Should -Match '(?i)use it after every change'
        $script:CheckFlat | Should -Match '(?i)read the real output'
    }

    It 'builds a check when none exists, or says the work is unverified' {
        $script:CheckFlat | Should -Match '(?i)if no check exists, build one'
        $script:CheckFlat | Should -Match '(?i)say in the report that the work is unverified'
    }
}

Describe 'the global floor: have another agent verify the finished work (issue #618)' {

    It 'has the verifier bullet in How Work Gets Done' {
        $script:Verify | Should -Not -BeNullOrEmpty
    }

    It 'stays short, because the global floor is loaded in every repository' {
        Get-WordCount $script:Verify | Should -BeLessOrEqual 200
    }

    It 'covers a task that changed files or produced a deliverable, however small' {
        $script:VerFlat | Should -Match '(?i)when a task that changed files or produced a deliverable'
        $script:VerFlat | Should -Match '(?i)code, configuration, a document, an analysis'
        $script:VerFlat | Should -Match '(?i)is done, however small'
    }

    It 'starts a verifier agent in the background' {
        $script:VerFlat | Should -Match '(?i)start a verifier agent in the background'
    }

    It 'says what a background verifier is in Claude Code and in another engine' {
        $script:VerFlat | Should -Match '(?i)in Claude Code, a subagent run in the background'
        $script:VerFlat | Should -Match '(?i)in another engine, its own subagent or a new session'
    }

    It 'gives the verifier the request and the result, not the reasoning' {
        $script:VerFlat | Should -Match '(?i)give it the request and the result, not your reasoning'
    }

    It 'has the verifier run the checks itself and compare the result with the request' {
        $script:VerFlat | Should -Match '(?i)runs the checks itself'
        $script:VerFlat | Should -Match '(?i)compares the result with the request'
    }

    It 'picks the verifier model as Independent Review does, and that section exists' {
        $script:VerFlat | Should -Match '(?i)choose its model as \*\*Independent Review\*\* does'
        Get-Section -Path $script:GlobalIns -HeadingPattern 'Independent\s+Review' | Should -Not -BeNullOrEmpty
    }

    It 'accepts a same-model verifier off a PR when no other model is offered' {
        # Scoped to off-PR work: on a PR, Independent Review still requires a
        # different model, and this clause must not be read as relaxing it.
        $script:VerFlat | Should -Match '(?i)off a PR, a same-model verifier still counts when no other is offered'
    }

    It 'lets the independent reviewer of a PR be the verifier when it also runs the checks' {
        $script:VerFlat | Should -Match '(?i)on a PR, the independent reviewer can be the verifier if it also runs the checks'
    }

    It 'waits for the verifier''s findings before the final report' {
        $script:VerFlat | Should -Match '(?i)finish other work while it runs, but wait for its findings before the final report'
    }

    It 'triages the findings, fixes the accepted ones, and re-runs its own checks with no second verifier' {
        $script:VerFlat | Should -Match '(?i)triage them, fix the accepted ones and re-run your own checks'
        $script:VerFlat | Should -Match '(?i)no second verifier'
    }

    It 'reports what the verifier checked and what it found' {
        $script:VerFlat | Should -Match '(?i)report what it checked and what it found'
    }

    It 'stops recursion: a verifier, a reviewer or a delegated subagent does not start its own' {
        $script:VerFlat | Should -Match '(?i)a verifier, a reviewer or a delegated subagent does not start its own'
        $script:VerFlat | Should -Match '(?i)the agent that owns the task does'
    }

    It 'says so in the report when no verifier can be started' {
        $script:VerFlat | Should -Match '(?i)if you cannot start one, say in the report that the work was not independently verified'
    }
}

Describe 'How Work Gets Done keeps its other rules beside the change (issue #618)' {

    It 'still requires behavior-first testing' {
        Get-Bullet -Text $script:HowWork -LeadIn 'Behavior-first testing' | Should -Not -BeNullOrEmpty
    }

    It 'still requires simplicity and systematic debugging' {
        Get-Bullet -Text $script:HowWork -LeadIn 'Simplicity' | Should -Not -BeNullOrEmpty
        Get-Bullet -Text $script:HowWork -LeadIn 'Systematic debugging' | Should -Not -BeNullOrEmpty
    }
}

Describe 'Precedence keeps a floor rule the repository does not cover (issue #618)' {

    It 'still yields to a pulled repository''s stricter version' {
        $script:Precedence | Should -Match '(?i)carries a longer, stricter version of most of these rules'
    }

    It 'follows any rule here that the repository does not cover' {
        $script:Precedence | Should -Match '(?i)follow any rule here that it does not cover'
    }
}
