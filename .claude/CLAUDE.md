# This Repository Only -- Deploying the Shared Rules

This file is for agents working in the IntelliSDLC.ai repository itself.
`Pull-SDLC.ai.ps1` does not ship it, because consuming repositories have no
`deployed` branch. (Issue #621.)

Every machine's `intellisdlc-ai` plugin marketplace follows the `deployed`
branch with `autoUpdate` on. **Merging to `main` deploys nothing.** A deploy
moves `deployed` to a `main` commit whose required checks all passed.

**After you merge a PR here, deploy it -- without asking:**

1. Read the new `main` commit: `git fetch origin && git rev-parse origin/main`.
2. Check that deploys are not paused: `gh variable get DEPLOY_PAUSED`. If it
   is `true`, stop and say so in the report.
3. Wait until every required check on that commit has finished:
   `validate`, `Pester tests (.github/)`, `Pester tests (repo root, Windows)`
   and `Claude plugin validate` (`gh api repos/{owner}/{repo}/commits/<sha>/check-runs`).
   Success or skipped counts as passed. If one failed, do not deploy: fix
   `main` first.
4. If `deployed` does not already contain the commit, push exactly that
   commit as a fast-forward -- never a force push, never the tip of `main`
   if it has moved on:
   `git push origin <sha>:refs/heads/deployed`.
5. Report the commit `deployed` now points at.

The Deploy workflow (`.github/workflows/deploy.yml`) does the same on its
own after CI passes. Run these steps anyway: the push is a no-op when the
workflow got there first, and the workflow cannot run without its
`DEPLOY_TOKEN` secret.

**Rollback:** revert the change on `main` through a PR, then deploy the revert
the same way. Never move `deployed` backwards.
