#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "merging a finished PR is pre-authorized" (issue #499).
#
# Sessions stopped at the end of a finished dev loop to ask permission to merge,
# even though Phase 8 was already autonomous. Three causes: no explicit durable
# authorization (so a harness's confirm-outward-actions default won), a CI gate
# that cannot be met when hosted CI cannot run at all, and the mandatory review
# being conflated with an optional permission. These tests pin the statement of
# each fix in all three instruction files, scoped to the section that carries
# it, so a revert of any one file fails here.

BeforeAll {
    $script:RepoRoot   = Resolve-Path (Join-Path $PSScriptRoot '..\..\..\') | Select-Object -ExpandProperty Path
    $script:ClaudeMd   = Join-Path $script:RepoRoot 'CLAUDE.md'
    $script:DevLoop    = Join-Path $script:RepoRoot '.github/agents/dev-loop.agent.md'
    $script:CopilotIns = Join-Path $script:RepoRoot '.github/copilot-instructions.md'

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

    # The three places a session reads the merge rule, each scoped to the
    # section that states it.
    $script:Sections = @{
        'CLAUDE.md merge section'               = Get-Section -Path $script:ClaudeMd   -HeadingPattern 'Merging\s+a\s+Finished\s+PR\s+Is\s+Pre-Authorized'
        'copilot-instructions.md Merge Step'    = Get-Section -Path $script:CopilotIns -HeadingPattern 'Merge\s+Step'
        'dev-loop.agent.md Phase 8'             = Get-Section -Path $script:DevLoop    -HeadingPattern 'Phase\s+8\b'
    }
}

Describe 'each merge rule states the authorization, the report, and the exceptions' -ForEach @(
    @{ Name = 'CLAUDE.md merge section' }
    @{ Name = 'copilot-instructions.md Merge Step' }
    @{ Name = 'dev-loop.agent.md Phase 8' }
) {
    BeforeAll { $script:Text = $script:Sections[$Name] }

    It '<Name> exists' {
        $script:Text | Should -Not -BeNullOrEmpty
    }

    It '<Name> states merging is pre-authorized, without asking' {
        $script:Text | Should -Match '(?i)pre-authori[sz]ed'
        $script:Text | Should -Match '(?i)without\s+asking'
    }

    It '<Name> replaces the permission prompt with a report' {
        $script:Text | Should -Match '(?i)then\s+report'
        $script:Text | Should -Match '(?i)Task\s+Complete\s+Summary'
    }

    It '<Name> keeps the independent review mandatory while dropping the permission' {
        $script:Text | Should -Match '(?i)independent\s+review\s+is\s+(still\s+)?mandatory'
        $script:Text | Should -Match '(?i)permission\s+is\s+not'
    }

    It '<Name> names the hold label as a reason to stop' {
        $script:Text | Should -Match '`hold`'
    }

    It '<Name> names missing reviewer-model evidence as a reason to stop' {
        $script:Text | Should -Match '(?i)reviewer(''s)?\s+model\s+(is\s+)?not\s+recorded|reviewing\s+model\s+(is\s+)?not\s+recorded'
    }

    It '<Name> names another session''s or author''s PR as a reason to stop' {
        $script:Text | Should -Match '(?i)another\s+session'
    }

    It '<Name> names an out-of-design change as a reason to stop' {
        $script:Text | Should -Match '(?i)outside\s+the\s+approved\s+design'
    }

    It '<Name> lets a developer-confirmed local CI run stand in when hosted CI cannot run' {
        $script:Text | Should -Match '(?i)hosted\s+CI\s+(cannot|can''t)\s+run'
        $script:Text | Should -Match '(?i)developer-confirmed'
        $script:Text | Should -Match '(?i)real\s+counts'
    }

    It '<Name> keeps a hosted CI run that failed as a hard stop' {
        $script:Text | Should -Match '(?i)hosted\s+CI\s+ran\s+and\s+failed'
        $script:Text | Should -Match '(?i)pre-existing\s+on\s+`?main`?'
    }

    It '<Name> requires the local-CI confirmation to be verifiable by any session' {
        # "Recorded" alone let a personal memory note count as the record --
        # something no other session or reviewer can see.
        $script:Text | Should -Match '(?i)verifiable\s+by\s+any\s+session'
        $script:Text | Should -Match '(?i)timestamped\s+developer\s+comment'
        $script:Text | Should -Match '(?i)committed\s+instructions\s+or\s+config'
        $script:Text | Should -Match '(?i)(personal|session-local)\s+memory\s+note\s+does\s+not\s+count'
    }

    It '<Name> names the daily hosted-CI recheck and leaves its mechanics to the runner' {
        $script:Text | Should -Match '(?i)re-?checked\s+daily'
        $script:Text | Should -Match '(?i)switch(es)?\s+back'
        $script:Text | Should -Match '(?i)not\s+implemented\s+by\s+hand'
    }
}

Describe 'the hosted-CI exception reaches the other CI checkpoints' {
    It 'the dev-loop-phase-gate Phase 7 checklist qualifies its CI item and points at CLAUDE.md' {
        $gate = Get-Section -Path (Join-Path $script:RepoRoot '.github/skills/dev-loop-phase-gate/SKILL.md') -HeadingPattern 'After\s+Phase\s+7'
        $gate | Should -Not -BeNullOrEmpty
        $ciItem = [regex]::Match($gate, '(?ims)^- \[ \] CI workflows are green.*?(?=^- \[ \]|\z)').Value
        $ciItem | Should -Not -BeNullOrEmpty
        $ciItem | Should -Match '(?i)hosted\s+CI\s+(cannot|can''t)\s+run'
        $ciItem | Should -Match 'CLAUDE\.md'
    }

    It 'dev-loop Phase 7 step 4 cross-references the Phase 8 exception' {
        $step4 = Get-Section -Path $script:DevLoop -HeadingPattern 'Step\s+4:\s+Verify\s+CI'
        $step4 | Should -Not -BeNullOrEmpty
        $step4 | Should -Match '(?i)hosted\s+CI\s+(cannot|can''t)\s+run'
        $step4 | Should -Match '(?i)Phase\s+8'
    }

    It '<File> qualifies every bare "CI green" precondition' -ForEach @(
        @{ File = '.github/agents/dev-loop.agent.md' }
        @{ File = '.github/copilot-instructions.md' }
    ) {
        $raw = Get-Content -LiteralPath (Join-Path $script:RepoRoot $File) -Raw
        $bare = [regex]::Matches($raw, '(?i)CI\s+green(?!\s+\(or\s+the\s+hosted-CI-unavailable\s+exception)')
        $bare.Count | Should -Be 0 -Because "every 'CI green' in $File must carry the hosted-CI-unavailable qualifier"
    }
}

Describe 'no bare "CI is red" rule survives without the hosted-CI qualification' {
    # A bare "never merge while CI is red" is the rule a session could not
    # satisfy when hosted CI cannot run at all. Every paragraph that still says
    # it must also say what hosted CI being unavailable means.
    It '<File> qualifies every CI-is-red paragraph' -ForEach @(
        @{ File = 'CLAUDE.md' }
        @{ File = '.github/copilot-instructions.md' }
        @{ File = '.github/agents/dev-loop.agent.md' }
    ) {
        $raw = Get-Content -LiteralPath (Join-Path $script:RepoRoot $File) -Raw
        $paragraphs = $raw -split '(?:\r?\n){2,}'
        $offending = @($paragraphs | Where-Object { $_ -match '(?i)CI\s+is\s+red' -and $_ -notmatch '(?i)hosted\s+CI' })
        $offending | Should -BeNullOrEmpty -Because "each 'CI is red' paragraph in $File must say how an unavailable hosted CI is handled"
    }
}

Describe 'the hosted-CI exception names where the local run happens (issue #653)' {
    # The exception said a local run satisfies the gate but not where it runs,
    # so sessions guessed or stopped to ask. The repository now lists its
    # fallback machines, in order, and the shared rule says how to use them.
    It '<Name> sends the local run to the repository''s fallback machines, in order' -ForEach @(
        @{ Name = 'CLAUDE.md merge section' }
        @{ Name = 'copilot-instructions.md Merge Step' }
        @{ Name = 'dev-loop.agent.md Phase 8' }
    ) {
        $text = $script:Sections[$Name]
        $text | Should -Match '(?i)fallback\s+machines'
        $text | Should -Match '(?i)Local\s+CI\s+Fallback'
        $text | Should -Match '(?i)listed\s+order'
        $text | Should -Match '(?i)finishes\s+with\s+failures\s+is\s+a\s+failed\s+check'
        $text | Should -Match '(?i)report-on-use'
        $text | Should -Match '(?i)name\s+the\s+machine'
        $text | Should -Match '(?i)(neither\s+list\s+names\s+a\s+machine|neither\s+list\s+names\s+a\s+fallback\s+machine)'
        $text | Should -Match '(?i)no\s+developer\s+comment\s+names\s+where\s+to\s+run'
        $text | Should -Match '(?i)(all\s+are|every\s+listed\s+machine\s+is)\s+blocked'
        $text | Should -Match '(?i)do\s+not\s+merge'
        $text | Should -Match '(?i)Needs\s+you'
    }

    It '<Name> points at the canonical rule in CLAUDE.md' -ForEach @(
        @{ Name = 'copilot-instructions.md Merge Step' }
        @{ Name = 'dev-loop.agent.md Phase 8' }
    ) {
        $script:Sections[$Name] | Should -Match '(?i)Where\s+the\s+local\s+run\s+happens\*\*\s+in\s+`CLAUDE\.md`'
    }

    It 'CLAUDE.md states every clause of the canonical rule' {
        $text = $script:Sections['CLAUDE.md merge section']
        $text | Should -Match '(?i)standing\s+confirmation'
        $text | Should -Match '(?i)developer\s+confirms\s+the\s+switch\s+once'
        $text | Should -Match '(?i)project\.instructions\.md'
        $text | Should -Match '(?i)blocked\s+when\s+the\s+run\s+cannot\s+start\s+or\s+cannot\s+finish'
        $text | Should -Match '(?i)do\s+not\s+try\s+the\s+next\s+machine'
        $text | Should -Match '(?i)evidence\s+that\s+hosted\s+CI\s+could\s+not\s+run\s+for\s+this\s+PR''s\s+head\s+commit'
        $text | Should -Match '(?i)pass\s+or\s+fail'
        $text | Should -Match '(?i)numbered\s+Results\s+item'
        $text | Should -Match '(?i)end-of-turn\s+report'
        $text | Should -Match '(?i)each\s+time'
        $text | Should -Match '(?i)what\s+blocked\s+each\s+machine'
    }

    It 'GLOBAL-INSTRUCTIONS.md carries the fallback-machine rule for repositories without the full rules' {
        $text = Get-Section -Path (Join-Path $script:RepoRoot 'GLOBAL-INSTRUCTIONS.md') -HeadingPattern 'Merging\s+a\s+Finished\s+PR'
        $text | Should -Not -BeNullOrEmpty
        $text | Should -Match '(?i)hosted\s+CI\s+cannot\s+run\s+at\s+all'
        $text | Should -Match '(?i)fallback\s+machines'
        $text | Should -Match '(?i)listed\s+order'
        $text | Should -Match '(?i)merge\s+on\s+a\s+passing\s+run'
        $text | Should -Match '(?i)try\s+the\s+next\s+machine\s+only\s+when\s+one\s+is\s+blocked'
        $text | Should -Match '(?i)failed\s+check'
        $text | Should -Match '(?i)name\s+the\s+machine'
        $text | Should -Match '(?i)real\s+counts'
        $text | Should -Match '(?i)cite\s+the\s+error\s+GitHub\s+showed'
        $text | Should -Match '(?i)report-on-use'
        $text | Should -Match '(?i)neither\s+list\s+names\s+a\s+machine'
        $text | Should -Match '(?i)do\s+not\s+merge'
        $text | Should -Match '(?i)Needs\s+you'
        $text | Should -Match '(?i)ran\s+and\s+failed\s+is\s+still\s+a\s+hard\s+stop'
    }

    It '<File> falls back to the list in the user''s personal rules (issue #672)' -ForEach @(
        @{ File = 'CLAUDE.md'; Heading = 'Merging\s+a\s+Finished\s+PR' }
        @{ File = 'GLOBAL-INSTRUCTIONS.md'; Heading = 'Merging\s+a\s+Finished\s+PR' }
    ) {
        $text = Get-Section -Path (Join-Path $script:RepoRoot $File) -HeadingPattern $Heading
        $text | Should -Match '(?i)used-up\s+build\s+minutes'
        $text | Should -Match '(?i)lists?\s+none:\s+use\s+the\s+\*\*CI\s+Fallback\*\*'
        $text | Should -Match '(?i)user''s\s+personal\s+rules'
        $text | Should -Match '(?i)agents/INSTRUCTIONS\.md'
        $text | Should -Match '(?i)<login>/personal-config'
        $text | Should -Match '(?i)read\s+it\s+there\s+if'
        $text | Should -Match '(?i)do\s+not\s+run\s+a\s+PR\s+from\s+a\s+fork\s+on\s+a\s+machine\s+from\s+either\s+list'
        $text | Should -Match '(?i)executes\s+its\s+code\s+on\s+the\s+user''s\s+computer'
        $text | Should -Match '(?i)fork\s+PR\s+waits\s+for\s+hosted\s+CI'
        $text | Should -Match '(?i)repository\s+lists\s+none\s+and\s+you\s+cannot\s+read\s+the\s+personal\s+list'
    }

    It '<Name> carries the personal-rules fallback in its short form (issue #672)' -ForEach @(
        @{ Name = 'copilot-instructions.md Merge Step' }
        @{ Name = 'dev-loop.agent.md Phase 8' }
    ) {
        $text = $script:Sections[$Name]
        $text | Should -Match '(?i)lists\s+none:\s+use\s+the\s+\*\*CI\s+Fallback\*\*\s+list\s+in\s+the\s+user''s\s+personal\s+rules'
        $text | Should -Match '(?i)do\s+not\s+run\s+a\s+PR\s+from\s+a\s+fork\s+on\s+a\s+machine\s+from\s+either\s+list'
        $text | Should -Match '(?i)executes\s+its\s+code\s+on\s+the\s+user''s\s+computer'
        $text | Should -Match '(?i)fork\s+PR\s+waits\s+for\s+hosted\s+CI'
        $text | Should -Match '(?i)repository\s+lists\s+none\s+and\s+you\s+cannot\s+read\s+the\s+personal\s+list'
    }

    It '<Name> accepts the committed personal list as the confirmation (issue #672)' -ForEach @(
        @{ Name = 'CLAUDE.md merge section' }
        @{ Name = 'copilot-instructions.md Merge Step' }
        @{ Name = 'dev-loop.agent.md Phase 8' }
    ) {
        $script:Sections[$Name] | Should -Match '(?i)personal\s+rules,\s+which\s+is\s+committed\s+and\s+which\s+the\s+user''s\s+sessions\s+can\s+read'
    }

    It 'CLAUDE.md treats either list as the standing confirmation (issue #672)' {
        $script:Sections['CLAUDE.md merge section'] | Should -Match '(?i)either\s+list\s+is\s+committed,\s+so\s+it\s+is\s+the\s+developer''s\s+standing\s+confirmation'
    }

    It 'the template and the README say where the personal list goes (issue #672)' {
        $template = Get-Section -Path (Join-Path $script:RepoRoot '.github/instructions/project.instructions.md.template') -HeadingPattern 'Local\s+CI\s+Fallback'
        $template | Should -Match '(?i)\*\*CI\s+Fallback\*\*\s+list\s+in\s+the\s+user''s\s+personal\s+rules'
        $template | Should -Match '(?i)stop\s+and\s+ask\s+when\s+that\s+has\s+none'
        Get-Content -LiteralPath (Join-Path $script:RepoRoot 'README.md') -Raw | Should -Match '(?i)\*\*CI\s+Fallback\*\*\s+section'
    }

    It 'the project.instructions.md template has a Local CI Fallback section for the machine list' {
        $text = Get-Section -Path (Join-Path $script:RepoRoot '.github/instructions/project.instructions.md.template') -HeadingPattern 'Local\s+CI\s+Fallback'
        $text | Should -Not -BeNullOrEmpty
        $text | Should -Match '(?i)order\s+to\s+try'
        $text | Should -Match '(?i)report-on-use'
        $text | Should -Match '(?i)standing\s+developer\s+confirmation'
        $text | Should -Match '(?i)leave\s+the\s+list\s+empty'
    }
}

Describe 'the review is recorded in the PR before a merge that runs alone (issue #720)' {
    # A permission check allowed merges only when the PR recorded the review.
    # An agent chained the record and the merge in one command, so the refusal
    # stopped both, and the user was asked to approve an allowed merge.
    BeforeAll {
        $script:Sections['GLOBAL-INSTRUCTIONS.md merge section'] = Get-Section -Path (Join-Path $script:RepoRoot 'GLOBAL-INSTRUCTIONS.md') -HeadingPattern 'Merging\s+a\s+Finished\s+PR\s+Is\s+Pre-Authorized'
    }

    It '<Name> puts the record in a PR comment and the merge in its own command' -ForEach @(
        @{ Name = 'GLOBAL-INSTRUCTIONS.md merge section' }
        @{ Name = 'CLAUDE.md merge section' }
        @{ Name = 'copilot-instructions.md Merge Step' }
        @{ Name = 'dev-loop.agent.md Phase 8' }
    ) {
        $text = $script:Sections[$Name]
        $text | Should -Match '(?i)before\s+the\s+merge,\s+check\s+that\s+a\s+PR\s+comment'
        $text | Should -Match '(?i)names\s+the\s+reviewer''s\s+model,\s+the\s+last\s+commit\s+it\s+read\s+and\s+the\s+outcome'
        $text | Should -Match '(?i)if\s+none\s+does:\s+post\s+it'
        $text | Should -Match '(?i)run\s+the\s+merge\s+without\s+any\s+other\s+step\s+in\s+the\s+same\s+command'
    }

    It '<Name> gives the reasons and the step after a refusal' -ForEach @(
        @{ Name = 'GLOBAL-INSTRUCTIONS.md merge section' }
        @{ Name = 'CLAUDE.md merge section' }
    ) {
        $text = $script:Sections[$Name]
        $text | Should -Match '(?i)other\s+sessions\s+and\s+a\s+permission\s+check\s+see\s+only\s+what\s+the\s+PR\s+shows'
        $text | Should -Match '(?i)post\s+it,\s+and\s+check\s+that\s+it\s+is\s+there'
        $text | Should -Match '(?i)if\s+no\s+review\s+was\s+done,\s+or\s+you\s+cannot\s+name\s+the\s+model:\s+do\s+not\s+write\s+a\s+record,\s+and\s+finish\s+the\s+review\s+first'
        $text | Should -Match '(?i)refuses\s+one\s+step\s+refuses\s+the\s+whole\s+command'
        $text | Should -Match '(?i)had\s+no\s+such\s+record:\s+add\s+the\s+record,\s+and\s+try\s+the\s+merge\s+once\s+more'
        $text | Should -Match '(?i)if\s+the\s+PR\s+had\s+the\s+record,\s+or\s+the\s+second\s+try\s+is\s+refused:\s+follow\s+\*\*Respect\s+a\s+block\*\*\s+below,\s+and\s+say\s+what\s+refused\s+it'
    }

    It '<Name> points at the canonical rule in CLAUDE.md' -ForEach @(
        @{ Name = 'copilot-instructions.md Merge Step' }
        @{ Name = 'dev-loop.agent.md Phase 8' }
    ) {
        $script:Sections[$Name] | Should -Match '(?i)`CLAUDE\.md`\s+says\s+why[^.]*\*\*Record\s+the\s+review\s+in\s+the\s+PR\*\*'
    }

    It '<File> asks for the reviewer''s model in a PR comment, not only in the summary' -ForEach @(
        @{ File = 'CLAUDE.md' }
        @{ File = '.github/agents/dev-loop.agent.md' }
    ) {
        Get-Content -LiteralPath (Join-Path $script:RepoRoot $File) -Raw |
            Should -Match '(?i)in\s+a\s+PR\s+comment\s+before\s+the\s+merge,\s+and\s+in\s+the\s+loop\s+summary'
    }

    It 'the dev loop asks for the last commit and the outcome beside the model' {
        Get-Content -LiteralPath $script:DevLoop -Raw |
            Should -Match '(?i)reviewing\s+model''s\s+name\*\*,\s+the\s+last\s+commit\s+it\s+read\s+and\s+the\s+outcome\s+in\s+a\s+PR\s+comment'
    }

    It 'the general rule for a refused command sends a refused merge here first' {
        Get-Content -LiteralPath (Join-Path $script:RepoRoot 'GLOBAL-INSTRUCTIONS.md') -Raw |
            Should -Match '(?i)if\s+it\s+refuses\s+a\s+merge:\s+first\s+follow\s+\*\*Record\s+the\s+review\s+in\s+the\s+PR\*\*'
    }

    It 'wrap-up merges only when a PR comment records the reviewer''s model' {
        Get-Content -LiteralPath (Join-Path $script:RepoRoot '.claude/skills/wrap-up/SKILL.md') -Raw |
            Should -Match '(?i)a\s+PR\s+comment\s+records\s+the\s+reviewer''s\s+model'
    }
}
