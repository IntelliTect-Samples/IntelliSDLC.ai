#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "offer each Needs-you decision as buttons" (issue #622).
#
# The owner answered each Needs-you decision by typing its number ("N3: 2"),
# which is slow, above all on a phone. Claude Code has a tool that shows a
# question with its options as clickable buttons. The owner wants every such
# choice offered that way, and also wants to type a question of their own
# instead of clicking, without using the "Other" row the tool always adds.
# The owner also asked that the questions not hold up other work.
#
# A first test in the owner's app returned "[No preference]" for every
# question, with no typed text: the owner had skipped them, and on a phone the
# dialog hid the chat box. So the rule says that a skipped question is not a
# decision, and what to do next.
#
# The rule is two bullets in the global floor's Reporting section: when and
# how to ask, and how to keep the text list and handle a typed or skipped
# answer. The independent review (Fable 5.2) found that substring matches let
# a negated clause pass ("Do not keep the numbered ..."), so each clause is
# matched case-sensitively from the start of its sentence. The per-repo rule
# says how to answer is "reply N3: 2"; it now points at the buttons too, and a
# parity test pins that.
#
# #632: on the phone the owner could not always type an answer at the prompt,
# and none of the offered options fit. Every question now ends with an
# "Answer in my own words" option, so buttons hold two to three real choices.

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

    $script:Reporting = Get-Section -Path $script:GlobalIns -HeadingPattern 'Reporting'
    $script:Ask       = Get-Bullet -Text $script:Reporting -LeadIn 'Offer each Needs-you decision as buttons'
    $script:Keep      = Get-Bullet -Text $script:Reporting -LeadIn 'Keep the text list, and respect a typed or skipped answer'
    $script:AskFlat   = Get-Flat $script:Ask
    $script:KeepFlat  = Get-Flat $script:Keep
}

Describe 'the global floor: offer each Needs-you decision as buttons (issue #622)' {

    It 'has the bullet in the Reporting section' {
        $script:Ask | Should -Not -BeNullOrEmpty
    }

    It 'stays short, because the global floor is loaded in every repository' {
        Get-WordCount $script:Ask | Should -BeLessOrEqual 200
    }

    It 'applies when a user is present and the harness has a clickable-choice tool, naming the Claude Code tool' {
        $script:AskFlat | Should -MatchExactly 'when a user is present and the harness has a tool that shows clickable choices'
        $script:AskFlat | Should -MatchExactly '`AskUserQuestion`'
    }

    It 'opens no dialog in an unattended run or a subagent' {
        $script:AskFlat | Should -MatchExactly '\. Not in an unattended run or a subagent: there, the text list is the whole answer\.'
    }

    It 'writes the report first, and asks only once independent work is done or running in the background' {
        $script:AskFlat | Should -MatchExactly '\. Write the report first\. Then ask through the tool, once any work that does not depend on the answers is done or running in the background\.'
    }

    It 'asks one question per decision, each option a button, with the item number in the question' {
        $script:AskFlat | Should -MatchExactly '\. Ask one question per decision, each option a button, with the item number \(`N3`\) in the question\.'
    }

    It 'puts the recommended option first, marked (Recommended)' {
        $script:AskFlat | Should -MatchExactly '\. Put the recommended option first, with "\(Recommended\)" in its label\.'
    }

    It 'asks up to four questions in one dialog, and the next four in a new dialog after each is answered' {
        $script:AskFlat | Should -MatchExactly '\. Ask up to four questions in one dialog, and the next four in a new dialog after each dialog is answered\.'
    }

    It 'ends every question with an own-words option, because some surfaces show no free-text row (issue #632)' {
        $script:AskFlat | Should -MatchExactly '\. Make the last option of every question "Answer in my own words", because some surfaces, such as the phone app, show no free-text row\.'
    }

    It 'uses buttons only for a choice between two and three options, so the own-words option fits' {
        $script:AskFlat | Should -MatchExactly '\. Use buttons only for a choice between two and three options, so that option fits in the tool''s four; an item that is a command to run, a typed value, or more than three options stays text only\.'
    }

    It 'makes each question stand on its own, because the dialog can hide the report' {
        $script:AskFlat | Should -MatchExactly '\. Each question stands on its own, because the dialog can hide the report\.'
    }
}

Describe 'the global floor: keep the text list, and respect a typed or skipped answer (issue #622)' {

    It 'has the bullet in the Reporting section' {
        $script:Keep | Should -Not -BeNullOrEmpty
    }

    It 'stays short, because the global floor is loaded in every repository' {
        Get-WordCount $script:Keep | Should -BeLessOrEqual 200
    }

    It 'keeps the numbered Needs-you list in the report text, as the record' {
        $script:KeepFlat | Should -MatchExactly '\.\*\* Keep the numbered Needs-you list in the report text too, as the record, and so the user can still reply by item number in chat\.'
    }

    It 'never asks for a typed option number when buttons are available, and says the buttons follow' {
        $script:KeepFlat | Should -MatchExactly '\. Never ask the user to type an option number when buttons are available: the text item says its buttons follow, in place of "reply N3: 2"\.'
    }

    It 'asks for the answer in chat when the user picks the own-words option (issue #632)' {
        $script:KeepFlat | Should -MatchExactly '\. When the user picks "Answer in my own words", ask for the answer in chat and wait for it\.'
        $script:KeepFlat | Should -Not -Match '"Other" row'
    }

    It 'takes a typed chat message as the answer, or as a question to answer first' {
        $script:KeepFlat | Should -MatchExactly '\. A message the user types in the chat instead is their answer, or a question to answer first\.'
    }

    # Owner, 2026-12-05: "if I skip, that means I'm not ready to answer that
    # question yet. ask me again later". On a phone the dialog hides the chat
    # box, so skipping is the only way to defer.
    It 'treats a skip as "not ready yet": no decision, keep the item open, ask again in the next report' {
        $script:KeepFlat | Should -MatchExactly '\. A skipped question, or one returned with no preference, means the user is not ready yet\. It is not a decision: do not act on it\. Keep the item open\. Do not ask it again in the same turn; ask it again with buttons in the next report, until it is answered\.'
    }
}

Describe 'every rule that says how to answer points at the buttons (issue #622)' {

    It 'the global Needs-you bullet' {
        $needs = Get-Flat (Get-Bullet -Text $script:Reporting -LeadIn 'Every Needs-you item stands on its own')
        $needs | Should -MatchExactly '\("reply N3: 2", or its buttons -- next bullet\)'
    }

    It 'the canonical Self-Contained Needs-You Items section' {
        $section = Get-Flat (Get-Section -Path (Join-Path $script:RepoRoot '.github/copilot-instructions.md') -HeadingPattern 'Self-Contained\s+Needs-You\s+Items')
        $section | Should -MatchExactly 'when the harness shows clickable choices, a note that its buttons follow \(see \*\*Offer each Needs-you decision as buttons\*\* in `GLOBAL-INSTRUCTIONS\.md`\)'
    }

    It 'the CLAUDE.md summary' {
        $section = Get-Flat (Get-Section -Path (Join-Path $script:RepoRoot 'CLAUDE.md') -HeadingPattern 'Task\s+Complete\s+Summaries')
        $section | Should -MatchExactly 'how to answer \(`N3: 2`, or a note that its buttons follow where the harness shows clickable choices\)'
    }
}

Describe 'the Reporting section keeps its other rules beside the new bullets (issue #622)' {

    It 'still numbers report items' {
        Get-Bullet -Text $script:Reporting -LeadIn 'Number report items' | Should -Not -BeNullOrEmpty
    }

    It 'still requires every Needs-you item to stand on its own, with a recommendation' {
        $needs = Get-Bullet -Text $script:Reporting -LeadIn 'Every Needs-you item stands on its own'
        $needs | Should -Not -BeNullOrEmpty
        (Get-Flat $needs) | Should -Match '(?i)your recommendation and why'
    }
}
