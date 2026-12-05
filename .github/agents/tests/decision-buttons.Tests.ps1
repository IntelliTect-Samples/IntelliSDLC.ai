#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "offer each Needs-you decision as buttons" (issue #622).
#
# The owner answered each Needs-you decision by typing its number ("N3: 2"),
# which is slow, above all on a phone. Claude Code has a tool that shows a
# question with its options as clickable buttons. The owner wants every such
# choice offered that way, and also wants to type a question of their own
# instead of clicking, without using the "Other" row the tool always adds.
#
# A first test in the owner's app returned "[No preference]" for every
# question, with no typed text. So the rule also says that a skipped question,
# or one returned with no preference, is not a decision.
#
# Every assertion is scoped to the one bullet, with its line wraps collapsed,
# so a revert of the bullet fails here and a match elsewhere cannot satisfy it.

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

    $script:Reporting = Get-Section -Path $script:GlobalIns -HeadingPattern 'Reporting'
    $script:Bullet    = Get-Bullet -Text $script:Reporting -LeadIn 'Offer each Needs-you decision as buttons'
    # The bullet with its line wraps collapsed to single spaces.
    $script:Flat      = ([string]$script:Bullet) -replace '\s+', ' '
}

Describe 'the global floor offers each Needs-you decision as buttons (issue #622)' {

    It 'has the bullet in the Reporting section' {
        $script:Bullet | Should -Not -BeNullOrEmpty
    }

    # A word cap, not a line cap: re-wrapping the bullet changes its line
    # count without making it any longer.
    It 'stays short, because the global floor is loaded in every repository' {
        @($script:Flat.Trim() -split ' ').Count | Should -BeLessOrEqual 200
    }

    It 'applies when the harness has a tool that shows clickable choices, naming the Claude Code tool' {
        $script:Flat | Should -Match '(?i)when the harness has a tool that shows the user clickable choices'
        $script:Flat | Should -Match '`AskUserQuestion`'
    }

    It 'asks one question per decision, with each option a button' {
        $script:Flat | Should -Match '(?i)one question per decision, each option a button'
    }

    It 'puts the recommended option first, marked (Recommended)' {
        $script:Flat | Should -Match '(?i)the recommended option first with "\(Recommended\)" in its label'
    }

    It 'asks up to four questions in one dialog' {
        $script:Flat | Should -Match '(?i)up to four questions in one dialog'
    }

    It 'makes each question stand on its own, because the dialog can hide the report' {
        $script:Flat | Should -Match '(?i)each question stands on its own, because the dialog can hide the report'
    }

    It 'keeps the numbered Needs-you list in the report text too' {
        $script:Flat | Should -Match '(?i)keep the numbered Needs-you list in the report text too'
        $script:Flat | Should -Match '(?i)agents that have no such tool'
    }

    It 'never asks the user to type an option number when buttons are available' {
        $script:Flat | Should -Match '(?i)never ask the user to type an option number when buttons are available'
        $script:Flat | Should -Match '(?i)the text item says its buttons follow, in place of "reply N3: 2"'
    }

    It 'takes a typed chat message as the answer, or as a question to answer first' {
        $script:Flat | Should -Match '(?i)a message the user types in the chat instead is their answer, or a question to answer first'
    }

    It 'does not act on a skipped question or one returned with no preference' {
        $script:Flat | Should -Match '(?i)a skipped question, or one returned with no preference, is not a decision'
        $script:Flat | Should -Match '(?i)do not act on it, and keep the item open'
    }
}

Describe 'the Reporting section keeps its other rules beside the new bullet (issue #622)' {

    It 'still numbers report items' {
        Get-Bullet -Text $script:Reporting -LeadIn 'Number report items' | Should -Not -BeNullOrEmpty
    }

    It 'still requires every Needs-you item to stand on its own, with a recommendation' {
        $needs = Get-Bullet -Text $script:Reporting -LeadIn 'Every Needs-you item stands on its own'
        $needs | Should -Not -BeNullOrEmpty
        (([string]$needs) -replace '\s+', ' ') | Should -Match '(?i)your recommendation and why'
    }
}
