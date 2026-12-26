#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "merge and deploy continuously" (issue #670), and for
# "merge only with green CI, after the dev loop" (issue #684).
#
# Merging a finished PR was pre-authorized, but nothing covered deployment, so
# a session stopped to ask whenever the merge also updated a live service.
# These tests pin each clause of the rule in the global rules and in CLAUDE.md,
# and the pointers to it at the other places where a session decides to merge.
#
# The merge rule had two holes: a repository without code could merge on "the
# checks it has", also when it had none, and a hosted run that failed could be
# excused. The dev loop also stopped for approval of every design.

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

    It 'makes green CI start the deployment, with no agent in the step' {
        Assert-Clause $script:Text @(
            'Continuous: let green CI on the default branch start the deployment, with no agent in the step, because a deployment that needs an agent waits for a session and for permission prompts.'
            'If the deployment starts by itself: merge, and follow it to its end.'
            'If someone must run a documented step: run it after the merge, and request the automated step.'
            'If the project runs a service or publishes something that users install, but documents no deployment: stop after the merge, do not invent a step, and request the automated step.'
            'If it does neither, such as a documentation repository: stop after the merge.'
            'If you cannot tell: stop after the merge, and say so in the report.'
        )
    }

    It 'says how to request the automated step, and what the step must do' {
        Assert-Clause $script:Text @(
            'To request the automated step: file an issue in the project, unless one is open. Link it in the project''s `## Deployment` section and in the report.'
            'Ask for a step that does all of this: - starts only when CI passed on the commit; - checks the result; - restores the earlier version when that check fails.'
            'If the project runs on a Linux server with systemd: name the shared job in the issue. It starts the deployment, and the project adds only a script that deploys, checks and restores: <https://github.com/IntelliTect-Samples/IntelliSDLC.ai/tree/deployed/.github/actions/auto-deploy>.'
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

Describe '<File> merges only when CI passed on the latest commit' -ForEach @(
    @{ File = 'GLOBAL-INSTRUCTIONS.md' }
    @{ File = 'CLAUDE.md' }
) {
    BeforeAll { $script:Text = Get-Section -File $File -HeadingPattern 'Merging\s+a\s+Finished\s+PR\s+Is\s+Pre-Authorized' }

    It 'needs a passing run on the latest commit, for every kind of change' {
        Assert-Clause $script:Text @(
            'Merge only when CI ran on the PR''s latest commit and passed, because a check that did not run proves nothing.'
            'This covers every change, including a documentation-only or generated-file change.'
            'If the repository holds code, CI must run its unit tests.'
        )
    }

    It 'says what to do when CI is pending or did not run on the commit' {
        Assert-Clause $script:Text @(
            'If CI is still running: wait for it.'
            'If CI did not run on that commit, for example because of a path filter or because a workflow opened the PR: make it run there first. Correct the filter, or close and reopen the PR.'
        )
    }

    It 'counts a skipped job only when the change cannot affect it, and never an empty one' {
        Assert-Clause $script:Text @(
            'A skipped job counts as passed only when the repository''s CI skips it because the change cannot affect what it checks, and another job on the same commit checked the change.'
            'A job that checks nothing does not count.'
        )
    }

    It 'accepts a fallback run only when hosted CI cannot run at all' {
        Assert-Clause $script:Text 'The only substitute is a passing run on the fallback machines below, when hosted CI cannot run at all. A repository that has no CI is not that case: add CI.'
    }

    It 'adds CI first, for a repository with code and for one without' {
        Assert-Clause $script:Text @(
            'When the repository has no CI, or its CI leaves out these checks, add them first, in this PR or in one before it:'
            'If the repository holds code: make CI build it and run its unit tests. If it has no unit tests: add tests for the behavior the PR changes.'
            'If it holds no code, such as a documentation repository: make CI check what it holds, such as links, formatting or file syntax.'
            'If you cannot add them: do not merge, and list the PR under Needs you.'
            'In the report, name the CI job that ran the checks, so that the user can see the condition was checked.'
        )
    }

    It 'holds a merge that would deploy a timed project' {
        Assert-Clause $script:Text 'When the merge would deploy a project whose deployment is timed, hold it as Deployment Is Continuous below says.'
    }
}

Describe 'the global merge gates' {
    It 'keeps the review, the local tests and green CI with the unit tests' {
        Assert-Clause (Get-Section -File 'GLOBAL-INSTRUCTIONS.md' -HeadingPattern 'Merging\s+a\s+Finished\s+PR') `
            'independent review done and recorded, tests green, and CI green on the PR''s latest commit, with the unit tests when the repository holds code'
    }
}

Describe 'the CI gate is part of the floor' {
    # A repository can hold an older copy of these rules, which still allows a
    # merge without CI. The global rules must win over that copy.
    It 'no repository instruction and no personal rule relaxes it' {
        $flat = (Get-Content -LiteralPath (Join-Path $script:RepoRoot 'GLOBAL-INSTRUCTIONS.md') -Raw) -replace '\s+', ' '
        Assert-Clause $flat @(
            'The four commit guards below, and the CI gate (Merge only when CI ran on the PR''s latest commit and passed), are a floor: no repository''s instructions relax them, because an older copy of these rules can still allow a merge without CI.'
            'A personal rule wins over a rule here, except the four commit guards and the CI gate, and yields to a repository''s own instructions.'
        )
    }

    It 'the README says the same' {
        Assert-Clause (Get-Content -LiteralPath (Join-Path $script:RepoRoot 'README.md') -Raw) @(
            'The commit guards and the CI gate are a floor;'
            'except the commit guards and the CI gate, and yields to a repository''s own instructions.'
        )
    }
}

Describe 'no shared rule lets a merge skip CI' {
    It '<File> has no way around a CI run that is missing or failed' -ForEach @(
        @{ File = 'GLOBAL-INSTRUCTIONS.md' }
        @{ File = 'CLAUDE.md' }
        @{ File = '.github/copilot-instructions.md' }
        @{ File = '.github/agents/dev-loop.agent.md' }
        @{ File = '.github/skills/dev-loop-phase-gate/SKILL.md' }
        @{ File = '.claude/skills/wrap-up/SKILL.md' }
    ) {
        $flat = (Get-Content -LiteralPath (Join-Path $script:RepoRoot $File) -Raw) -replace '\*\*', '' -replace '\s+', ' '
        $flat | Should -Not -Match 'the checks it has are enough'
        $flat | Should -Not -Match 'unless the identical failure'
        $flat | Should -Not -Match 'allows? the merge( without them)?'
    }

    It '<File> stops on a failed hosted run, also when main fails the same way' -ForEach @(
        @{ File = 'GLOBAL-INSTRUCTIONS.md';           Heading = 'Merging\s+a\s+Finished\s+PR' }
        @{ File = 'CLAUDE.md';                        Heading = 'Merging\s+a\s+Finished\s+PR' }
        @{ File = '.github/copilot-instructions.md';  Heading = 'Merge\s+Step' }
        @{ File = '.github/agents/dev-loop.agent.md'; Heading = 'Phase\s+8\b' }
    ) {
        Assert-Clause (Get-Section -File $File -HeadingPattern $Heading) `
            'a hard stop, also when the same failure is pre-existing on `main`: fix it first, in this PR or in one before it.'
    }
}

Describe 'every change follows the dev loop' {
    BeforeAll { $script:Work = Get-Section -File 'GLOBAL-INSTRUCTIONS.md' -HeadingPattern 'How\s+Work\s+Gets\s+Done' }

    It 'covers every change in every repository, and gives the reason' {
        Assert-Clause $script:Work 'Follow the dev loop for every change, in every repository, because a skipped phase lets an unchecked change through.'
    }

    It 'limits the loop to repository files, and to the agent that owns the task' {
        Assert-Clause $script:Work @(
            'A change is any edit to the files a repository tracks, or a file added to it.'
            'The agent that owns the task runs the loop. A delegated subagent, a reviewer or a verifier does its part inside that loop, and starts none of its own.'
            'In a repository the user does not own, ask before the issue and the PR, as Repositories you do not own says.'
        )
    }

    It 'says where to read the loop, and what to do without a copy or a script' {
        Assert-Clause $script:Work @(
            'Read `.github/agents/dev-loop.agent.md` in the repository.'
            'If it has none: read the public copy at <https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/deployed/.github/agents/dev-loop.agent.md>, and the files it names under the same `deployed/` address.'
            'If you can read neither: follow the phases listed here.'
            'If a script it names is missing: do that step by hand, and say so in the report.'
            'Take the process from the public copy, and the build commands and the merge method from the repository you work in.'
        )
    }

    It 'names the phases, and has a skipped phase reported with the reason' {
        Assert-Clause $script:Work @(
            'Run every phase, sized to the change: design in the issue, worktree, plan, tests first, refactor, functional test, evidence, code review, PR with independent review, merge, cleanup.'
            'Leave out a phase only when the change gives it nothing to act on, such as a functional test for a change with no behavior, and name it in the report, with the reason.'
            'The commit guards, the independent review and green CI apply to every change.'
            'End with green CI, as Merging a Finished PR Is Pre-Authorized below says.'
        )
    }

    It 'treats a clear request as the approval' {
        Assert-Clause $script:Work @(
            'Ask the user to approve the design or the plan only when a real choice is open, because a question about a settled point only delays the work.'
            'A choice is real when the request does not settle it, and one of these holds: it changes the goal, the scope, the cost or the risk; it cannot be undone; another rule reserves it for the user, such as a new command-line option; the user asked to explore an idea.'
            'If a real choice is open: ask, with your recommendation, and wait. If the user cannot answer now: do the work that does not depend on it, and list it under Needs you.'
            'Otherwise the request is the approval: record the design in the issue and carry on.'
        )
    }

    It 'CLAUDE.md scopes the loop to every change, not only a feature' {
        $section = Get-Section -File 'CLAUDE.md' -HeadingPattern 'Development\s+Workflow'
        Assert-Clause $section @(
            'Follow the full dev loop for every change, sized to the change. Execution Guidelines in `.github/agents/dev-loop.agent.md` says when to leave out a phase.'
            'It asks the user only when a real choice is open (Hard Gate in `.github/agents/plan.agent.md`).'
        )
    }

    It 'dev-loop.agent.md does the same' {
        Assert-Clause (Get-Section -File '.github/agents/dev-loop.agent.md' -HeadingPattern 'Execution\s+Guidelines') `
            'Run every phase, sized to the change. Leave out a phase only when the change gives it nothing to act on, such as a functional test for a change with no behavior, and name it in the report, with the reason. The commit guards, the independent review and green CI apply to every change.'
    }
}

Describe 'the user approves a design only when a real choice is open' {
    BeforeAll {
        $script:Gate = Get-Section -File '.github/agents/plan.agent.md' -HeadingPattern 'Hard\s+Gate'
        $script:Loop = '.github/agents/dev-loop.agent.md'
    }

    It 'still needs a recorded design before any implementation' {
        Assert-Clause $script:Gate 'Save a design in the GitHub issue before you write code, scaffold a project or invoke an implementation skill, because an unwritten assumption is the costliest one to fix later.'
        Assert-Clause (Get-Section -File '.github/agents/plan.agent.md' -HeadingPattern 'Anti-Pattern') 'Write it for every change, and save it in the issue.'
    }

    It 'defines a real choice' {
        Assert-Clause $script:Gate @(
            'Ask the user to approve the design only when a real choice is open, because a question about a settled point only delays the work.'
            'A choice is real when the request does not settle it, and at least one of these holds:'
            'it changes the goal, the scope, the cost or the risk;'
            'it cannot be undone;'
            'another rule reserves it for the user, such as a new command-line option;'
            'the user asked to explore an idea, so the goal itself is still open.'
        )
    }

    It 'has an action for an open choice, for none, and for an absent user' {
        Assert-Clause $script:Gate @(
            'If a real choice is open: present the options with your recommendation, and wait for the answer.'
            'If the user cannot answer now: do the work that does not depend on the choice, and list the choice under Needs you.'
            'If no real choice is open: the request is the approval. Record the design and your assumptions in the issue, and carry on.'
            'In both cases the recorded design is the approved design that later phases refer to.'
        )
    }

    It 'dev-loop phase <Phase> points to that gate' -ForEach @(
        @{ Phase = '0'; Clause = 'Classification: Autonomous, unless a real choice is open. The Hard Gate in `plan.agent.md` defines a real choice.' }
        @{ Phase = '2'; Clause = 'After expansion, update the GitHub issue with the expanded task checklist. Ask the user first only when the plan opens a real choice that the design did not settle (Hard Gate in `plan.agent.md`).' }
    ) {
        Assert-Clause (Get-Section -File $script:Loop -HeadingPattern "Phase\s+$Phase\b") $Clause
    }

    It 'the phase table shows both phases as autonomous unless a real choice is open' {
        $table = Get-Section -File $script:Loop -HeadingPattern 'Autonomous\s+Execution'
        foreach ($phase in '0 -- Brainstorm', '2 -- Write Plan') {
            $table | Should -Match "(?m)^\| $phase \| Autonomous \| Ask only when a real choice is open \|"
        }
    }

    It '<File> no longer asks for approval of every design' -ForEach @(
        @{ File = '.github/agents/plan.agent.md' }
        @{ File = '.github/agents/dev-loop.agent.md' }
    ) {
        $flat = (Get-Content -LiteralPath (Join-Path $script:RepoRoot $File) -Raw) -replace '\*\*', '' -replace '\s+', ' '
        $flat | Should -Not -Match '(?i)requires user approval|get (user )?approval|user approved|the user has approved|user approves the plan|after each section|clarifying questions|Socratic|design dialogue|design is locked|\| Interactive \||Classification: Interactive'
    }

    It 'the plan agent asks only about real choices in every step' {
        Assert-Clause (Get-Content -LiteralPath (Join-Path $script:RepoRoot '.github/agents/plan.agent.md') -Raw) @(
            'Asks the user only about real choices, proposes approaches with trade-offs'
            'If a real choice is open (see Hard Gate), ask about it, one question at a time.'
            'from the request and the project; ask the user, one question at a time, only about a real choice (see Hard Gate)'
            'when a real choice is open, present it and wait for the answer'
            'Ask only about a real choice (see Hard Gate), one question at a time'
            'If a real choice is open: present the options with your recommendation and reasoning. Otherwise: record the approach you chose, and why, in the issue'
            'If a real choice is open: present the design with it, and wait for the answer'
            'If a deviation opens a real choice (see Hard Gate): ask the user before you update `Approved Design`. Otherwise: update it, with the reason.'
            'a clear request is the approval (see Hard Gate)'
        )
    }

    It 'the dev loop runs on after the plan, and pauses only for a real choice' {
        Assert-Clause (Get-Content -LiteralPath (Join-Path $script:RepoRoot $script:Loop) -Raw) @(
            'Every phase is autonomous. Phases 0 and 2 stop for the user only when a real choice is open, as the Hard Gate in `plan.agent.md` defines it:'
            'Once the plan is saved (end of Phase 2), execute Phases 3 through 7 as a continuous flow.'
            'A code review finding opens a real choice that the approved design does not settle.'
            'issue updated, any real choice answered.'
        )
    }

    It 'dev-loop phase 7 checks the runs of the latest commit, and adds CI when there is none' {
        Assert-Clause (Get-Section -File $script:Loop -HeadingPattern 'Step\s+4:\s+Verify\s+CI') @(
            'Check that the runs belong to the PR''s latest commit.'
            'If no runs appear because the repository has no CI, add it now, as Merging a Finished PR Is Pre-Authorized in `CLAUDE.md` says.'
        )
    }

    It 'copilot-instructions.md tracks every change, and describes the plan agent the same way' {
        Assert-Clause (Get-Content -LiteralPath (Join-Path $script:RepoRoot '.github/copilot-instructions.md') -Raw) @(
            'Every change must be tracked as a GitHub issue through the full lifecycle:'
            '`@dev-loop` delegates the design to `@plan`, which creates the GitHub issue.'
            'Design and planning -- questions about real choices, approach trade-offs, GitHub issue creation'
        )
    }
}

Describe 'every other merge checkpoint carries the rule' {
    It '<File> requires green CI with unit tests, and deploys without asking unless timed' -ForEach @(
        @{ File = '.github/copilot-instructions.md';  Heading = 'Merge\s+Step' }
        @{ File = '.github/agents/dev-loop.agent.md'; Heading = 'Phase\s+8\b' }
    ) {
        Assert-Clause (Get-Section -File $File -HeadingPattern $Heading) @(
            'The gate holds only when CI ran on the PR''s latest commit and passed, for every change, including a documentation-only or generated-file change.'
            'If the repository holds code, CI must run its unit tests. `CLAUDE.md` says what to do when the repository has no CI, or when CI leaves out these checks.'
            'Deploy after the merge without asking. When the merge would deploy a project whose deployment is timed, hold it.'
            'See Deployment Is Continuous in `CLAUDE.md`.'
        )
    }

    It 'the phase gate checks the latest commit and the unit tests' {
        Assert-Clause (Get-Section -File '.github/skills/dev-loop-phase-gate/SKILL.md' -HeadingPattern 'After\s+Phase\s+7') `
            'CI ran on the PR''s latest commit, and ran the unit tests. If the repository holds no code, CI checked what it holds (Merging a Finished PR Is Pre-Authorized in `CLAUDE.md`)'
    }

    It '/wrap-up checks the latest commit and the unit tests, holds a timed project, and deploys the rest' {
        Assert-Clause (Get-Section -File '.claude/skills/wrap-up/SKILL.md' -HeadingPattern 'Step\s+2\b') @(
            'the CI gate is satisfied -- hosted CI is green, or, where the instructions allow it because hosted CI cannot run, the recorded local run with real counts is in the PR;'
            'that run covers the PR''s latest commit and includes the unit tests. If the repository holds no code, it checks what the repository holds;'
            'the merge does not deploy a project whose deployment is timed. A merge that deploys any other project is fine'
            'If this is the only criterion that fails: do not park the PR. Report it as ready to merge, with the time, event or person it waits for.'
            'Then deploy as Deployment Is Continuous in the shared instructions says, when they have that section.'
        )
    }

    It 'the project template has a Deployment section that shows how to opt out' {
        Assert-Clause (Get-Section -File '.github/instructions/project.instructions.md.template' -HeadingPattern 'Deployment\s*$') @(
            'How green CI on the default branch deploys the change to users: the workflow or the server job that does it.'
            'If someone must still run a command after the merge: give the command, and link the issue that automates it.'
            'Name the health check and the rollback.'
            'Every merge is deployed without asking. To opt out, start this section with a line that says when, or on whose word, to deploy:'
            'Deployment is timed: deploy only after the owner approves the release.'
            'Leave this section empty when nothing is deployed.'
        )
    }
}
