#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "check every change, then have another agent verify the
# work" (issue #618).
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
# change, and have a background agent verify the work when it is done. These
# tests pin each clause of that rule in the global floor, scoped to its one
# bullet with line wraps collapsed, so a revert of any clause fails here.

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

    $script:HowWork = Get-Section -Path $script:GlobalIns -HeadingPattern 'How\s+Work\s+Gets\s+Done'
    $script:Bullet  = Get-Bullet -Text $script:HowWork -LeadIn 'Evidence over claims'
    # The bullet with its line wraps collapsed to single spaces.
    $script:Flat    = ([string]$script:Bullet) -replace '\s+', ' '
}

Describe 'the global floor: check every change, then have another agent verify the work (issue #618)' {

    It 'keeps the Evidence over claims bullet in How Work Gets Done' {
        $script:Bullet | Should -Not -BeNullOrEmpty
    }

    It 'stays short, because the global floor is loaded in every repository' {
        @($script:Bullet.TrimEnd() -split "`n").Count | Should -BeLessOrEqual 14
    }

    It 'says what the rule is in its lead-in' {
        $script:Flat | Should -Match '(?i)check every change, then have another agent verify the work'
    }

    It 'requires a way to check the work, and names concrete checks' {
        $script:Flat | Should -Match '(?i)have a way to check the work'
        $script:Flat | Should -Match '(?i)a test, a build, a run, a screenshot'
    }

    It 'checks after every change and reads the real output' {
        $script:Flat | Should -Match '(?i)use it after every change'
        $script:Flat | Should -Match '(?i)read the real output'
    }

    It 'builds a check when none exists, or says the work is unverified' {
        $script:Flat | Should -Match '(?i)if no check exists, build one'
        $script:Flat | Should -Match '(?i)say in the report that the work is unverified'
    }

    It 'starts a verifier agent in the background when the work is done, before the report' {
        $script:Flat | Should -Match '(?i)when a task that changed or produced something is done'
        $script:Flat | Should -Match '(?i)before you report it'
        $script:Flat | Should -Match '(?i)start a verifier agent in the background'
    }

    It 'says what a background verifier is in Claude Code and in another engine' {
        $script:Flat | Should -Match '(?i)in Claude Code, a subagent run in the background'
        $script:Flat | Should -Match '(?i)in another engine, its own subagent or a new session'
    }

    It 'gives the verifier the request and the result, not the reasoning' {
        $script:Flat | Should -Match '(?i)give it the request and the result, not your reasoning'
    }

    It 'has the verifier run the checks itself and compare the result with the request' {
        $script:Flat | Should -Match '(?i)runs the checks itself'
        $script:Flat | Should -Match '(?i)compares the result with the request'
    }

    It 'picks the verifier model as Independent Review does, and that section exists' {
        $script:Flat | Should -Match '(?i)choose as \*\*Independent Review\*\* does'
        Get-Section -Path $script:GlobalIns -HeadingPattern 'Independent\s+Review' | Should -Not -BeNullOrEmpty
    }

    It 'lets one agent review a PR diff and run the checks' {
        $script:Flat | Should -Match '(?i)on a PR, one agent can review the diff and run the checks'
    }

    It 'triages the findings, fixes the accepted ones, then reports what it checked and found' {
        $script:Flat | Should -Match '(?i)triage its findings'
        $script:Flat | Should -Match '(?i)fix the accepted ones'
        $script:Flat | Should -Match '(?i)report what it checked and what it found'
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
