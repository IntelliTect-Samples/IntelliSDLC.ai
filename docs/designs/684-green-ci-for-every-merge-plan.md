# Merge only with green CI, follow the dev loop for every change, and ask only about real choices

- Issue: https://github.com/IntelliTect-Samples/IntelliSDLC.ai/issues/684
- PR:    https://github.com/IntelliTect-Samples/IntelliSDLC.ai/pull/687
- Slug:  684-green-ci-for-every-merge

## Overview

Agents may merge a PR on little proof when a repository has no CI, and the dev loop stops for approval of every design. Make green CI a condition of every merge, make every change follow the dev loop, and ask the owner only when a real choice is open.

## The owner's request

> lets add CI to all projects that dont have and then onlly merge with CI. Everything should follow @dev-loop and it should always end with green CI.

Later decisions by the owner:

- The dev loop stops for his approval "Only when there is a real choice". Every phase still runs, and his request itself approves a clear change.
- GitHub itself should block a merge without green CI, first in this repository. This repository already has that ruleset, so this issue changes no setting.

Adding CI to other repositories is separate work.

## User Story

As the owner of several repositories that agents work in
I want every merge to need a passing CI run, and every change to follow the dev loop
So that no unchecked change reaches a default branch, and I am asked only about real choices

## Approved Design

1. **Merge gate.** Merge only when CI ran on the PR's latest commit and passed. This also covers documentation-only and generated-file changes. If CI skipped the commit: make CI run on it first. If the repository holds code: CI runs its unit tests.
2. **No CI yet.** Add it first, in this PR or in one before it. With code: CI builds it and runs its unit tests. Without code: CI checks what the repository holds, such as links, formatting or file syntax. This replaces "the checks it has are enough". If CI cannot be added: do not merge, and list the PR under Needs you. The report names the CI job.
3. **Fallback machines.** Unchanged: a passing run there counts as CI only when hosted CI cannot run at all. The one exception for a hosted run that failed ("the identical failure is pre-existing on `main`") contradicts point 1, so it goes: repair `main` first.
4. **Dev loop everywhere.** `GLOBAL-INSTRUCTIONS.md` says that every change in every repository follows the dev loop, where to read it when the repository has no copy, and what to do when its scripts are missing. Every phase runs, sized to the change. The loop ends with green CI.
5. **Approval.** The design and the plan are written for every change. The user is asked only when a real choice is open: it changes the goal, scope, cost or risk, it cannot be undone, or another rule requires approval. Otherwise the request is the approval. `plan.agent.md` (Hard Gate) holds the rule; other files point to it.

Unchanged: the independent review, the `hold` label, PRs by other authors, timed deployment, and "never ask about a rebase".

## Evidence Plan

- **Change type**: config-docs
- **Artifact format**: markdown
- **Capture command**: `pwsh -File .github/ci/Invoke-PesterSuite.ps1 -Path ./.github`, plus the old-rules / new-rules comparison by subagents, published with `Publish-Evidence.ps1` and `cli-evidence.md.tmpl`
- **Entry-point file**: `.evidence/<phase-id>/evidence.md`

## Acceptance Criteria

- [x] `GLOBAL-INSTRUCTIONS.md` and `CLAUDE.md` state the merge gate, the no-CI cases and the fallback limit
- [x] No file still says that a repository without code may merge on "the checks it has"
- [x] No file still allows a merge when hosted CI ran and failed
- [x] `GLOBAL-INSTRUCTIONS.md` makes every change follow the dev loop, and links the public copy
- [x] The dev loop and the plan agent ask only when a real choice is open
- [x] The merge step, the phase gate and `/wrap-up` agree with the rule
- [x] A Pester test pins each clause, and fails when the clause is reverted

## Implementation Checklist

- [x] **Tests first.** `.github/agents/tests/continuous-deployment.Tests.ps1`: replace the
      block that pinned "the checks it has are enough", and add blocks for the merge gate, the
      removed exceptions, the dev loop scope and the approval rule. Run
      `Invoke-Pester -Path ./.github/agents/tests/continuous-deployment.Tests.ps1`. Expected
      before the rule edits: 36 failed, 15 passed, each on a missing or forbidden clause.
- [x] **Merge gate.** `GLOBAL-INSTRUCTIONS.md` and `CLAUDE.md` (Merging a Finished PR Is
      Pre-Authorized), with the same two paragraphs. Then run
      `./.claude-plugin/Split-GlobalRules.ps1` (still six parts, so `hooks.json` stays).
- [x] **Dev loop for every change.** First bullet of How Work Gets Done in
      `GLOBAL-INSTRUCTIONS.md`; Development Workflow in `CLAUDE.md`; Execution Guidelines in
      `dev-loop.agent.md`.
- [x] **Approval rule.** Hard Gate in `plan.agent.md` holds it; phases 0 and 2 and the phase
      table in `dev-loop.agent.md` point to it.
- [x] **Other checkpoints.** Merge Step in `copilot-instructions.md`, Phase 8 in
      `dev-loop.agent.md`, the phase gate and `/wrap-up`.
- [x] Run `pwsh -File .github/ci/Invoke-PesterSuite.ps1 -Path ./.github` and
      `Invoke-Pester -Path ./ClaudePlugin.Tests.ps1`. Expected: no failures.
- [x] Old-rules / new-rules comparison, evidence, independent review, PR.
