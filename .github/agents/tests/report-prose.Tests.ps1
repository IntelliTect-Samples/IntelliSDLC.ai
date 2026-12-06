#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "write report prose about 80% of the way to ASD-STE100"
# (issue #617).
#
# Reports, Needs-you items, PR bodies and hand-off comments were slow to read:
# long sentences, the passive voice, and one person called "the user" in one
# file and "the owner" in the next. The global floor said nothing about prose
# style. The owner adopted Karpathy's suggestion -- ask for prose "80% of the
# way to ASD-STE100", the controlled English of aircraft maintenance manuals --
# as a trial rule in the global floor's Reporting section.
#
# The owner set one condition: the style rule must not erode the report's
# structure. The R/A/N numbers stay, and so do the options and the
# recommendation in every Needs-you item. That clause is pinned here, beside the
# style clauses, so a later edit that trims the bullet cannot drop it unnoticed.
#
# Every assertion is scoped to the one bullet, with its line wraps collapsed,
# so a revert of the bullet fails here and a match elsewhere in the file cannot
# satisfy it.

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
    $script:Bullet    = Get-Bullet -Text $script:Reporting -LeadIn 'Write prose about 80% of the way to ASD-STE100'
    # The bullet with its line wraps collapsed to single spaces.
    $script:Flat      = ([string]$script:Bullet) -replace '\s+', ' '
}

Describe 'the global floor asks for report prose about 80% of the way to ASD-STE100 (issue #617)' {

    It 'has the bullet in the Reporting section' {
        $script:Bullet | Should -Not -BeNullOrEmpty
    }

    # A word cap, not a line cap: re-wrapping the bullet changes its line
    # count without making it any longer.
    It 'stays short, because the global floor is loaded in every repository' {
        @($script:Flat.Trim() -split ' ').Count | Should -BeLessOrEqual 200
    }

    It 'names the prose it covers: reports, Needs-you items, PR and issue bodies, hand-off comments' {
        $script:Flat | Should -Match '(?i)when a person reads it, such as reports'
        $script:Flat | Should -Match '(?i)explanations'
        $script:Flat | Should -Match '(?i)Needs-you items'
        $script:Flat | Should -Match '(?i)PR and issue bodies'
        $script:Flat | Should -Match '(?i)hand-off comments'
        $script:Flat | Should -Match '(?i)review findings'
    }

    It 'asks for one instruction per sentence, verb first' {
        $script:Flat | Should -Match '(?i)one instruction per sentence, verb first'
    }

    It 'caps a sentence that instructs at 20 words and one that describes at 25' {
        $script:Flat | Should -Match '(?i)a sentence that instructs to 20 words or fewer'
        $script:Flat | Should -Match '(?i)a sentence that describes to 25'
    }

    It 'asks for the active voice' {
        $script:Flat | Should -Match '(?i)active voice'
    }

    It 'asks for one term for one thing, with no rotated synonyms' {
        $script:Flat | Should -Match '(?i)one term for one thing'
        $script:Flat | Should -Match '(?i)never rotate synonyms'
    }

    It 'asks for a verb, not a noun made from one' {
        $script:Flat | Should -Match '(?i)use a verb, not a noun made from one'
    }

    It 'puts three or more parallel points in a list' {
        $script:Flat | Should -Match '(?i)put three or more parallel points in a list'
    }

    It 'keeps every hedge that carries meaning' {
        $script:Flat | Should -Match '(?i)keep every hedge that carries meaning'
        $script:Flat | Should -Match '(?i)"may have failed" stays "may have failed"'
    }

    It 'keeps the other 20% for meaning and never drops a fact to shorten a sentence' {
        $script:Flat | Should -Match '(?i)other 20% is for meaning'
        $script:Flat | Should -Match '(?i)never drop a fact'
    }

    It 'keeps the report structure: the R/A/N/Q numbers, and the options and recommendation in every Needs-you item' {
        $script:Flat | Should -Match '(?i)shapes sentences, not structure'
        $script:Flat | Should -Match '`R`/`A`/`N`/`Q` numbers'
        # The whole clause, through "stay.", so "need not stay" fails here.
        $script:Flat | Should -Match '(?i)the options and the recommendation in every Needs-you item, stay\.'
    }

    It 'excludes code, commands, quoted output, and text a person publishes or sends as their own' {
        $script:Flat | Should -Match '(?i)do not apply it to code, commands or quoted output'
        $script:Flat | Should -Match '(?i)do not apply it to text a person publishes or sends as their own'
    }
}

Describe 'the Reporting section keeps its structure rules beside the new bullet (issue #617)' {

    It 'still numbers report items' {
        Get-Bullet -Text $script:Reporting -LeadIn 'Number report items' | Should -Not -BeNullOrEmpty
    }

    It 'still requires every Needs-you item to stand on its own, with a recommendation' {
        $needs = Get-Bullet -Text $script:Reporting -LeadIn 'Every Needs-you item stands on its own'
        $needs | Should -Not -BeNullOrEmpty
        (([string]$needs) -replace '\s+', ' ') | Should -Match '(?i)your recommendation and why'
    }
}
