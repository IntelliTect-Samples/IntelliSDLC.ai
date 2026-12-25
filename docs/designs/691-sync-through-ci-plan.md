# Land the synced global rules only after green CI

- Issue: https://github.com/IntelliTect-Samples/IntelliSDLC.ai/issues/691
- PR:    https://github.com/IntelliTect-Samples/IntelliSDLC.ai/pull/692
- Slug:  691-sync-through-ci

## Overview

The Sync Global Rules action pushes `.claude/rules/intellisdlc-global.md` straight to the default branch of each repository that calls it. That bypasses the CI gate of #684. Make the file land only on a commit that CI passed on, with nobody involved.

## Approved Design

- **One step for each run.** A run never waits for CI, because the sync and the CI can need the same self-hosted runner, and would then block each other. Each run reads the state and takes the next step: push the update to `chore/sync-global-rules` and start CI; or, when the job `ci-green` passed on that commit, fast-forward the default branch to it. The caller's `workflow_run` trigger starts the second run when CI ends.
- **CI starts through `workflow_dispatch`,** because a push with a workflow's own token starts no CI. The CI file is `.github/workflows/ci.yml`, and its summary job is `ci-green`, as the repositories agreed.
- **The tested commit is the landed commit.** The branch must hold exactly the update on top of the current default branch. Otherwise the run replaces it and CI runs again. A default branch that moves during the last run gets nothing; the next run tests the update again. GitHub's merge call pins only the pull request's commit, so a move in the second between that check and the merge stays possible.
- **A default branch that takes only pull requests:** open a pull request from the tested commit, and merge it pinned to that commit.
- **No usable CI, or an older caller without `actions: write`:** leave the update on the branch and show a warning. Nothing lands. The reusable workflow asks for no permissions itself, because GitHub would refuse to start it for an older caller.
- **The default branch already has the rules:** remove a leftover branch, because it could bring back older rules.
- **CI failed:** the `workflow_run` run fails and says why. The next daily run starts CI again, because the cause can be temporary.

Rejected: opening a pull request always, because most repositories do not let Actions open one, and it starts no CI. Waiting for CI in the same run, because of the shared runner.

No real choice was open: the owner decided that generated files get no exception.

## Correction After the Pilot (#694)

The pilot landed the exact commit that CI passed on. It also showed that GitHub starts no `workflow_run` for CI that a workflow started with its own token, so nothing started the second run. The caller now runs twice a day, one hour apart: the first run starts CI, and the second one lands the update. A run that finds a failed CI starts it again and fails, whatever started that run. This replaces the two `workflow_run` points above.

Rejected: a job in `ci.yml` that starts the sync, because every repository's CI would then need `actions: write`.

## Evidence Plan

- **Change type**: cli
- **Artifact format**: markdown
- **Capture command**: the two scripts in sequence, against a local bare repository with a stand-in for GitHub's API, plus the Pester results
- **Entry-point file**: `.evidence/phase-5b-691-sync-through-ci/evidence.md`

Not covered before the merge: GitHub's own behavior (the dispatch, the `workflow_run` trigger, and a ruleset that accepts the push). The first repository with `ci-green` is the pilot.

## Acceptance Criteria

- [x] No run of the action changes a default branch without a passing `ci-green` on that commit
- [ ] A repository with CI receives a rule change with nobody involved (the pilot landed one after a start by hand; #694 replaces that start)
- [x] A failed or missing CI run leaves the default branch as it is, and the run says why
- [x] The README describes the new behavior and the settings it needs

## Implementation Checklist

- [x] `Publish-GlobalRules.Tests.ps1`: each state, with real git and a stand-in API; each guard fails a test when it is removed
- [x] `.github/actions/sync-global-rules/Publish-GlobalRules.ps1`, called by `action.yml`
- [x] `sync-global-rules.yml` asks for no permissions; pinned in `Sync-GlobalRules.Tests.ps1`
- [x] README: both callers, and what the CI needs
- [ ] Independent review, PR, merge, deployment
- [ ] Pilot in the first repository with `ci-green`, then the other callers
