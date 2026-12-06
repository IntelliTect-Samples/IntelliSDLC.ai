#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for "rebase a behind or conflicting PR without asking"
# (issue #626).
#
# Sessions stopped to ask the owner whether to rebase a PR that had fallen
# behind its default branch or conflicted with it. Two gaps let them: the merge
# rule's stop list ("the PR belongs to another session or another author") read
# as covering a rebase of that PR too, and no rule said who rebases a PR that
# belongs to another session.
#
# The owner's direction: a rebase is automatic. Rebase onto the default branch,
# resolve the conflicts, re-run the tests and gates, and force-push. Hand
# another session's rebase to that session, and do it yourself when that
# session cannot be resumed. Never ask the user. A hand-applied rebase is still
# new authorship and needs a fresh independent review; a rebase that applies
# cleanly does not.
#
# The independent review of the first draft (Fable 5.2) found two gaps, now
# pinned here:
#
# - A bare --force-with-lease does not protect a sibling worktree. Worktrees of
#   one clone share refs/remotes/origin/<branch>, so a sibling's push moves the
#   ref the bare lease checks, the lease passes, and the sibling's commits are
#   lost. Only an explicit lease -- the remote tip recorded before the rebase --
#   holds. A helper that rebases another session's PR works in its own
#   worktree and comments the new head SHA, so the owner resets before pushing.
# - The stop-list qualifiers said the list "governs merging, never rebasing"
#   for another *author's* PR too, which read as permission to force-push a
#   collaborator's branch. The rule covers the user's own sessions' PRs only;
#   a PR by another author is not rebased or pushed to without asking.
#
# Each assertion is scoped to the section or paragraph that states the clause,
# with line wraps collapsed, so a revert of any one file fails here and a match
# elsewhere cannot satisfy it.

BeforeAll {
    $script:RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '../../..') | Select-Object -ExpandProperty Path

    # A section is its heading line plus every line up to the next heading of
    # the same or a higher level.
    function script:Get-Section {
        param([string]$Relative, [string]$HeadingPattern)
        $lines = Get-Content -LiteralPath (Join-Path $script:RepoRoot $Relative)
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

    # One paragraph, by its bold lead-in, up to the next blank line.
    function script:Get-Paragraph {
        param([string]$Text, [string]$LeadIn)
        $m = [regex]::Match([string]$Text, "(?ms)^\*\*$LeadIn.*?(?=^\s*$|\z)")
        if ($m.Success) { return $m.Value } else { return $null }
    }

    # One top-level bullet, by its leading text, up to the next top-level
    # bullet or blank line.
    function script:Get-Bullet {
        param([string]$Text, [string]$LeadIn)
        $m = [regex]::Match([string]$Text, "(?ms)^-\s+$LeadIn.*?(?=^-\s|^\s*$|\z)")
        if ($m.Success) { return $m.Value } else { return $null }
    }

    function script:Get-Flat([string]$Text) { ([string]$Text) -replace '\s+', ' ' }
    function script:Get-WordCount([string]$Text) { @((Get-Flat $Text).Trim() -split ' ').Count }

    $script:MergeHeading  = 'Merging\s+a\s+Finished\s+PR\s+Is\s+Pre-Authorized'
    $script:RebaseHeading = 'Rebasing\s+a\s+PR\s+Is\s+Pre-Authorized'

    # The explicit lease, with the remote tip recorded before the rebase.
    $script:ExplicitLease = '--force-with-lease=<branch>:<that-sha>'
    # What every stop list must say instead of a blanket "never rebasing".
    $script:NarrowStop    = '(?i)does not stop a rebase of your own( PR)? or another session''s PR'
}

Describe 'the global floor: rebase without asking (issue #626)' {
    BeforeAll {
        $script:GMerge  = Get-Section -Relative 'GLOBAL-INSTRUCTIONS.md' -HeadingPattern $script:MergeHeading
        $script:GRebase = Get-Paragraph -Text $script:GMerge -LeadIn 'Rebasing needs no approval either'
        $script:GFlat   = Get-Flat $script:GRebase
    }

    It 'has the rebase paragraph inside the merge rule' {
        $script:GRebase | Should -Not -BeNullOrEmpty
    }

    It 'stays short, because the global floor is loaded in every repository' {
        Get-WordCount $script:GRebase | Should -BeLessOrEqual 110
    }

    It 'covers your own PR and the user''s other sessions'' PRs, never another author''s without asking' {
        $script:GFlat | Should -Match '(?i)\*\*Rebasing needs no approval either\*\* for your own PR or another of the user''s sessions'' PRs'
        $script:GFlat | Should -Match '(?i)never rebase or push to another author''s PR without asking'
    }

    It 'records the remote tip, then rebases a PR that falls behind or conflicts onto the default branch' {
        $script:GFlat | Should -Match '(?i)when such a PR falls behind or conflicts with its default branch'
        $script:GFlat | Should -Match '(?i)record the fetched remote tip \(`git rev-parse origin/<branch>`\)'
        $script:GFlat | Should -Match '(?i)rebase onto the default branch and resolve conflicts'
    }

    It 're-runs the tests and gates, then pushes with an explicit lease, never a bare --force or bare lease' {
        $script:GFlat | Should -Match ('(?i)re-run the tests and gates; push with `' + [regex]::Escape($script:ExplicitLease) + '`')
        $script:GFlat | Should -Match '(?i)never a bare `--force` or bare lease: worktrees share remote-tracking refs'
    }

    It 'hands another session''s rebase to that session, and does it in its own worktree when that session cannot be resumed' {
        $script:GFlat | Should -Match '(?i)hand another session''s rebase to that session'
        $script:GFlat | Should -Match '(?i)if it cannot be resumed, do it in your own worktree'
    }

    It 'never asks the user about a rebase' {
        $script:GFlat | Should -Match '(?i)never ask the user about a rebase'
    }

    It 'keeps hand-resolved conflicts as needing a fresh review, and exempts a clean rebase' {
        $script:GFlat | Should -Match '(?i)hand-resolved conflicts need a fresh independent review; a clean rebase does not'
    }

    It 'says the stop list does not stop a rebase of your own or another session''s PR' {
        Get-Flat $script:GMerge | Should -Match '(?i)the PR belongs to someone else, or the change is outside the agreed design\. That list governs merging; it does not stop a rebase of your own or another session''s PR\.'
    }
}

Describe 'copilot-instructions.md: the canonical rebase rule (issue #626)' {
    BeforeAll {
        $script:CRebase = Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern $script:RebaseHeading
        $script:CFlat   = Get-Flat $script:CRebase
    }

    It 'has a Rebasing a PR Is Pre-Authorized section' {
        $script:CRebase | Should -Not -BeNullOrEmpty
    }

    It 'calls a rebase upkeep, done without asking, when the PR falls behind or conflicts' {
        $script:CFlat | Should -Match '(?i)\*\*Rebase without asking\.\*\* A rebase is upkeep, not a decision for the user'
        $script:CFlat | Should -Match '(?i)when a PR in scope falls behind its default branch or conflicts with it'
    }

    It 'covers your own PR and another of the user''s sessions'' PRs, and excludes another author''s PR' {
        $script:CFlat | Should -Match '(?i)this covers your own PR and a PR of another of the user''s sessions\.'
        $script:CFlat | Should -Match '(?i)a PR by another author is not covered: do not rebase or push to it without asking'
    }

    It 'fetches and records the remote tip it rebases from, and checks the branch contains it' {
        $script:CFlat | Should -Match '(?i)1\. Fetch and record the remote tip you rebase from: `git fetch origin <default-branch> <branch>`, then `git rev-parse origin/<branch>`'
        $script:CFlat | Should -Match '(?i)the branch you rebase must contain that tip \(`git merge-base --is-ancestor <that-sha> HEAD`, checked before the rebase\)'
        $script:CFlat | Should -Match '(?i)`git rebase origin/<default-branch>`'
    }

    It 'resets to the remote tip only when no local commit would be lost, and otherwise rebases onto it' {
        # The guard can fail when nothing moved: a branch rebased locally but
        # not pushed, with the tip re-recorded later. An unconditional "reset"
        # there drops commits the remote lacks (re-review of #626).
        $script:CFlat | Should -Match '(?i)reset only when you have no commits the remote lacks \(`git cherry <that-sha> HEAD` shows no `\+` line\); otherwise rebase them onto the remote tip'
        $script:CFlat | Should -Not -Match '(?i)and reset to or rebase onto the remote tip first'
    }

    It 'starts again at step 1 when the push is refused, never just updating the SHA' {
        # Re-recording the SHA alone would make the next push discard the
        # sibling's commits that caused the refusal.
        $script:CFlat | Should -Match '(?i)if the push is refused, start again at step 1; never just update the SHA and push again'
    }

    It 'resolves the conflicts as its own step' {
        $script:CFlat | Should -Match '(?i)2\. Resolve the conflicts'
    }

    It 're-runs the tests and every gate the PR already passed, and names the gates' {
        $script:CFlat | Should -Match '(?i)re-run the tests and every gate the PR already passed -- build, tests, static analysis, and the dry run'
    }

    It 'pushes with an explicit lease, never a bare --force, and never relies on a bare lease' {
        $script:CFlat | Should -Match ('(?i)push with an explicit lease: `git push ' + [regex]::Escape($script:ExplicitLease) + ' origin HEAD:<branch>`')
        $script:CFlat | Should -Match '(?i)never use a bare `--force`, and do not rely on a bare `--force-with-lease`'
    }

    It 'explains why only the explicit SHA holds, without promising more' {
        $script:CFlat | Should -Match '(?i)a bare lease checks `refs/remotes/origin/<branch>`, which every worktree of the clone shares'
        $script:CFlat | Should -Match '(?i)the explicit SHA is what makes the lease hold when worktrees share remote-tracking refs'
        $script:CFlat | Should -Match '(?i)this applies to every rebase, your own PR included, because any session can share the clone'
        $script:CFlat | Should -Not -Match '(?i)the lease refuses the push when the remote branch moved after your last fetch'
    }

    It 'hands another session''s rebase to that session, found from its claim' {
        $script:CFlat | Should -Match '(?i)when a PR of another of the user''s sessions blocks your work and needs a rebase, hand the rebase to that session without asking'
        $script:CFlat | Should -Match '(?i)it has the context'
        $script:CFlat | Should -Match '(?i)find that session from the claim on the PR''s issue'
        $script:CFlat | Should -Match '(?i)see \*\*Claims\*\*'
        Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern 'Claims' | Should -Not -BeNullOrEmpty
    }

    It 'defines "cannot be resumed" by the claim, in one sentence' {
        $script:CFlat | Should -Match '(?i)it cannot be resumed when the claim has no session ID, the claim''s host is another machine, the claim is stale per \*\*Claims\*\*, or the session does not answer\.'
    }

    It 'does the rebase itself in its own worktree, never in that session''s, and comments the new head SHA' {
        $script:CFlat | Should -Match '(?i)then do the rebase yourself, in your own worktree -- detached at the remote tip, or on a temporary local branch -- never inside that session''s worktree'
        $script:CFlat | Should -Match '(?i)comment on the PR with your session''s name and the new head SHA, so the owning session resets to the remote before it pushes again'
        $script:CFlat | Should -Match '(?i)never raise the rebase as a question for the user'
    }

    It 'keeps the review after a clean rebase, and requires a fresh one after hand-resolved conflicts' {
        $script:CFlat | Should -Match '(?i)a rebase that applies cleanly keeps the independent review the PR already has'
        $script:CFlat | Should -Match '(?i)conflicts resolved by hand do not'
        $script:CFlat | Should -Match '(?i)fresh independent review'
        $script:CFlat | Should -Match '(?i)before the PR merges'
        $script:CFlat | Should -Match '(?i)\*\*Concurrent Session Safety\*\*'
    }

    It 'says rebasing is not merging, and the stop list still governs the merge' {
        $script:CFlat | Should -Match '(?i)\*\*Rebasing is not merging\.\*\*'
        $script:CFlat | Should -Match '(?i)governs merging\. It does not stop a rebase of your own PR or another session''s PR'
        $script:CFlat | Should -Match '(?i)still governs the merge of a PR you rebased for another session'
    }

    It 'points the Merge Step stop list at the rebase rule, scoped to your own or another session''s PR' {
        $step = Get-Flat (Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern 'Merge\s+Step')
        $step | Should -Match '(?i)or the change is outside the approved design\. This list governs merging\. It does not stop a rebase of your own or another session''s PR: see \*\*Rebasing a PR Is Pre-Authorized\*\*'
    }

    It 'says in the Merge Step which rebase changes the reviewed diff' {
        $step = Get-Flat (Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern 'Merge\s+Step')
        $step | Should -Match '(?i)read the latest diff \(a rebase that applies cleanly does not change which diff was reviewed; a hand-resolved one does\)'
    }

    It 'keeps "a hand-applied rebase is new authorship" and adds that a clean rebase is not' {
        $safety = Get-Section -Relative '.github/copilot-instructions.md' -HeadingPattern 'Concurrent\s+Session\s+Safety'
        $bullet = Get-Flat (Get-Bullet -Text $safety -LeadIn '\*\*A hand-applied rebase is new authorship\.\*\*')
        $bullet | Should -Match '(?i)needs a fresh independent review, not the one the pre-rebase diff received'
        $bullet | Should -Match '(?i)a rebase that applies cleanly is not new authorship: it keeps that review'
        $bullet | Should -Match '(?i)rebasing your own or another session''s PR needs no approval'
    }
}

Describe 'CLAUDE.md: the rebase rule beside the merge rule (issue #626)' {
    BeforeAll {
        $script:LRebase = Get-Section -Relative 'CLAUDE.md' -HeadingPattern $script:RebaseHeading
        $script:LFlat   = Get-Flat $script:LRebase
    }

    It 'has a Rebasing a PR Is Pre-Authorized section' {
        $script:LRebase | Should -Not -BeNullOrEmpty
    }

    It 'rebases your own or another session''s behind or conflicting PR without asking' {
        $script:LFlat | Should -Match '(?i)when your PR, or a PR of another of the user''s sessions, falls behind its default branch or conflicts with it, rebase it onto the default branch and resolve the conflicts without asking'
    }

    It 'excludes another author''s PR' {
        $script:LFlat | Should -Match '(?i)a PR by another author is not covered: do not rebase or push to it without asking'
    }

    It 'fetches first, requires the branch to contain the recorded tip, and pushes with an explicit lease, never a bare --force or bare lease' {
        $script:LFlat | Should -Match '(?i)fetch first and record the remote tip \(`git rev-parse origin/<branch>`\); the branch must contain that tip before you rebase \(`git merge-base --is-ancestor <that-sha> HEAD`\)'
        $script:LFlat | Should -Match ('(?i)push with an explicit lease: `git push ' + [regex]::Escape($script:ExplicitLease) + '`')
        $script:LFlat | Should -Match '(?i)never use a bare `--force`, and do not rely on a bare `--force-with-lease`'
        $script:LFlat | Should -Match '(?i)only the explicit SHA makes the lease hold'
    }

    It 'hands another session''s rebase to that session, or does it in its own worktree and comments the new head SHA' {
        $script:LFlat | Should -Match '(?i)hand the rebase to that session without asking'
        $script:LFlat | Should -Match '(?i)if it cannot be resumed, rebase it yourself in your own worktree, never in that session''s, and comment the new head SHA on the PR'
        $script:LFlat | Should -Match '(?i)never raise a rebase as a question for the user'
    }

    It 'keeps hand-resolved conflicts as new authorship, and exempts a clean rebase' {
        $script:LFlat | Should -Match '(?i)rebasing is not merging'
        $script:LFlat | Should -Match '(?i)\*\*A hand-applied rebase is new authorship\*\*'
        $script:LFlat | Should -Match '(?i)fresh independent review'
        $script:LFlat | Should -Match '(?i)a rebase that applies cleanly does not'
    }

    It 'points at the canonical rule in copilot-instructions.md' {
        $script:LFlat | Should -Match ([regex]::Escape('[`.github/copilot-instructions.md`](./.github/copilot-instructions.md)'))
    }

    It 'says the merge stop list governs merging that PR, and does not stop a rebase of your own or another session''s PR' {
        $merge = Get-Flat (Get-Section -Relative 'CLAUDE.md' -HeadingPattern $script:MergeHeading)
        $merge | Should -Match '(?i)the PR belongs to another session or another author -- this governs merging that PR; it does not stop a rebase of your own or another session''s PR'
    }
}

Describe 'dev-loop.agent.md: rebase without asking in Phase 7 and Phase 8 (issue #626)' {
    BeforeAll {
        $script:Step1  = Get-Flat (Get-Section -Relative '.github/agents/dev-loop.agent.md' -HeadingPattern 'Step\s+1:\s+Rebase')
        $script:Phase8 = Get-Flat (Get-Section -Relative '.github/agents/dev-loop.agent.md' -HeadingPattern 'Phase\s+8\b')
    }

    It 'Phase 7 Step 1 rebases without asking, now and whenever the PR falls behind later' {
        $script:Step1 | Should -Match '(?i)rebase \*\*without asking\*\* -- here, and whenever the PR later falls behind `main` or conflicts with it'
        $script:Step1 | Should -Match '(?i)conflicts resolved by hand are new authorship'
        $script:Step1 | Should -Match '(?i)a rebase that applies cleanly keeps the earlier review'
        $script:Step1 | Should -Match '(?i)\*\*Rebasing a PR Is Pre-Authorized\*\*'
    }

    It 'Phase 7 Step 1 excludes another author''s PR' {
        $script:Step1 | Should -Match '(?i)this covers your own PR and another session''s PR, not another author''s: ask before you rebase or push to that'
    }

    It 'Phase 7 Step 1 code block fetches the PR branch, records its tip and checks containment before the rebase' {
        $raw   = Get-Section -Relative '.github/agents/dev-loop.agent.md' -HeadingPattern 'Step\s+1:\s+Rebase'
        $block = [regex]::Match([string]$raw, '(?s)```bash\n(.*?)\n```').Groups[1].Value
        $block | Should -Not -BeNullOrEmpty
        $fetch = $block.IndexOf('git fetch origin main <branch>')
        $tip   = $block.IndexOf('git rev-parse origin/<branch>')
        $check = $block.IndexOf('git merge-base --is-ancestor <that-sha> HEAD')
        $base  = $block.IndexOf('git rebase origin/main')
        $fetch | Should -BeGreaterOrEqual 0 -Because 'the block fetches the PR branch, not only main'
        $tip   | Should -BeGreaterThan $fetch -Because 'the tip is recorded after the fetch'
        $check | Should -BeGreaterThan $tip -Because 'containment is checked against the recorded tip'
        $base  | Should -BeGreaterThan $check -Because 'the check runs before the rebase'
    }

    It 'Phase 7 Step 1 records the remote tip, requires the branch to contain it, and pushes with an explicit lease' {
        $script:Step1 | Should -Match '(?i)before rebasing a pushed branch, fetch it and record its remote tip \(`git rev-parse origin/<branch>`\)'
        $script:Step1 | Should -Match '(?i)the branch must contain that tip before you rebase'
        $script:Step1 | Should -Match ('(?i)push the rebased branch with an explicit lease, `git push ' + [regex]::Escape($script:ExplicitLease) + '`')
        $script:Step1 | Should -Match '(?i)never a bare `--force` or a bare `--force-with-lease`'
        $script:Step1 | Should -Match '(?i)only the explicit SHA makes the lease hold'
    }

    It 'Phase 8 says its stop list does not stop a rebase of your own or another session''s PR' {
        $script:Phase8 | Should -Match '(?i)or the change is outside the approved design\. This list governs merging\. It does not stop a rebase of your own or another session''s PR'
    }

    It 'Phase 8 says which rebase changes the reviewed diff' {
        $script:Phase8 | Should -Match '(?i)a rebase that applies cleanly does not change which diff was reviewed, a hand-resolved one does'
    }
}

Describe 'wrap-up allows only the explicit lease push a rebase needs (issue #626)' {

    It 'its Never list still bans a force-push, except an explicit lease after rebasing your own or another session''s PR' {
        $never = Get-Section -Relative '.claude/skills/wrap-up/SKILL.md' -HeadingPattern 'Never'
        $bullet = Get-Flat (Get-Bullet -Text $never -LeadIn 'Delete unmerged work')
        $bullet | Should -Match ('(?i)or force-push -- except with an explicit lease \(`' + [regex]::Escape('--force-with-lease=<branch>:<sha>') + '`\) after rebasing your own or another session''s PR onto the default branch')
        $bullet | Should -Match '(?i)never a bare `--force` or a bare `--force-with-lease`'
    }
}

Describe 'no stop list reads as covering a rebase, or as licensing one of another author''s PR (issue #626)' {
    # The stop list that made sessions ask about a rebase: every paragraph that
    # says "the PR belongs to another session" (or "to someone else") must say
    # it does not stop a rebase of your own or another session's PR -- and must
    # not say, more broadly, that it governs merging and "never" or "not"
    # rebasing, which would also cover another author's PR.
    It '<File> narrows every belongs-to-another stop list' -ForEach @(
        @{ File = 'GLOBAL-INSTRUCTIONS.md' }
        @{ File = 'CLAUDE.md' }
        @{ File = '.github/copilot-instructions.md' }
        @{ File = '.github/agents/dev-loop.agent.md' }
    ) {
        $raw = Get-Content -LiteralPath (Join-Path $script:RepoRoot $File) -Raw
        $paragraphs = @($raw -split '(?:\r?\n){2,}' | Where-Object { $_ -match '(?i)PR\s+belongs\s+to\s+(another\s+session|someone\s+else)' })
        $paragraphs.Count | Should -BeGreaterThan 0 -Because "$File states the merge rule's stop list"
        $missing = @($paragraphs | Where-Object { (Get-Flat $_) -notmatch $script:NarrowStop })
        $missing | Should -BeNullOrEmpty -Because "each stop list in $File must say it does not stop a rebase of your own or another session's PR"
        $broad = @($paragraphs | Where-Object { (Get-Flat $_) -match '(?i)(never|not)\s+rebasing' })
        $broad | Should -BeNullOrEmpty -Because "no stop list in $File may exempt every rebase, another author's PR included"
    }
}
