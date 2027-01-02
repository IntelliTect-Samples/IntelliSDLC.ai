#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for numbering the items in an end-of-turn report
# (issues #509, #523).
#
# A user answering a report could not point at one item ("re 3"), and open
# questions were lost across a multi-turn iteration because they were
# unnumbered bullets. The owner-approved scheme: a section letter plus a number
# (R Results, A Assumptions, N Needs you); N numbers are stable for the whole
# session -- never reused, re-listed while open, moved to Closed when answered;
# R and A (and, since #636, Q) restart in each end-of-turn report; no report.item numbering; other
# lists get plain numbers. The Results list is distinct from the single-item
# Result display, which is not R-numbered. These tests pin each clause, scoped
# to the section that states it, so a revert of either file fails here.
#
# #523: the rule was attached to the task-complete summary format, so it was
# silently dropped when a harness-level output style imposed its own report
# layout -- a layout that lives in personal machine configuration and cannot be
# reached from any repository. The rule now binds the report itself, names the
# imposed-layout case, and requires an honest note when a layout cannot carry
# the numbers.
#
# #604: numbered Needs-you items still arrived as a number plus a handle
# ("N4. #212 -- approve?"), and a re-listed one shrank to "N4 (unchanged)", so
# the owner had to scroll back, open the issue, or search to learn what was
# asked. Every N item must now stand on its own -- what is being decided and why
# it needs the user, the options, the recommendation, and how to answer -- and
# a re-listed item repeats all of it. Pinned in the canonical subsection, its
# pointers, the worked example, CLAUDE.md and the global floor.
#
# #606: the exact commands a report hands the owner arrived one block per
# command -- the desktop app's own default -- so the owner copied and pasted each
# one, and a failure part-way through went unnoticed. The preference had been
# saved only to per-project memory, so it never reached other repositories or
# machines. The global floor now says: all of them in one block, stop at the
# first failure, ask before each command when not all may be wanted, and launch
# an elevated part from inside the same block.
#
# #628: the owner does not read code by default, so a permission ask or a
# question about running something must describe it -- admin or not, machine,
# account, one bullet per action, each condition laid out -- with the code
# collapsed. A block meant for one computer checks the computer and account in
# code. Elevation moved from a separate admin window that waits for Enter to
# Windows sudo in inline mode, in the same window, for the admin steps only
# (files created elevated under C:\ProgramData became read-only to the owner).
# The separate admin window stays as the fallback when sudo is declined.

BeforeAll {
    $script:RepoRoot   = Resolve-Path (Join-Path $PSScriptRoot '..\..\..\') | Select-Object -ExpandProperty Path
    $script:ClaudeMd   = Join-Path $script:RepoRoot 'CLAUDE.md'
    $script:CopilotIns = Join-Path $script:RepoRoot '.github/copilot-instructions.md'
    $script:GlobalIns  = Join-Path $script:RepoRoot 'GLOBAL-INSTRUCTIONS.md'

    # A section is its heading line plus every line up to the next heading of
    # the same or a higher level.
    function Get-Section {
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

    $script:Format    = Get-Section -Path $script:CopilotIns -HeadingPattern 'Task\s+Complete\s+Summary\s+Format'
    $script:Numbering = Get-Section -Path $script:CopilotIns -HeadingPattern 'Numbering\s+Report\s+Items'
    $script:ClaudeSec = Get-Section -Path $script:ClaudeMd   -HeadingPattern 'Task\s+Complete\s+Summaries'
    $script:Standalone = Get-Section -Path $script:CopilotIns -HeadingPattern 'Self-Contained\s+Needs-You\s+Items'
    $script:GlobalRep  = Get-Section -Path $script:GlobalIns  -HeadingPattern 'Reporting'
    $script:GlobalRun  = Get-Section -Path $script:GlobalIns  -HeadingPattern 'Commands\s+You\s+Run\s+or\s+Hand\s+to\s+the\s+User'
    # Its own section, because one session-start output holds one section at most.
    $script:GlobalRun += "`n" + (Get-Section -Path $script:GlobalIns -HeadingPattern 'Building\s+a\s+Command\s+Block')

    # One field-table row, by field name.
    function Get-FieldRow {
        param([string]$Section, [string]$Field)
        $m = [regex]::Match($Section, "(?m)^\|\s*\*\*$Field\*\*\s*\|[^\r\n]*")
        if ($m.Success) { return $m.Value } else { return $null }
    }

    # One top-level bullet of a markdown list, by its bold lead-in, up to the
    # next top-level bullet or blank line.
    function Get-Bullet {
        param([string]$Text, [string]$LeadIn)
        $m = [regex]::Match([string]$Text, "(?ms)^-\s+\*\*$LeadIn.*?(?=^-\s|^\s*$|\z)")
        if ($m.Success) { return $m.Value } else { return $null }
    }

    # The worked example's open Needs-you item (N2; N1 is shown under
    # Closed): from its marker up to the next field bullet.
    $script:ExampleOpenN = ([regex]::Match([string]$script:Format, '(?s)-\s*\*\*N2\.\*\*.*?(?=\n\s*-\s*\*\*Evidence)')).Value
}

Describe 'Task Complete Summary Format -- numbered report items (issue #509)' {

    It 'the canonical section exists' {
        $script:Format | Should -Not -BeNullOrEmpty
    }

    It 'carries a Needs you field in its field table' {
        Get-FieldRow -Section $script:Format -Field 'Needs you' | Should -Not -BeNullOrEmpty
    }

    It 'carries a Results list field, distinct from the Result display, numbered R1, R2' {
        $row = Get-FieldRow -Section $script:Format -Field 'Results'
        $row | Should -Not -BeNullOrEmpty
        $row | Should -Match '`R1`'
        $row | Should -Match '(?i)not the \*\*Result display\*\*'
    }

    It 'points the Assumptions field at the numbering rule, as Needs you does' {
        Get-FieldRow -Section $script:Format -Field 'Assumptions' | Should -Match '\*\*Numbering Report Items\*\*'
        Get-FieldRow -Section $script:Format -Field 'Needs you'   | Should -Match '\*\*Numbering Report Items\*\*'
    }

    It 'holds the numbering rule as a subsection of the format, not elsewhere' {
        $script:Numbering | Should -Not -BeNullOrEmpty
        $script:Format    | Should -Match '(?m)^#{6}\s+Numbering\s+Report\s+Items'
    }

    It 'maps each summary section to its letter prefix' {
        $script:Numbering | Should -Match '`R`\s*--\s*\*\*Results'
        $script:Numbering | Should -Match '`A`\s*--\s*\*\*Assumptions'
        $script:Numbering | Should -Match '`N`\s*--\s*\*\*Needs you'
    }

    It 'excludes the Result display from R numbering' {
        $script:Numbering | Should -Match '(?i)\*\*Result display\*\*[^.]*is not `R`-numbered'
    }

    It 'keeps Needs you numbers stable for the whole session and never reuses one' {
        $script:Numbering | Should -Match '(?i)stable for the whole session'
        $script:Numbering | Should -Match '(?i)never reused'
    }

    It 're-lists open items under the same number in every report, including ones left unanswered' {
        $script:Numbering | Should -Match '(?i)every end-of-turn report re-lists every open item under its same number'
        $script:Numbering | Should -Match '(?i)left unanswered'
    }

    It 'moves an answered item to Closed under its same number, never renumbering it' {
        $script:Numbering | Should -Match '(?is)answered\s+item\s+moves\s+to\s+the\s+\*\*Closed\*\*\s+section,\s+just\s+above\s+\*\*Needs\s+you\*\*'
        $script:Numbering | Should -Match '(?is)keeps\s+its\s+number\s+and\s+is\s+never\s+renumbered'
        $script:Numbering | Should -Match '(?is)mark\s+nothing\s+as\s+closed\s+inside\s+\*\*Needs\s+you\*\*'
    }

    It 'has a Closed field just above Needs you, listed once per item (issue #630)' {
        $row = Get-FieldRow -Section $script:Format -Field 'Closed'
        $row | Should -Not -BeNullOrEmpty
        $row | Should -Match '(?is)just\s+above\s+\*\*Needs\s+you\*\*'
        $row | Should -Match '(?is)what\s+was\s+decided,\s+the\s+answer,\s+and\s+what\s+you\s+did\s+with\s+it'
        $row | Should -Match '(?is)List\s+each\s+item\s+here\s+once,\s+in\s+the\s+first\s+report\s+after\s+it\s+closes.*?then\s+drop\s+it'
        $row | Should -Match '(?is)withdrawn\s+or\s+overtaken'
        $row | Should -Match '(?is)Omit\s+when\s+no\s+item\s+was\s+answered\s+or\s+withdrawn'
        $row | Should -Match '(?is)overtaken\)\s+moves\s+here\s+too,\s+with\s+the\s+reason'
        $row | Should -Match '(?is)in\s+one\s+sentence'
        $script:Numbering | Should -Match '(?is)A\s+\*\*Closed\*\*\s+item\s+keeps\s+its\s+`N`\s+number'
        $script:Standalone | Should -Match '(?is)Every\s+open\s+`N`\s+item\s+stands\s+on\s+its\s+own'
        $script:Standalone | Should -Match '(?is)\*\*Closed\*\*\s+item\s+needs\s+only\s+its\s+one\s+sentence'
        $script:Format | Should -Match '(?s)\|\s*\*\*Closed\*\*\s*\|[^\n]*\n\|\s*\*\*Needs you\*\*\s*\|'
    }

    It 'restarts Results and Assumptions numbers in each end-of-turn report' {
        $script:Numbering | Should -Match '(?i)`R`, `A` and `Q` numbers restart at 1 in each end-of-turn report'
    }

    It 'uses the instructions'' term "end-of-turn report", not a bare "reply", for the agent''s output' {
        $script:Numbering | Should -Not -Match '(?i)\b(?:each|every|next|that) reply\b'
    }

    It 'forbids report.item numbering' {
        $script:Numbering | Should -Match '(?i)no `X\.Y`'
    }

    It 'gives other lists plain numbers' {
        $script:Numbering | Should -Match '(?i)other lists[^.]*plain numbers'
    }

    It 'shows R-, A- and N-numbered items in the worked example' {
        $script:Format | Should -Match '\*\*Results\*\*:\s*\r?\n\s*-\s*\*\*R1\.\*\*[^\r\n]*\r?\n\s*-\s*\*\*R2\.\*\*'
        $script:Format | Should -Match '\*\*Assumptions\*\*:\s*\r?\n\s*-\s*\*\*A1\.\*\*'
        $script:Format | Should -Match '\*\*Closed\*\*:\s*\r?\n\s*-\s*\*\*N1\.\*\*'
        $script:Format | Should -Match '\*\*Needs you\*\*:\s*\r?\n\s*-\s*\*\*N2\.\*\*'
    }
}

Describe 'Numbering survives an imposed report layout (issue #523)' {

    It 'binds the numbering to every end-of-turn report, not only a task-complete summary' {
        $script:Numbering | Should -Match '(?i)every end-of-turn report, not only'
        $script:Numbering | Should -Match '(?i)whatever[^.]*layout'
    }

    It 'names the harness-level sources inside the sentence that imposes the obligation' {
        # Presence of the words is not the rule: they must appear in the clause
        # that says such a layout SUPPLIES a layout the letters go into. Text
        # that named the same sources to EXEMPT them would not match.
        # Anchored on the obligation itself, so a negation placed in front of
        # "When an output style ..." falls outside the span and fails here
        # rather than relying on a sibling assertion to catch it.
        $script:Numbering | Should -Match '(?is)carries the numbers into it\.\*\*\s+When an output style,[^.]*persona,[^.]*harness-level instruction\s+supplies its own report layout'
    }

    It 'requires the letters to be carried into the imposed layout rather than dropped' {
        $script:Numbering | Should -Match '(?is)carry the letters into it, and use the section names of\s+this format in place of its own'
        $script:Numbering | Should -Match '(?is)what was done or is still running goes under Results as `R` items'
    }

    It 'denies a bullet-list layout as an exemption' {
        $script:Numbering | Should -Match '(?i)bullet list is not an exemption'
    }

    It 'requires saying so in the report when a layout cannot carry the numbers' {
        $script:Numbering | Should -Match '(?i)cannot carry the numbers, say so in the\s+report'
        $script:Numbering | Should -Match '(?i)rather than silently\s+omitting'
    }

    It 'keeps the settled rules from issue #509 intact' {
        $script:Numbering | Should -Match '(?i)stable for the whole session'
        $script:Numbering | Should -Match '(?i)`R`, `A` and `Q` numbers restart at 1 in each end-of-turn report'
        $script:Numbering | Should -Match '(?i)no `X\.Y`'
    }
}

Describe 'The containing section does not re-narrow the scope (issue #523)' {

    It 'the task-complete format section says the numbering rule is scoped wider than itself' {
        $script:Format | Should -Match '(?is)scoped wider than this\s+section'
        $script:Format | Should -Match '(?is)binds every end-of-turn report, whatever the harness calls it'
    }

    It 'CLAUDE.md''s summaries section says the same before listing task_complete fields' {
        $script:ClaudeSec | Should -Match '(?is)scoped wider than the section\s+itself'
        $script:ClaudeSec | Should -Match '(?is)binds every end-of-turn report, whatever layout the harness imposes'
    }

    It 'bounds the cannot-carry escape hatch so it is not a routine exit' {
        $script:Numbering | Should -Match '(?is)near-never'
        $script:Numbering | Should -Match '(?is)reformat the item'
        $script:Numbering | Should -Match '(?is)merely makes the numbers inconvenient is not a layout that cannot\s+carry them'
    }

    It 'CLAUDE.md bounds the escape hatch too' {
        $script:ClaudeSec | Should -Match '(?is)near-never'
    }
}

Describe 'CLAUDE.md and the global floor carry the Closed section (issues #630, #636)' {

    It 'CLAUDE.md lists Closed just above Needs you and marks nothing closed inside Needs you' {
        $script:ClaudeSec | Should -Match '(?s)-\s+\*\*Closed\*\*\s+--.*?-\s+\*\*Needs you\*\*\s+--'
        $script:ClaudeSec | Should -Match '(?is)Mark\s+nothing\s+as\s+closed\s+inside\s+\*\*Needs\s+you\*\*'
        $script:ClaudeSec | Should -Match '(?is)A\s+\*\*Closed\*\*\s+item\s+keeps\s+its\s+`N`\s+number'
        $script:ClaudeSec | Should -Match '(?is)appears\s+here\s+once,\s+then\s+drops'
        $script:ClaudeSec | Should -Match '(?is)withdrawn\s+without\s+an\s+answer\s+moves\s+here\s+too,\s+with\s+the\s+reason'
        $script:ClaudeSec | Should -Match '(?is)Omit\s+when\s+no\s+item\s+was\s+answered\s+or\s+withdrawn'
    }

    It 'the global floor moves an answered item to a Closed section above Needs you' {
        $num = Get-Bullet -Text $script:GlobalRep -LeadIn 'Number report items'
        $num | Should -Match '(?is)\*\*Closed\*\*\s+section\s+just\s+above\s+\*\*Needs\s+you\*\*'
        $num | Should -Match '(?is)with\s+the\s+answer\s+and\s+what\s+you\s+did\s+with\s+it'
        $num | Should -Match '(?is)appears\s+there\s+once'
        $num | Should -Match '(?is)withdrawn\s+without\s+an\s+answer\s+moves\s+there\s+too,\s+with\s+the\s+reason'
        $num | Should -Match '(?is)Omit\s+the\s+section\s+when\s+no\s+item\s+was\s+answered\s+or\s+withdrawn'
        $num | Should -Match '(?is)Keep\s+\*\*Needs\s+you\*\*\s+for\s+open\s+items\s+only'
    }
}

Describe 'Chat messages are reports, and one topic stays in one item (issue #656)' {

    BeforeAll {
        $script:GlobalNum = Get-Bullet -Text $script:GlobalRep -LeadIn 'Number report items'
        $script:OneTopic  = Get-Bullet -Text $script:GlobalRep -LeadIn 'Keep one topic in one item'
    }

    It '<_> counts every chat or thread message that reports, asks or answers as a report' -ForEach @('global', 'canonical', 'CLAUDE.md') {
        $text = switch ($_) { 'global' { $script:GlobalNum } 'canonical' { $script:Numbering } 'CLAUDE.md' { $script:ClaudeSec } }
        $text | Should -Match '(?is)chat\s+or\s+thread\s+message\s+that\s+reports\s+work,\s+asks\s+the\s+user\s+for\s+something,\s+or\s+answers\s+their\s+question\s+is\s+an\s+end-of-turn\s+report,\s+however\s+short,\s+because'
    }

    It 'the global floor shows the shape, in the section order' {
        $script:GlobalNum | Should -Match '(?s)```markdown.*\*\*Results\*\*.*\*\*R1\.\*\*.*\*\*Assumptions\*\*.*\*\*A1\.\*\*.*\*\*Needs you\*\*.*\*\*N1\.\*\*.*\*\*Questions\*\*.*\*\*Q1\.\*\*.*```'
    }

    It 'the global example''s Needs-you item stands on its own' {
        $n = [regex]::Match([string]$script:GlobalNum, '(?s)\*\*N1\.\*\*.*?(?=\*\*Questions\*\*)').Value
        $n | Should -Match 'Options:'
        $n | Should -Match 'Recommend'
        $n | Should -Match 'Reply\s+`N1:'
    }

    It 'the global floor puts a topic that needs the user in the N item only' {
        $script:OneTopic | Should -Match '(?is)result\s+or\s+an\s+assumption\s+leads\s+to\s+something\s+the\s+user\s+must\s+decide\s+or\s+do'
        $script:OneTopic | Should -Match '(?is)write\s+it\s+once,\s+as\s+the\s+`N`\s+item'
        $script:OneTopic | Should -Match '(?is)leave\s+out\s+the\s+separate\s+`R`\s+or\s+`A`\s+item'
        $script:OneTopic | Should -Match '(?is)because\s+a\s+(?:split\s+topic|topic\s+split)'
    }

    It '<_> says when an assumption is an N item, and what Assumptions then says' -ForEach @('global', 'canonical', 'CLAUDE.md') {
        $source = $_ # switch overwrites $_
        $text = switch ($source) { 'global' { $script:OneTopic } 'canonical' { $script:Standalone } 'CLAUDE.md' { $script:ClaudeSec } }
        $text | Should -Match '(?is)assumption\s+an\s+`N`\s+item\s+when\s+later\s+work\s+depends\s+on\s+the\s+user''s\s+answer;\s+otherwise\s+it\s+stays\s+an\s+`A`\s+item'
        $text | Should -Match '(?is)counts\s+as\s+listed:\s+when\s+no\s+other\s+is\s+left,\s+Assumptions\s+says\s+"None\s+beyond\s+N2"'
        # The global floor states this once, in its Surface assumptions bullet, which covers every assumption.
        $mirror = if ($source -eq 'global') { $script:GlobalRep } else { $text }
        $mirror | Should -Match '(?is)PR\s+description\s+still\s+mirrors\s+it|list\s+every\s+such\s+assumption.*?Mirror\s+them\s+in\s+the\s+PR\s+description'
    }

    It 'the global floor drops an empty section, except Assumptions' {
        $script:GlobalNum | Should -Match '(?is)Leave\s+out\s+an\s+empty\s+section,\s+except\s+Assumptions,\s+which\s+then\s+says\s+"None"'
    }

    It 'the global example nests its items under section bullets, so the section names render on their own lines' {
        foreach ($section in 'Results', 'Assumptions', 'Needs you', 'Questions') {
            $script:GlobalNum | Should -Match "(?m)^  - \*\*$section\*\*:\n    - \*\*[RANQ]1\.\*\*"
        }
    }

    It 'the canonical rule and CLAUDE.md say the same' {
        $script:Standalone | Should -Match '(?is)\*\*Keep\s+one\s+topic\s+in\s+one\s+item\.\*\*.*?leave\s+out\s+the\s+separate\s+`R`\s+or\s+`A`\s+item'
        $script:ClaudeSec | Should -Match '(?is)\*\*Keep\s+one\s+topic\s+in\s+one\s+item\*\*.*?leave\s+out\s+the\s+separate\s+`R`\s+or\s+`A`\s+item'
    }

    It 'the worked example does not split the token lifetime between A1 and N2' {
        $script:ExampleOpenN | Should -Match '3600s'
        $a1 = [regex]::Match([string]$script:Format, '(?s)-\s*\*\*A1\.\*\*.*?(?=\n-\s)').Value
        $a1 | Should -Not -BeNullOrEmpty
        $a1 | Should -Not -Match '3600|TTL|lifetime'
    }
}

Describe 'CLAUDE.md mirrors the numbering rule (issue #509)' {

    It 'the Task Complete Summaries section exists' {
        $script:ClaudeSec | Should -Not -BeNullOrEmpty
    }

    It 'lists the Needs you field' {
        $script:ClaudeSec | Should -Match '(?m)^-\s+\*\*Needs you\*\*\s+--'
    }

    It 'lists the Results field, distinct from the Result display' {
        $script:ClaudeSec | Should -Match '(?m)^-\s+\*\*Results\*\*\s+--[^\r\n]*\r?\n?[^-]*not the \*\*Result display\*\*'
    }

    It 'states the letter prefixes and the session-stable Needs you numbers' {
        $script:ClaudeSec | Should -Match '`R1`.*`A1`.*`N1`'
        $script:ClaudeSec | Should -Match '(?i)stable for the whole session'
        $script:ClaudeSec | Should -Match '(?i)restart at 1 in each end-of-turn report'
    }

    It 'states that the Result display is not numbered' {
        $script:ClaudeSec | Should -Match '(?i)\*\*Result display\*\* is not numbered'
    }

    It 'points at the canonical Numbering Report Items rule' {
        $script:ClaudeSec | Should -Match '\*\*Numbering Report Items\*\*'
    }

    It 'states that the numbering applies to every end-of-turn report (issue #523)' {
        $script:ClaudeSec | Should -Match '(?i)binds[\s*]*every end-of-turn report[\s*]*,?\s*not only'
    }

    It 'covers an imposed report layout and forbids dropping the numbers silently (issue #523)' {
        $script:ClaudeSec | Should -Match '(?i)output style'
        $script:ClaudeSec | Should -Match '(?i)carry the letters into that layout and use this format''s section names\s+in place\s+of its own'
        $script:ClaudeSec | Should -Match '(?i)bullet list is not an\s+exemption'
        $script:ClaudeSec | Should -Match '(?i)say so in the\s+report rather than dropping them silently'
    }
}

Describe 'Every Needs-you item stands on its own (issue #604)' {

    BeforeAll {
        # The numbered list of what every item carries, up to the blank line
        # that ends it -- so a clause stated anywhere else does not count.
        $script:Carries = ([regex]::Match([string]$script:Standalone, '(?ms)^1\.\s+\*\*.*?(?=\n\s*\n)')).Value
        # The sentence that forbids the shortcuts.
        $script:Never = ([regex]::Match([string]$script:Standalone, '(?is)Never\s+write\s+.*?in\s+its\s+place\.')).Value
        # The section's fenced examples, in order: the handle-only item first,
        # then the self-contained one.
        $script:Examples = @([regex]::Matches([string]$script:Standalone, '(?ms)^```[^\n]*\n(.*?)^```') |
                ForEach-Object { $_.Groups[1].Value })
    }

    It 'is a subsection of the summary format, beside the numbering rule' {
        $script:Standalone | Should -Not -BeNullOrEmpty
        $script:Format     | Should -Match '(?m)^#{6}\s+Self-Contained\s+Needs-You\s+Items'
    }

    It 'requires that the user can decide from the item alone, without looking anything up' {
        $script:Standalone | Should -Match '(?is)decide\s+from\s+the\s+item\s+alone'
        $script:Standalone | Should -Match '(?is)scrolling\s+back'
        $script:Standalone | Should -Match '(?is)opening\s+an\s+issue'
        $script:Standalone | Should -Match '(?is)searching'
    }

    It 'says a number, an issue or PR reference, or a label is a handle, not context' {
        $script:Standalone | Should -Match '(?is)a\s+number,\s+an\s+issue\s+or\s+PR\s+reference,\s+a\s+short\s+label'
        $script:Standalone | Should -Match '(?is)a\s+handle\s+is\s+not\s+context'
    }

    It 'lets a link accompany the explanation but never replace it' {
        $script:Standalone | Should -Match '(?is)link\s+may\s+accompany\s+the\s+explanation,\s+but\s+it\s+never\s+replaces\s+it'
    }

    It 'lists what is being decided and why it needs the user, in plain words, first' {
        $script:Carries | Should -Match '(?is)\A1\.\s+\*\*What\s+is\s+being\s+decided,\s+and\s+why\s+it\s+needs\s+the\s+user\*\*,\s+in\s+plain\s+words'
    }

    It 'lists the options, each with what it does, and the exact command for an action the user takes' {
        $script:Carries | Should -Match '(?ism)^2\.\s+\*\*The\s+options\*\*,\s+numbered\s.*?\seach\s+with\s+what\s+it\s+does'
        $script:Carries | Should -Match '(?is)the\s+user\s+must\s+take\s+themselves,\s+the\s+exact\s+command\s+or\s+steps'
    }

    It 'lists the recommendation and why' {
        $script:Carries | Should -Match '(?im)^3\.\s+\*\*The\s+recommendation\s+and\s+why\*\*'
    }

    It 'lists what the answer unblocks and how to answer' {
        $script:Carries | Should -Match '(?im)^4\.\s+\*\*What\s+the\s+answer\s+unblocks,\s+and\s+how\s+to\s+answer\*\*'
    }

    It 'requires a re-listed item to repeat its full explanation, every time' {
        $script:Standalone | Should -Match '(?is)\*\*A\s+re-listed\s+item\s+repeats\s+its\s+full\s+explanation,\s+every\s+time\.\*\*'
    }

    It 'forbids each shortcut by name' {
        $script:Never | Should -Not -BeNullOrEmpty
        $script:Never | Should -Match '"unchanged"'
        $script:Never | Should -Match '(?s)"as\s+explained\s+earlier"'
        $script:Never | Should -Match '(?s)"see\s+above"'
        $script:Never | Should -Match '(?s)the\s+number\s+plus\s+a\s+terse\s+label'
    }

    It 'asks for the shortest item that is still complete' {
        $script:Standalone | Should -Match '(?is)as\s+short\s+as\s+it\s+can\s+be\s+while\s+still\s+complete'
    }

    It 'binds every end-of-turn report, whatever layout the harness imposes' {
        $script:Standalone | Should -Match '(?is)binds\s+every\s+end-of-turn\s+report'
        $script:Standalone | Should -Match '(?is)whatever\s+layout\s+the\s+harness\s+imposes'
    }

    It 'contrasts a handle-only item with a self-contained one' {
        $script:Examples.Count | Should -BeGreaterOrEqual 2
        $script:Examples[0] | Should -Match '\*\*N\d+\.\*\*\s+#\d+\s+--'
        $script:Examples[1] | Should -Match 'Options:'
        $script:Examples[1] | Should -Match 'Recommend'
        $script:Examples[1] | Should -Match 'Reply\s+`N\d+:'
        $script:Examples[1] | Should -Match '(?s)`gh\s[^`]+`' -Because 'its action is one the user takes, so it carries the exact command'
    }
}

Describe 'The summary format points at the self-contained rule (issue #604)' {

    It 'the format preamble scopes this rule, too, wider than the section' {
        $script:Format | Should -Match '(?s)scoped\s+wider\s+than\s+this\s+section[^|]*?\*\*Self-Contained\s+Needs-You\s+Items\*\*'
    }

    It 'the Needs you field row points at the rule' {
        Get-FieldRow -Section $script:Format -Field 'Needs you' | Should -Match '\*\*Self-Contained Needs-You Items\*\*'
    }

    It 'the numbering rule says a re-listed item is written out in full' {
        $script:Numbering | Should -Match '(?is)re-listed\s+item\s+is\s+written\s+out\s+in\s+full'
        $script:Numbering | Should -Match '(?s)\*\*Self-Contained\s+Needs-You\s+Items\*\*'
    }

    It 'the worked example''s open Needs-you item stands on its own' {
        $script:ExampleOpenN | Should -Not -BeNullOrEmpty
        $script:ExampleOpenN | Should -Match 'Options:'
        $script:ExampleOpenN | Should -Match 'Recommend'
        $script:ExampleOpenN | Should -Match 'Reply\s+`N2:'
    }
}

Describe 'CLAUDE.md summarizes the self-contained rule (issue #604)' {

    BeforeAll {
        $script:ClaudeNeeds = Get-Bullet -Text $script:ClaudeSec -LeadIn 'Needs you'
    }

    It 'the Needs you bullet says what each item carries' {
        $script:ClaudeNeeds | Should -Match '(?is)self-contained'
        $script:ClaudeNeeds | Should -Match '(?is)what\s+is\s+being\s+decided\s+and\s+why\s+it\s+needs\s+the\s+user'
        $script:ClaudeNeeds | Should -Match '(?is)is\s+not\s+context'
        $script:ClaudeNeeds | Should -Match '(?is)the\s+options,\s+numbered[^:]+:\s+what\s+each\s+does'
        $script:ClaudeNeeds | Should -Match '(?is)exact\s+command'
        $script:ClaudeNeeds | Should -Match '(?is)the\s+recommendation\s+and\s+why'
        $script:ClaudeNeeds | Should -Match '(?is)what\s+the\s+answer\s+unblocks\s+and\s+how\s+to\s+answer'
    }

    It 'says a re-listed item repeats its full explanation, and names the shortcuts' {
        $script:ClaudeSec | Should -Match '(?is)re-listed\s+item\s+repeats\s+its\s+full\s+explanation'
        $script:ClaudeSec | Should -Match '"unchanged"'
        $script:ClaudeSec | Should -Match '(?s)"see\s+above"'
    }

    It 'binds it to every end-of-turn report, and points at the canonical rule' {
        $script:ClaudeSec | Should -Match '(?is)Every\s+Needs-you\s+item\s+stands\s+on\s+its\s+own.{0,400}every\s+end-of-turn\s+report'
        $script:ClaudeSec | Should -Match '(?s)\*\*Self-Contained\s+Needs-You\s+Items\*\*'
    }
}

Describe 'The global floor carries the self-contained rule (issue #604)' {

    BeforeAll {
        $script:GlobalNeeds = Get-Bullet -Text $script:GlobalRep -LeadIn 'Every Needs-you item stands on its own'
    }

    It 'has a Reporting bullet saying every Needs-you item stands on its own' {
        $script:GlobalRep   | Should -Not -BeNullOrEmpty
        $script:GlobalNeeds | Should -Not -BeNullOrEmpty
    }

    It 'says what each item carries' {
        $script:GlobalNeeds | Should -Match '(?is)decide\s+from\s+the\s+item\s+alone'
        $script:GlobalNeeds | Should -Match '(?is)is\s+not\s+context'
        $script:GlobalNeeds | Should -Match '(?is)the\s+options,\s+numbered[^:]+:\s+what\s+each\s+does'
        $script:GlobalNeeds | Should -Match '(?is)exact\s+command'
        $script:GlobalNeeds | Should -Match '(?is)recommendation\s+and\s+why'
        $script:GlobalNeeds | Should -Match '(?is)what\s+the\s+answer\s+unblocks\s+and\s+how\s+to\s+answer'
    }

    It 'requires a re-listed item to repeat its full explanation' {
        $script:GlobalNeeds | Should -Match '(?is)re-listed\s+item\s+repeats\s+its\s+full\s+explanation'
        $script:GlobalNeeds | Should -Match '"unchanged"'
    }
}

Describe 'The global floor gives commands to run in one block (issue #606)' {

    BeforeAll {
        $script:GlobalBlock = Get-Bullet -Text $script:GlobalRun -LeadIn 'Commands to run go in one block'
    }

    It 'has a bullet saying commands to run go in one block' {
        $script:GlobalRun   | Should -Not -BeNullOrEmpty
        $script:GlobalBlock | Should -Not -BeNullOrEmpty
    }

    It 'puts every command in one block the user pastes once, over a one-block-per-command default' {
        $script:GlobalBlock | Should -Match '(?is)more\s+than\s+one\s+command'
        $script:GlobalBlock | Should -Match '(?is)copy\s+once\s+and\s+paste\s+once'
        $script:GlobalBlock | Should -Match '(?is)never\s+one\s+block\s+per\s+command'
    }

    It 'makes the block stop at the first failure, including a failing native command' {
        $script:GlobalBlock | Should -Match '(?is)stop\s+at\s+the\s+first\s+failure'
        # A native command's failure only sets $LASTEXITCODE; nothing stops on
        # it unless the block checks.
        $script:GlobalBlock | Should -Match '\$LASTEXITCODE'
        # Scoped, so nothing the block sets leaks into the user's session.
        $script:GlobalBlock | Should -Match ([regex]::Escape('& { ... }'))
        # A failing cmdlet only writes a non-terminating error unless told to stop.
        $script:GlobalBlock | Should -Match ([regex]::Escape("`$ErrorActionPreference = 'Stop'"))
        $script:GlobalBlock | Should -Match '(?is)never\s+`exit`'
        $script:GlobalBlock | Should -Match 'set -e'
    }

    It 'asks before each command when the user may not want them all, without leaving step mode on' {
        $script:GlobalBlock | Should -Match '(?is)ask\s+before\s+each'
        $script:GlobalBlock | Should -Match 'Read-Host'
        $script:GlobalBlock | Should -Match 'Set-PSDebug -Step'
        $script:GlobalBlock | Should -Match '(?is)`Set-PSDebug -Off`\s+in\s+a\s+`finally`'
    }

    It 'keeps an elevated part inside the one block pasted into a non-elevated window' {
        $script:GlobalBlock | Should -Match '(?is)need\s+elevation'
        $script:GlobalBlock | Should -Match '(?is)pasted\s+into\s+a\s+normal\s+\(non-elevated\)\s+window'
        $script:GlobalBlock | Should -Match '(?is)A\s+block\s+elevates\s+only\s+its\s+admin\s+steps'
    }
}

Describe 'The global floor runs a command instead of handing it over (issues #659, #676)' {

    BeforeAll {
        $script:GlobalSelf = (Get-Bullet -Text $script:GlobalRun -LeadIn 'Run a command yourself; ask the user to paste one only as a last resort') -replace '\s+', ' '
    }

    It 'says why pasting is the last resort' {
        $script:GlobalSelf | Should -MatchExactly 'last resort\*\*, because copying text between windows costs the user time and invites mistakes\.'
    }

    It 'tries each route to the computer first' {
        $script:GlobalSelf | Should -MatchExactly '- Try to reach the computer before you say that you cannot\. List the user''s computers if a tool can\. Then try each route you have: - this session; - a connected computer, or a remote session on it; - SSH; - a session or thread that you can start or message, and that can reach it\. A chat with no command tool of its own still has this route\.'
    }

    It 'calls a computer unreachable only with the errors, and not while an approval is waiting' {
        $script:GlobalSelf | Should -MatchExactly 'Say "I cannot reach it" only after these failed, with the error each one gave\. A route that waits for the user''s approval has not failed\.'
    }

    It 'runs a command that the user or a rule already approved' {
        $script:GlobalSelf | Should -MatchExactly '- If the user asked for this command, or a rule here says to do it without asking: run it\. If no user is present, or you are a subagent: do not run it, and return it as a Needs-you item\.'
    }

    It 'otherwise asks once, by prompt, then buttons, then chat, and respects the answer' {
        $script:GlobalSelf | Should -MatchExactly 'Otherwise ask once: through the harness''s permission prompt; if it has none, with buttons \(see \*\*Offer each Needs-you decision as buttons\*\*\); if it has neither, in the chat\. If the user approves: run it\. If the user declines: do not run it, and do not hand it over\.'
    }

    It 'moves a secret with a script, and keeps it out of the transcript' {
        $script:GlobalSelf | Should -MatchExactly '- If it uses a secret: get approval as above\. Then run a script that reads the secret where it is stored, or generates it, and passes it straight to its destination\. Keep the secret out of the chat, the command text and the output, because transcripts keep them\. A secret that a script can read is not a reason to hand the command over\.'
    }

    It 'starts an admin command itself, without a console question' {
        $script:GlobalSelf | Should -MatchExactly '- If it needs admin rights on Windows: start it yourself, elevated as \*\*A block elevates only its admin steps\*\* says, so that the user only approves the Windows prompt\. Your session cannot answer a console question: if sudo is off, ask the user, as above, whether to turn it on\. Leave out the pause\.'
    }

    It 'does not work around a permission check that refuses the command' {
        $script:GlobalSelf | Should -MatchExactly '- If the harness''s permission check, not the user, refuses it: do not send it by another route or agent, because a refusal is not an unreachable computer\. Tell the user what refused it and why, and ask them to approve it\. If they approve: try once more\. If they decline: do not run it\.'
    }

    It 'hands over a block only in four cases, and says which one and what it tried' {
        $script:GlobalSelf | Should -MatchExactly '- Give the user a block to paste only in these cases\. Say which one applies, and what you tried: - no route reaches that computer or account; - the command needs input that only the user can type, such as a password; - it needs admin rights, and the user cannot get or approve the Windows prompt from your session; - the permission check still refuses it after the user approved it\.'
    }

    It 'checks a paste request from another agent before it passes the request on' {
        $whole = (Get-Bullet -Text (Get-Content -Raw (Join-Path $PSScriptRoot '../../../GLOBAL-INSTRUCTIONS.md')) -LeadIn 'Put the whole Needs-you item in the message') -replace '\s+', ' '
        $whole | Should -MatchExactly '\. If an item you pass on asks the user to paste a command: check first whether you or another agent can run it, as \*\*Run a command yourself\*\* says\. Pass on the paste only when one of the cases there applies\.'
    }
}

Describe 'The global floor describes a command instead of showing it (issue #628)' {

    BeforeAll {
        $script:GlobalDescribe = Get-Bullet -Text $script:GlobalRun -LeadIn 'Describe a command; do not show it'
    }

    It 'has the bullet' {
        $script:GlobalDescribe | Should -Not -BeNullOrEmpty
    }

    It 'covers permission asks, questions, and the command description a prompt shows' {
        $script:GlobalDescribe | Should -Match '(?is)permission'
        $script:GlobalDescribe | Should -Match '(?is)ask\s+whether\s+to\s+run'
        $script:GlobalDescribe | Should -Match '(?is)`description`\s+of\s+the\s+Bash\s+or\s+PowerShell\s+tool'
    }

    It 'says admin or not, machine and account, one bullet per action, and each condition' {
        $script:GlobalDescribe | Should -Match '(?is)admin\s+or\s+not,\s+on\s+which\s+machine,\s+and\s+as\s+which\s+account'
        $script:GlobalDescribe | Should -Match '(?is)one\s+bullet\s+per\s+action'
        $script:GlobalDescribe | Should -Match '(?is)If\s+the\s+key\s+is\s+already\s+there:\s+nothing\s+changes\.\s+Otherwise:\s+adds\s+it\.'
    }

    It 'says what the command accomplishes and why, then whether it only reads (issue #659)' {
        $script:GlobalDescribe | Should -Match '(?is)what\s+the\s+command\s+accomplishes,\s+and\s+why\s+the\s+current\s+task\s+needs\s+it.*only\s+reads\s.*If\s+it\s+changes\s+something:\s+says\s+what\s+it\s+changes,\s+what\s+can\s+go\s+wrong,\s+and\s+whether\s+it\s+can\s+be\s+undone\s.*admin\s+or\s+not'
        $script:GlobalDescribe | Should -Match '(?is)decides\s+from\s+the\s+description\s+and\s+rarely\s+reads\s+the\s+code'
        # Not every agent's prompt shows a description (Claude Code's does).
        $script:GlobalDescribe | Should -Match '(?is)question\s+or\s+access\s+request\s+cannot\s+show\s+the\s+whole\s+description:\s+send\s+the\s+whole\s+description\s+in\s+a\s+message\s+just\s+before\s+it'
        $script:GlobalDescribe | Should -Match '(?is)one\s+short\s+sentence\s+per\s+action'
    }

    It 'covers a run button, a session on a computer and a paste, for a reader who never opens the code (issue #676)' {
        $flat = $script:GlobalDescribe -replace '\s+', ' '
        $flat | Should -MatchExactly 'This covers every way to ask: a permission prompt, a "Run it" button, a request for access to a computer, and a block to paste\.'
        $flat | Should -MatchExactly 'Write it so that a reader who never opens the code knows what will happen\. Name the real things it touches, not the commands it calls: "Replaces the stored sign-in that the nightly test uses", not "Runs a script to update a value"\.'
        $flat | Should -MatchExactly 'With buttons, put the description in the question\. If the question'
        $flat | Should -MatchExactly 'That message also names the computer\. The question then says in a few words what will run and where\.'
    }

    It 'starts code that may need approval with the description, because a phone prompt shows only the code (issues #678, #680)' {
        $flat = $script:GlobalDescribe -replace '\s+', ' '
        $flat | Should -MatchExactly 'Some apps, such as a phone app, show only the code in that prompt, and the prompt can cover your messages\. So if you will run a command that may need the user''s approval: also start its code with the whole description, as comments\. The user decides from this text alone, so a short label is not enough\. Leave the comments out of a command that runs without asking, because they can stop an allow rule from matching\.'
        $flat | Should -MatchExactly 'Give every part in the list at the end of this bullet, each with its label\. Leave out `Risk` and `Undo` only when it changes nothing\.'
        $flat | Should -MatchExactly 'In Claude Code, the plugin refuses a command that would ask the user without these parts\. That is not the user''s refusal: add the parts and send it again\. Keep the lines short, because a phone shows only the top\.'
        $flat | Should -MatchExactly 'Check that the comments match the code, because the user approves what they say\. Give each comment its own line above the code, outside any quoted or encoded part, and use no quote marks in it, so that it cannot change what runs\. Use the comment mark of the shell that runs the text: `#` in PowerShell and bash, `REM` in cmd\.'
        $flat | Should -MatchExactly 'If the call holds no code, so it cannot carry comments: send the whole description in a message just before it\.'
        $flat | Should -MatchExactly 'The description, in this order, with the label of each part in a comment: - says what the command accomplishes, and why the current task needs it \(`What:`, `Why:`\); - says whether it only reads \(`Changes: nothing, it only reads`\)\. If it changes something: says what it changes, what can go wrong, and whether it can be undone \(`Changes:`, `Risk:`, `Undo:`\); - says whether it runs as admin or not, on which machine, and as which account \(`Where:`\);'
        $flat | Should -MatchExactly '```powershell # What: replaces the stored sign-in that the nightly test uses # with the new one from C:\\Tests\\sign-in\.json\. # Why: the old one expired, so the test fails every night\. # Changes: one GitHub secret of this repository\. # Risk: if the new sign-in is wrong, the test keeps failing\. # Undo: not possible, because GitHub never shows the old one\. # Where: PC1, as PC1\\me, not as admin\.'
        # The example is code that parses, and its comments hold no quote marks.
        $code = [regex]::Match($script:GlobalDescribe, '(?s)```powershell\r?\n(.*?)```').Groups[1].Value
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        ($code -split '\r?\n' | Where-Object { $_ -match '^\s*#' }) -join '' | Should -Not -Match '[''"`]'
    }

    It 'explains in everyday words, and gives the prompt the full description once (issue #722)' {
        $flat = $script:GlobalDescribe -replace '\s+', ' '
        $flat | Should -MatchExactly 'Use everyday words, because the reader may not know the project''s internal terms: "Checks that each change was reviewed before it was merged", not "Compares review records with merges"\.'
        $flat | Should -MatchExactly 'Say there, in one or two sentences, what the command does and what it changes, such as "Checks that last night''s update finished\. Changes nothing\." Leave the other parts to the comments below, because the prompt shows both\.'
    }

    It 'collapses the code, and puts the description first in a block to paste' {
        $script:GlobalDescribe | Should -Match '<details>'
        $script:GlobalDescribe | Should -Match '(?is)description\s+first'
        $script:GlobalDescribe | Should -Match '(?is)only\s+as\s+the\s+thing\s+to\s+copy'
    }
}

Describe 'The global floor keeps code out of a permission prompt (issue #722)' {

    BeforeAll {
        $text = Get-Content -Raw (Join-Path $PSScriptRoot '../../../GLOBAL-INSTRUCTIONS.md')
        $script:KeepOut = [regex]::Match($text, '(?s)## Keeping Code Out of a Permission Prompt\r?\n(.*?)(?=\n## )').Groups[1].Value -replace '\s+', ' '
    }

    It 'says why, and which commands it covers' {
        $KeepOut | Should -MatchExactly 'An app can show the user the whole command, and the user does not read code\. Every prompt also costs attention, and a user who sees many stops reading them\. These rules cover a command that you run, not a block that the user pastes\.'
    }

    It 'causes fewer prompts: a read goes in a command of its own' {
        $KeepOut | Should -MatchExactly 'If a step only reads: put it in a command of its own, made of plain read commands, so that the harness can run it without asking\.'
        $KeepOut | Should -MatchExactly 'The plugin asks about a command that names it, unless every part is a plain read, such as `jq` or `Get-Content`\.'
    }

    It 'moves code over the limit to a script file' {
        $KeepOut | Should -MatchExactly 'The limit is three lines and 300 characters, below the comments\. If a command may need the user''s approval, and its code is longer: write the code to a script file, then run that file\.'
        $KeepOut | Should -MatchExactly 'Write the file with your file-writing tool, in a place where that tool does not ask: the session''s scratch folder, or a folder in the working directory that git ignores\. Otherwise use a temporary folder\.'
        $KeepOut | Should -MatchExactly 'If the command runs on another computer: copy the script there first, or send the file through SSH\. If the tool for that computer allows neither: keep the code as short as you can\.'
        $KeepOut | Should -MatchExactly 'the plugin refuses longer code\. That is not the user''s refusal: move the code to a script file and send the command again\.'
    }

    It 'keeps the description true to the script, and gives no way past a refusal' {
        $KeepOut | Should -MatchExactly 'Put the whole description above the command, and again at the top of the script\. It covers everything that the script does, because a file name tells the user nothing\. Put the computer and account check in the script\.'
        $KeepOut | Should -MatchExactly 'If you change the script: update both descriptions before you run it again\.'
        $KeepOut | Should -MatchExactly 'If the user, or any check other than this length check, refused the code: do not run it from a script file either\.'
    }
}

Describe 'The global floor checks the machine and account in code (issue #628)' {

    BeforeAll {
        $script:GlobalWhere = Get-Bullet -Text $script:GlobalRun -LeadIn 'A command names its machine and account, and checks them'
    }

    It 'names the machine and account, and throws before any change when either is wrong' {
        $script:GlobalWhere | Should -Not -BeNullOrEmpty
        $script:GlobalWhere | Should -Match '(?is)before\s+it\s+changes\s+anything'
        $script:GlobalWhere | Should -Match ([regex]::Escape('$env:COMPUTERNAME'))
        $script:GlobalWhere | Should -Match ([regex]::Escape('WindowsIdentity]::GetCurrent().Name'))
        $script:GlobalWhere | Should -Match '(?is)throws'
    }

    It 'covers a command the agent runs as well as one the user pastes, on any platform (issue #659)' {
        $script:GlobalWhere | Should -Match '(?is)every\s+block\s+the\s+user\s+pastes,\s+and\s+every\s+command\s+you\s+run\s+whose\s+result\s+or\s+effect\s+depends\s+on\s+which\s+computer\s+it\s+runs\s+on'
        $script:GlobalWhere | Should -Match '(?is)Leave\s+the\s+check\s+out\s+of\s+a\s+command\s+you\s+run\s+that\s+is\s+right\s+on\s+any\s+computer.*because\s+there\s+it\s+adds\s+only\s+noise'
        $script:GlobalWhere | Should -Match '(?is)stops\s+a\s+command\s+sent\s+to\s+the\s+wrong\s+window\s+or\s+session'
        $script:GlobalWhere | Should -Match '(?is)Linux\s+or\s+macOS,\s+compare\s+`hostname`\s+and\s+`id\s+-un`,\s+and\s+stop\s+with\s+an\s+error'
    }
}

Describe 'The global floor names the computer in a suggestion or access request (issue #668)' {

    BeforeAll {
        $script:GlobalAccess = Get-Bullet -Text $script:GlobalRun -LeadIn 'Name the computer before you suggest or request work on one'
    }

    It 'covers a suggestion and a request to connect to a computer or folder, and says why' {
        $script:GlobalAccess | Should -Match '(?is)suggestion\s+to\s+work\s+on\s+one\s+of\s+the\s+user''s\s+computers,\s+and\s+a\s+request\s+to\s+connect\s+to\s+a\s+computer\s+or\s+folder'
        $script:GlobalAccess | Should -Match '(?is)In\s+a\s+suggestion,\s+name\s+the\s+computer\s+in\s+the\s+suggestion\s+itself'
        $script:GlobalAccess | Should -Match '(?is)app\s+writes\s+the\s+access\s+prompt.*cannot\s+tell\s+which\s+one\s+they\s+approve'
    }

    It 'sends a message first with the computer, the folder, the work and the reason' {
        $script:GlobalAccess | Should -Match '(?is)message\s+just\s+before\s+the\s+request'
        $script:GlobalAccess | Should -Match '(?is)Name\s+the\s+computer,\s+and\s+the\s+folder\s+when\s+there\s+is\s+one,\s+and\s+say\s+what\s+you\s+will\s+do\s+there\s+and\s+why'
        $script:GlobalAccess | Should -Match '(?is)If\s+the\s+request\s+can\s+name\s+a\s+computer,\s+set\s+it\s+there\s+too'
        $script:GlobalAccess | Should -Match '(?is)Example:.*on\s+PC2,\s+to\s+run.*PC1\s+comes\s+first\s+in\s+your\s+order,\s+but'
    }

    It 'follows the order of computers, and names each one it skipped (issue #708)' {
        $script:GlobalAccess | Should -Match '(?is)Choose\s+the\s+computer\s+first\.\s+If\s+the\s+user\s+named\s+one:\s+use\s+it\.\s+Otherwise,'
        $script:GlobalAccess | Should -Match '(?is)If\s+there\s+is\s+no\s+order:\s+choose\s+the\s+one\s+that\s+fits\s+the\s+work,\s+and\s+say\s+why'
        $script:GlobalAccess | Should -Match '(?is)personal\s+rules\s+or\s+the\s+repository''s\s+instructions\s+give\s+an\s+order:\s+try\s+the\s+computers\s+in\s+that\s+order'
        $script:GlobalAccess | Should -Match '(?is)skipped\s+a\s+computer\s+that\s+comes\s+earlier\s+in\s+the\s+order:\s+name\s+it,\s+and\s+say\s+why'
    }

    It 'shows the computer in the thread title while the prompt waits (issue #708)' {
        $script:GlobalAccess | Should -Match '(?is)-\s+If\s+a\s+tool\s+can\s+rename\s+the\s+thread:\s+before\s+the\s+request,\s+put\s+the\s+computer''s\s+name\s+at\s+the\s+start\s+of\s+the\s+thread''s\s+title,\s+such\s+as\s+"PC2:\s+Fix\s+the\s+export\s+button"'
        $script:GlobalAccess | Should -Match '(?is)The\s+prompt\s+can\s+show\s+that\s+title\s+and\s+leave\s+out\s+the\s+computer\.\s+Restore\s+the\s+title\s+after\s+the\s+user\s+answers'
    }

    It 'looks up an unknown computer, and otherwise asks the user' {
        $script:GlobalAccess | Should -Match '(?is)do\s+not\s+know\s+which\s+computer\s+it\s+will\s+reach:\s+look\s+it\s+up\s+first'
        $script:GlobalAccess | Should -Match '(?is)If\s+you\s+cannot:\s+say\s+so,\s+and\s+ask\s+the\s+user\s+which\s+computer'
    }
}

Describe 'The global floor elevates only the admin steps, through sudo inline (issue #628)' {

    BeforeAll {
        $script:GlobalElevate = Get-Bullet -Text $script:GlobalRun -LeadIn 'A block elevates only its admin steps'
    }

    It 'has the bullet, for a block run in a normal window' {
        $script:GlobalElevate | Should -Not -BeNullOrEmpty
        $script:GlobalElevate | Should -Match '(?is)normal\s+\(non-elevated\)\s+PowerShell\s+window'
    }

    It 'runs in place when the window is already elevated' {
        $script:GlobalElevate | Should -Match '(?is)already\s+elevated.*runs\s+in\s+place'
        $script:GlobalElevate | Should -Match 'IsInRole'
        $script:GlobalElevate | Should -Match '(?is)SSH'
    }

    It 'otherwise runs the admin steps through sudo inline, in the same window, and checks the exit code' {
        $script:GlobalElevate | Should -Match '(?is)Windows\s+sudo\s+is\s+on\s+in\s+inline\s+mode'
        $script:GlobalElevate | Should -Match '(?is)in\s+the\s+same\s+window'
        $script:GlobalElevate | Should -Match ([regex]::Escape('pwsh -NoProfile -EncodedCommand'))
        $script:GlobalElevate | Should -Match '\$LASTEXITCODE'
    }

    It 'offers to turn sudo on in inline mode with one approval prompt' {
        $script:GlobalElevate | Should -Match '(?is)off\s+or\s+not\s+in\s+inline\s+mode'
        $script:GlobalElevate | Should -Match ([regex]::Escape("-Verb RunAs -Wait -PassThru -ArgumentList 'config --enable normal'"))
        $script:GlobalElevate | Should -Match '(?is)elevated,\s+with\s+one\s+approval\s+prompt'
    }

    It 'goes straight to the separate admin window when sudo is missing' {
        $script:GlobalElevate | Should -Match '(?is)sudo\s+is\s+missing.*straight\s+to\s+the\s+separate\s+admin\s+window'
    }

    It 'makes the elevated payload fail loudly, and calls Windows sudo by its full path' {
        $script:GlobalElevate | Should -Match ([regex]::Escape("`$ErrorActionPreference = 'Stop'"))
        $script:GlobalElevate | Should -Match ([regex]::Escape('$env:SystemRoot\System32\sudo.exe'))
    }

    It 'falls back to a separate admin window that reports its status, when sudo is declined' {
        $script:GlobalElevate | Should -Match '(?is)declined\s+offer'
        $script:GlobalElevate | Should -Match '-Verb RunAs -Wait -PassThru'
        $script:GlobalElevate | Should -Match 'ExitCode'
        # -NoExit keeps the window open but makes ExitCode 0 whatever failed.
        $script:GlobalElevate | Should -Match '(?is)not\s+`-NoExit`'
    }

    It 'makes every admin step check that it is elevated, inside the elevated code (issue #659)' {
        $script:GlobalElevate | Should -Match '(?is)Every\s+admin\s+step\s+first\s+checks\s+that\s+it\s+is\s+elevated,\s+with\s+the\s+same\s+`IsInRole`\s+test,\s+and\s+throws'
        $script:GlobalElevate | Should -Match '(?is)inside\s+the\s+code\s+that\s+runs\s+elevated,\s+in\s+every\s+branch.*stops\s+before\s+it\s+changes\s+anything'
    }

    It 'never elevates the whole block, so the user keeps owning their files' {
        $script:GlobalElevate | Should -Match '(?is)never\s+the\s+whole\s+block'
        $script:GlobalElevate | Should -Match ([regex]::Escape('C:\ProgramData'))
        $script:GlobalElevate | Should -Match '(?is)which\s+steps\s+run\s+as\s+admin'
    }
}

Describe 'Reports end with a Questions section, and Needs you stands alone (issue #636)' {

    It 'the format has a Questions field, Q-numbered, quoting each question, answered once' {
        $row = Get-FieldRow -Section $script:Format -Field 'Questions'
        $row | Should -Not -BeNullOrEmpty
        $row | Should -Match '`Q1`'
        $row | Should -Match '(?is)short\s+quote\s+of\s+the\s+question'
        $row | Should -Match '(?is)Answer\s+each\s+question\s+once,\s+so\s+the\s+bottom\s+of\s+each\s+report\s+holds\s+only\s+new\s+answers;\s+do\s+not\s+repeat\s+it\s+in\s+later\s+reports'
        $row | Should -Match '(?is)also\s+gets\s+an\s+`N`\s+item.*an\s+`A`\s+item'
        $row | Should -Match '(?is)last\s+section\s+of\s+the\s+report'
        $row | Should -Match '(?is)Omit\s+when\s+the\s+user\s+asked\s+nothing'
    }

    It 'orders the list sections Results, Assumptions, Closed, Needs you, Questions' {
        $script:Format | Should -Match '(?is)order:\s+\*\*Results\*\*,\s+\*\*Assumptions\*\*,\s+\*\*Closed\*\*,\s+\*\*Needs\s+you\*\*,\s+the\s+Evidence\s+fields,\s+and\s+\*\*Questions\*\*\s+last,\s+with\s+nothing\s+after'
        # The order and the Questions field bind every report, not only task_complete.
        $script:Format | Should -Match '(?is)So\s+do\s+\*\*Self-Contained\s+Needs-You\s+Items\*\*,\s+the\s+\*\*Questions\*\*\s+field,\s+and\s+the\s+order\s+of\s+the\s+list\s+sections'
        $script:Numbering | Should -Match '(?is)answers\s+to\s+the\s+user''s\s+questions\s+are\s+`Q`-numbered'
        $script:Format | Should -Match '(?s)-\s+\*\*Closed\*\*:.*-\s+\*\*Needs you\*\*:.*-\s+\*\*Questions\*\*:\s*\r?\n\s*-\s*\*\*Q1\.\*\*\s+"'
        $script:Numbering | Should -Match '`Q`\s*--\s*\*\*Questions'
    }

    It 'writes Needs-you and Questions items as if Results, Assumptions and Closed were unread' {
        $script:Standalone | Should -Match '(?is)Write\s+each\s+Needs-you\s+and\s+Questions\s+item\s+as\s+if\s+the\s+user\s+has\s+not\s+read\s+Results,\s+Assumptions\s+or\s+Closed'
        $script:Standalone | Should -Match '(?is)never\s+point\s+to\s+them'
        $script:Standalone | Should -Match '(?is)restate\s+in\s+the\s+item\s+any\s+fact'
    }

    It 'CLAUDE.md carries the Questions field, the order and the standalone rule' {
        $script:ClaudeSec | Should -Match '(?s)-\s+\*\*Questions\*\*\s+--'
        $script:ClaudeSec | Should -Match '(?is)Results,\s+Assumptions,\s+Closed,\s+Needs\s+you,\s+and\s+Questions\s+last'
        $script:ClaudeSec | Should -Match '(?is)as\s+if\s+the\s+user\s+has\s+not\s+read\s+Results,\s+Assumptions\s+or\s+Closed'
        $script:ClaudeSec | Should -Match '`Q1`'
        $script:ClaudeSec | Should -Match '(?is)So\s+do\s+the\s+\*\*Questions\*\*\s+field,\s+the\s+order\s+of\s+the\s+list\s+sections'
        $script:ClaudeSec | Should -Match '(?is)never\s+point\s+to\s+them'
        $script:ClaudeSec | Should -Match '(?is)Answer\s+each\s+once'
    }

    It 'the global floor carries the Questions section and the standalone rule' {
        $q = Get-Bullet -Text $script:GlobalRep -LeadIn 'Answer the user''s questions in a Questions section, last'
        $q | Should -Not -BeNullOrEmpty
        $q | Should -Match '(?is)Results,\s+Assumptions,\s+Closed,\s+Needs\s+you,\s+Questions'
        $q | Should -Match '(?is)short\s+quote\s+of\s+the\s+question'
        $q | Should -Match '(?is)Answer\s+each\s+question\s+once'
        $needs = Get-Bullet -Text $script:GlobalRep -LeadIn 'Every Needs-you item stands on its own'
        $needs | Should -Match '(?is)as\s+if\s+the\s+user\s+has\s+not\s+read\s+Results,\s+Assumptions\s+or\s+Closed'
        $needs | Should -Match '(?is)never\s+point\s+to\s+them'
    }
}

# #712: a project's main chat had read these rules, and still dropped the
# format. First the app's own style for posts won, from the first reply of a
# voice conversation on, because no rule said which one decides. Then the app
# summarized the long chat, the text of the rules was gone, and the chat did
# not read it again.
Describe 'The report format in project chats, long chats and voice (issue #712)' {

    BeforeAll {
        $script:Everywhere = Get-Bullet -Text $script:GlobalRep -LeadIn 'Use the report format of this section in every end-of-turn report'
        $script:LongChat   = Get-Bullet -Text $script:GlobalRep -LeadIn 'Keep the format in a long chat'
        $script:Voice      = Get-Bullet -Text $script:GlobalRep -LeadIn 'Keep a spoken reply short'
        $script:Readme     = Get-Section -Path (Join-Path $script:RepoRoot 'README.md') -HeadingPattern 'Chats Without a Repository'
        $script:Address    = 'https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/deployed/CHAT-INSTRUCTIONS.md'
    }

    It 'wins over the style that an app has for posts, in a main chat too' {
        $script:Everywhere | Should -Match '(?is)also\s+where\s+the\s+app\s+has\s+its\s+own\s+style\s+for\s+posts'
        $script:Everywhere | Should -Match '(?is)main\s+chat\s+that\s+passes\s+on\s+its\s+threads''\s+news'
        $script:Everywhere | Should -Match '(?is)because\s+the\s+user\s+answers\s+items\s+by\s+number'
    }

    It 'says what the format decides and what the app still decides' {
        $script:Everywhere | Should -Match '(?is)format\s+decides\s+the\s+sections,\s+the\s+numbers\s+and\s+the\s+parts\s+of\s+an\s+item'
        $script:Everywhere | Should -Match "(?is)app's\s+style\s+still\s+decides\s+the\s+links\s+and\s+when\s+to\s+post"
    }

    It 'maps the groups of an app to the sections, and refuses a plain numbered list' {
        $script:Everywhere | Should -Match '(?is)what\s+is\s+done\s+or\s+still\s+running\s+under\s+Results\s+as\s+`R`\s+items'
        $script:Everywhere | Should -Match '(?is)waits\s+for\s+the\s+user\s+under\s+Needs\s+you\s+as\s+`N`\s+items'
        $script:Everywhere | Should -Match '(?is)plain\s+1,\s+2,\s+3\s+list\s+does\s+not\s+replace\s+the\s+letters'
    }

    It 'has a chat read the rules again once after a summary, from the short file (issues #712, #714)' {
        $script:LongChat | Should -Match '(?is)summarizes\s+a\s+long\s+chat,\s+it\s+can\s+drop\s+the\s+text\s+of\s+these\s+rules'
        $script:LongChat | Should -Match '(?is)If\s+you\s+cannot\s+see\s+this\s+section\s+after\s+a\s+summary:\s+read\s+it\s+again\s+once,\s+before\s+your\s+next\s+report'
        $script:LongChat | Should -Match ([regex]::Escape($script:Address))
        $script:LongChat | Should -Match '(?is)If\s+that\s+fails:\s+say\s+so\s+in\s+one\s+line,\s+and\s+keep\s+the\s+letters\s+and\s+the\s+sections'
        $script:LongChat | Should -Match '(?is)summary\s+that\s+says\s+you\s+read\s+the\s+rules\s+is\s+not\s+the\s+text'
        $script:LongChat | Should -Match '(?is)If\s+you\s+write\s+such\s+a\s+summary:\s+put\s+this\s+instruction\s+and\s+the\s+address\s+in\s+it'
        $script:LongChat | Should -Match '(?is)Do\s+not\s+copy\s+the\s+style\s+of\s+earlier\s+messages\s+that\s+lost\s+the\s+format'
    }

    It 'asks for no check before each report, because that would slow every reply (issue #714)' {
        $script:GlobalRep | Should -Not -Match '(?is)Before\s+each\s+(report|message),\s+check'
        $script:Readme    | Should -Not -Match '(?is)Before\s+each\s+(report|message),\s+check'
    }

    It 'keeps a spoken reply to the most urgent item, and lists every item in the next written report (issue #714)' {
        $script:Voice | Should -Match '(?is)because\s+listening\s+is\s+slower\s+than\s+reading'
        $script:Voice | Should -Match '(?is)In\s+a\s+voice\s+conversation,\s+give\s+the\s+answer\s+or\s+result\s+first\.\s+Then\s+say\s+how\s+many\s+items\s+need\s+the\s+user'
        $script:Voice | Should -Match '(?is)only\s+the\s+one\s+that\s+blocks\s+the\s+most\s+work:\s+its\s+letter\s+and\s+number,\s+the\s+question,\s+the\s+options\s+in\s+a\s+few\s+words,\s+your\s+recommendation,\s+and\s+the\s+risk\s+if\s+it\s+cannot\s+be\s+undone'
        $script:Voice | Should -Match '(?is)Give\s+the\s+other\s+items\s+when\s+the\s+user\s+asks\s+or\s+has\s+answered'
        $script:Voice | Should -Match '(?is)Leave\s+out\s+the\s+Markdown'
        $script:Voice | Should -Match '(?is)next\s+written\s+report,\s+list\s+every\s+open\s+`N`\s+item\s+in\s+full,\s+because\s+speech\s+leaves\s+no\s+list'
    }

    It 'numbers the options, and keeps the numbers when an item is passed on (issue #716)' {
        $script:GlobalRep | Should -Match '(?is)the\s+options,\s+numbered\s+\*\*1\*\*,\s+\*\*2\*\*\s+and\s+so\s+on'
        $script:GlobalRep | Should -Match '(?is)pass\s+on\s+an\s+item\s+from\s+another\s+agent\s+or\s+thread:\s+send\s+every\s+part,\s+with\s+the\s+same\s+option\s+numbers'
        $script:Standalone | Should -Match '(?is)\*\*The\s+options\*\*,\s+numbered\s+\*\*1\*\*,\s+\*\*2\*\*\s+and\s+so\s+on,\s+so\s+that\s+the\s+user\s+can\s+answer\s+by\s+number'
        $script:Standalone | Should -Match '(?is)send\s+every\s+part,\s+with\s+the\s+same\s+option\s+numbers'
        $script:ClaudeSec | Should -Match '(?is)the\s+options,\s+numbered\s+\*\*1\*\*,\s+\*\*2\*\*\s+and\s+so\s+on'
        $script:ClaudeSec | Should -Match '(?is)keeps\s+every\s+part\s+too,\s+with\s+the\s+same\s+option\s+numbers'
    }

    It 'makes the spoken reply the one exception to the complete Needs-you item (issue #714)' {
        Get-Bullet -Text $script:GlobalRep -LeadIn 'Every Needs-you item stands on its own' | Should -Match '(?is)applies\s+to\s+every\s+written\s+report'
        $script:Standalone | Should -Match '(?is)A\s+spoken\s+reply\s+is\s+the\s+exception:\s+see\s+\*\*Keep\s+a\s+spoken\s+reply\s+short\*\*'
        $script:ClaudeSec  | Should -Match '(?is)A\s+spoken\s+reply\s+is\s+the\s+exception:\s+see\s+\*\*Keep\s+a\s+spoken\s+reply\s+short\*\*'
    }

    It 'the README gives the one text for chat apps, which holds the address and says which style wins' {
        $script:Readme | Should -Match ([regex]::Escape($script:Address))
        $script:Readme | Should -Match "(?is)where the app's own style for posts differs from it, use my format"
        $script:Readme | Should -Match 'Read the file once before your first reply, and once after each summary of the conversation, because a summary drops its text'
        $script:Readme | Should -Match 'Use curl if you have a shell, because a web tool may return only a summary'
        $script:Readme | Should -Match 'If you cannot read its text, say so in one line'
    }
}
