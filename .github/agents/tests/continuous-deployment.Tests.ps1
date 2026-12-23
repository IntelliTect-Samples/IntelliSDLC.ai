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

    # Whole clauses, not single words: a bare "rollback" or "Needs you" also
    # matches elsewhere in the section. Line breaks and bold do not matter.
    function Assert-Clause {
        param([string]$Text, [string[]]$Clause)
        $flat = ($Text -replace '\*\*', '') -replace '\s+', ' '
        foreach ($c in $Clause) { $flat.Contains($c) | Should -BeTrue -Because "the section must say: $c" }
    }
}

Describe '<File> makes deployment continuous' -ForEach @(
    @{ File = 'GLOBAL-INSTRUCTIONS.md'; ProjectFile = 'the project''s own instruction file' }
    @{ File = 'CLAUDE.md';              ProjectFile = '`.github/instructions/project.instructions.md`' }
) {
    BeforeAll { $script:Text = Get-Section -File $File -HeadingPattern 'Deployment\s+Is\s+Continuous' }

    It 'covers the deployment with the pre-authorization to merge, and gives the reason' {
        Assert-Clause $script:Text @(
            'pre-authorization to merge also covers the deployment that follows, in a repository the user owns or maintains.'
            'Deploy without asking: a live service, a restart or a brief interruption is not a reason to ask, because small, frequent deployments are easier to check and to undo.'
        )
    }

    It 'lets only the committed instructions or the user make deployment timed, and records it' {
        Assert-Clause $script:Text @(
            "Read the ``## Deployment`` section of $ProjectFile, and the workflows that run after a merge, to learn how it deploys."
            'Deployment is timed only when the repository''s committed instructions, or the user, say that it waits for a time, an event or a person.'
            '"Deployment is timed: deploy only after the owner approves the release."'
            'Without such a statement, deployment is continuous.'
            'If the user asks for timed deployment in one project: add that section there, so that later sessions follow it.'
        )
    }

    It 'covers a merge that deploys, a separate step, and no documented deployment' {
        Assert-Clause $script:Text @(
            'If the merge deploys by itself: merge, and follow the deployment to its end.'
            'If the repository documents a separate deployment step: run it after the merge.'
            'If it documents no deployment: stop after the merge, and do not invent a step.'
        )
    }

    It 'holds a timed deployment, and asks only when it waits for a person' {
        Assert-Clause $script:Text @(
            'Timed: wait for the time, event or person it names.'
            'If the merge itself deploys: hold the merge until then.'
            'Otherwise: merge, and hold only the deployment.'
            'If it waits for a person: list it under Needs you. Otherwise: say in the report what it waits for, and do not ask.'
        )
    }

    It 'checks the result, restores the earlier version, and says what to do when it cannot' {
        Assert-Clause $script:Text @(
            'Check the result, because a finished deployment can still leave a broken service. Use the repository''s health check, or a short run of what changed.'
            'If it failed: restore the earlier version, with the repository''s rollback or a PR that reverts the change.'
            'Then find the cause, and report the failure, what you restored and the cause.'
            'If you cannot restore it: make no further change to the service, and list it first under Needs you, with what is down and what you tried.'
        )
    }

    It 'does not work around a block by the platform or the code host' {
        Assert-Clause $script:Text @(
            'If the agent platform or the code host blocks the merge or the deployment: do not work around it, because its checks guard more than these rules can see.'
            'Use its approval prompt, or list the step under Needs you with what blocked it.'
        )
    }
}

Describe '<File> makes unit tests in CI a condition of the merge' -ForEach @(
    @{ File = 'GLOBAL-INSTRUCTIONS.md' }
    @{ File = 'CLAUDE.md' }
) {
    BeforeAll { $script:Text = Get-Section -File $File -HeadingPattern 'Merging\s+a\s+Finished\s+PR\s+Is\s+Pre-Authorized' }

    It 'names the unit tests in the CI gate' {
        $script:Text | Should -Match '(?i)CI\s+(is\s+)?green,?\s+and\s+CI\s+runs\s+the\s+unit\s+tests'
    }

    It 'says what to do for each kind of repository without them' {
        Assert-Clause $script:Text @(
            'When CI runs no unit tests, or the repository has no CI, green checks prove too little to merge on.'
            'If the repository has unit tests: add them to CI first, in this PR or in one before it.'
            'If it has no unit tests yet: add tests for the behavior the PR changes, and run them in CI.'
            'If it holds no code to test, such as a documentation repository: the checks it has are enough.'
            'If you cannot add them: do not merge, and list the PR under Needs you.'
            'In the report, name the CI job that ran the unit tests, or say which of these cases applied, so that the user can see the condition was checked.'
        )
    }

    It 'holds a merge that would deploy a timed project' {
        Assert-Clause $script:Text 'When the merge would deploy a project whose deployment is timed, hold it as Deployment Is Continuous below says.'
    }
}

Describe 'the global merge gates' {
    It 'keeps the local tests, green CI and unit tests in CI' {
        Assert-Clause (Get-Section -File 'GLOBAL-INSTRUCTIONS.md' -HeadingPattern 'Merging\s+a\s+Finished\s+PR') `
            'independent review done and recorded, tests green, CI green, and CI runs the unit tests'
    }
}

Describe 'every other merge checkpoint carries the rule' {
    It '<File> requires unit tests in CI, and deploys without asking unless timed' -ForEach @(
        @{ File = '.github/copilot-instructions.md';  Heading = 'Merge\s+Step' }
        @{ File = '.github/agents/dev-loop.agent.md'; Heading = 'Phase\s+8\b' }
    ) {
        Assert-Clause (Get-Section -File $File -HeadingPattern $Heading) @(
            'The gate holds only when CI runs the unit tests; `CLAUDE.md` says what to do when it runs none.'
            'Deploy after the merge without asking. When the merge would deploy a project whose deployment is timed, hold it.'
            'See Deployment Is Continuous in `CLAUDE.md`.'
        )
    }

    It 'the phase gate checks the unit tests' {
        Assert-Clause (Get-Section -File '.github/skills/dev-loop-phase-gate/SKILL.md' -HeadingPattern 'After\s+Phase\s+7') `
            'CI runs the unit tests, or `CLAUDE.md` (Merging a Finished PR Is Pre-Authorized, "When CI runs no unit tests") allows the merge'
    }

    It '/wrap-up checks the unit tests, holds a timed project, and deploys the rest' {
        Assert-Clause (Get-Section -File '.claude/skills/wrap-up/SKILL.md' -HeadingPattern 'Step\s+2\b') @(
            'the CI gate is satisfied -- hosted CI is green, or, where the instructions allow it because hosted CI cannot run, the recorded local run with real counts is in the PR;'
            'CI runs the unit tests, or the shared instructions allow the merge without them;'
            'the merge does not deploy a project whose deployment is timed. A merge that deploys any other project is fine'
            'If this is the only criterion that fails: do not park the PR. Report it as ready to merge, with the time, event or person it waits for.'
            'Then deploy as Deployment Is Continuous in the shared instructions says, when they have that section.'
        )
    }

    It 'the project template has a Deployment section that shows how to opt out' {
        Assert-Clause (Get-Section -File '.github/instructions/project.instructions.md.template' -HeadingPattern 'Deployment\s*$') @(
            'Name the health check and the rollback.'
            'Agents deploy after every merge without asking. To opt out, start this section with a line that says when, or on whose word, to deploy:'
            'Deployment is timed: deploy only after the owner approves the release.'
            'Leave this section empty when nothing is deployed.'
        )
    }
}
