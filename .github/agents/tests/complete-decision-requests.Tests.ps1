#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "a decision request reaches the user whole" (issue #674).
#
# The self-contained rule was loaded, but a request still arrived as one line
# plus a card: neither held the facts, and a second agent shortened the item
# again when it passed it on. These tests pin the clauses that close both gaps,
# with line wraps collapsed.

BeforeDiscovery {
    $script:Files = @('GLOBAL-INSTRUCTIONS.md', '.github/copilot-instructions.md')
}

BeforeAll {
    $script:RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '../../..') | Select-Object -ExpandProperty Path

    function script:Get-Flat {
        param([string]$Path)
        (Get-Content -LiteralPath (Join-Path $script:RepoRoot $Path) -Raw) -replace '\s+', ' '
    }

    # The rule: its bold lead-in up to the next bold lead-in.
    function script:Get-WholeItemRule {
        param([string]$Path)
        [regex]::Match((Get-Flat $Path), '\*\*Put the whole (Needs-you )?item in the message, also beside a card or buttons\.\*\*.*?(?= (- )?\*\*[A-Z])').Value
    }
}

Describe '<_> keeps a Needs-you item whole (issue #674)' -ForEach $script:Files {

    BeforeAll { $script:Rule = Get-WholeItemRule $_ }

    It 'has the rule, with its reason' {
        $script:Rule | Should -MatchExactly 'The fields of a card are too short for the facts, so an item split between a card and a message loses them\.'
    }

    It 'keeps every part when the app asks for a short message or no repeat of the card' {
        $script:Rule | Should -MatchExactly '\. If the app asks for a short message, or (asks you )?not to repeat a card: shorten the other sections, and keep every part of the item\.'
    }

    It 'passes on an item from another agent in full' {
        $script:Rule | Should -MatchExactly '\. If you pass on an item from another agent or thread: send every part, with the same option numbers, not a summary, because the user may read only your message\.'
    }

    It 'fills a missing part before sending, and names one that cannot be found' {
        $script:Rule | Should -MatchExactly '\. If a part is missing from an item you write or pass on: look it up, or ask the agent that knows, before you send it\. If you cannot get it: say in the item what is unknown\.'
    }
}

Describe 'what an item carries includes the state, the risk and the way back (issue #674)' {

    It 'the global floor' {
        $flat = Get-Flat 'GLOBAL-INSTRUCTIONS.md'
        $flat | Should -MatchExactly '- what the thing is, what it is for and how it stands today, with exact names'
        $flat | Should -MatchExactly '- what is being decided, why it came up and why it needs the user;'
        $flat | Should -MatchExactly '- the options, numbered \*\*1\*\*, \*\*2\*\* and so on: what each does, what it can cost or break, and whether it can be undone, with the exact command'
    }

    It 'the canonical section' {
        $flat = Get-Flat '.github/copilot-instructions.md'
        $flat | Should -MatchExactly 'what the thing is, what it is for and how it stands today, with exact names; why the decision came up; and why the session cannot settle it alone\.'
        $flat | Should -MatchExactly 'what it can cost or break, and whether it can be undone\. For an action'
    }

    It 'the CLAUDE.md summary' {
        $flat = Get-Flat 'CLAUDE.md'
        $flat | Should -MatchExactly 'how the thing stands today, with exact names; the options, numbered \*\*1\*\*, \*\*2\*\* and so on: what each does, what it can cost or break, and whether it can be undone, with the exact command'
        $flat | Should -MatchExactly 'A card or buttons do not replace the item: the message still carries every part, also when the app asks for a short message\. An item passed on from another agent or thread keeps every part too, with the same option numbers\.'
    }

    It 'the Needs you row of the summary format' {
        Get-Flat '.github/copilot-instructions.md' | Should -MatchExactly 'the current state, the numbered options with their risks and whether each can be undone, the recommendation, and how to answer\.'
    }

    It 'the /wrap-up skill, which ships where these files may be absent' {
        $flat = Get-Flat '.claude/skills/wrap-up/SKILL.md'
        $flat | Should -MatchExactly 'what it is, how it stands today and why it needs the owner, in plain words; the numbered options, what each can cost or break, and whether it can be undone, with the exact command'
        $flat | Should -MatchExactly 'Write the whole item in the message, also when buttons or a card carry the choice\.'
    }
}
