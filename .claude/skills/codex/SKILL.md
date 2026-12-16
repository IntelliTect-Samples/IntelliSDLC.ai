---
name: codex
description: Delegate a development task to OpenAI Codex, running non-interactively, normally in a new git worktree (Windows only). Use when the user says "/codex", "have codex do this", "delegate this to codex", "hand this off to codex", or asks to run a coding task with Codex in a given directory. You supply the task prompt and the working directory; Codex does the work in a workspace and reports back for you to review.
---

# Delegate development to Codex

Hand a self-contained coding task to the OpenAI Codex CLI. Codex normally works
in a new git worktree (its "workspace"), so the checked-out branch stays as it
is. It edits the target folder in place when that folder is already in a linked
worktree, when you pass `-NoWorktree`, or when it is not in a git repository.
You keep ownership: you decide the task and directory,
Codex does the edits, and **you review and verify before reporting**.

This skill is Windows only and needs PowerShell 7, because the helper reads and
stops processes through Windows. On macOS or Linux, do not run the helper: do
the task yourself, or tell the user that delegation is not available.

The helper script does the mechanical setup (resolve Codex, create the worktree,
inject guardrails, launch, remember the model). Your job is the judgement around
it.

**Where the helper is.** The path `scripts/Start-CodexDelegate.ps1` is relative
to the folder this file is in. Invoke it with its absolute path (this skill's
folder + that relative path).

## When to use

- The user asks to delegate a coding task to Codex, or types `/codex`.
- The task is a concrete change to code in a known directory.

Do NOT use it for questions you should answer yourself, or for tasks with no
working directory.

## Steps

### 1. Settle the three inputs

- **Prompt** — the task for Codex, in its own words. Write a clear, complete
  brief: what to build or change, and how to tell it is done. If the user's
  request is vague, sharpen it first.
- **Directory** — where the work happens. Use what the user named. If they
  named none, use the current working directory and say so.
- **Model** — pass one only if the user named it. Otherwise omit it: the helper
  reuses the **last model** used through this skill, and on first use falls back
  to **Codex's own current default** (an accessible model). The run uses a clean
  config (`--ignore-user-config`), so a stale or inaccessible model pinned in
  `~/.codex/config.toml` does not break it. Only pass a model slug the account
  can actually use with `codex exec`; an inaccessible slug fails the run.

### 2. Prepare the workspace deps (only if the task must build or test)

A fresh worktree has **no restored dependencies**, and Codex runs sandboxed with
no network. For a pure-edit task this does not matter — skip to step 3.

If Codex must compile or run tests, set the worktree up yourself first, so deps
are in place before Codex starts (do not race it):

```powershell
$repo = "<repo-root>"; $wt = "$repo/.worktrees/codex-<name>"
git -C $repo worktree add -b codex/<name> $wt HEAD
# restore deps in $wt, e.g. npm ci / dotnet restore / copy node_modules
```

Then pass that worktree as `-Directory $wt` in step 3. The helper detects it is
already a worktree and works in place (it does not nest another). It reports
`created_worktree=False`, but you made this worktree, so its cleanup is yours.

### 3. Launch Codex in the background

Write the prompt to a file (safest for quotes, `$`, and newlines), then run the
helper **in the background** (Codex runs can take many minutes):

```powershell
& "<this-skill-folder>/scripts/Start-CodexDelegate.ps1" -PromptFile "<prompt.txt>" -Directory "<dir>"
```

- `-Model <slug>` — only when the user named a model.
- `-TimeoutSec <n>` — hard cap, default 1800 (30 min).
- `-ReadOnly` — analysis-only delegation (Codex inspects but cannot edit; no worktree is made).
- `-ForgetModel` — clear the remembered model (use it if a stale/bad model keeps being reused).
- `-NoWorktree` — edit the given checkout in place instead of making a worktree (Codex then edits a live branch).
- `-InheritUserConfig` — load `~/.codex/config.toml` instead of a clean config.

The run is autonomous: `--approve-for-me` lets Codex edit the worktree without
waiting for approval it cannot get in `exec` mode. Codex **inherits the
machine's working rules** from `~/.codex/AGENTS.md` (behavior-first testing,
evidence), but the injected preamble switches off the parts a sandboxed delegate
must not do: it does **not** start its own verifier, open issues/PRs, push, or
commit. It leaves its changes **uncommitted** in the worktree for you.

The script prints `RESULT key=…` lines: `workdir` (Codex's `-C` root),
`worktree_root` (the new worktree, when the helper made one), `branch`,
`created_worktree`, `note`, `model`, `model_source`, `log`, `stderr`,
`last_message`, `status`, and `exit_code`, `timeout_sec` or `error`.

**Note:** the worktree is cut from the target's current `HEAD`, so uncommitted
changes in the user's checkout are **not** included. If the task must build on
uncommitted work, commit it first (or use `-NoWorktree`). When the target folder
itself is not committed, the helper starts Codex at the worktree root and prints
a `note` line. Tell the user, because Codex did not see that folder.

**Remembered model:** an explicit `-Model` is saved to
`~/.codex-delegate/last-model.txt` and reused next time. A pure-default run does
not save one (Codex does not report the slug it picked), so "remember last"
takes effect once a model is named. To reset, pass `-ForgetModel` or delete that
file.

### 4. Review — do not trust Codex's own summary

Read the `status` line first. If it is not `ok`, tell the user that the run
failed, and do not report the work as done:

- `error`, or no `status` line: the helper failed. Fix the cause that the output
  names, then run it again.
- `timeout`: Codex ran longer than `timeout_sec`. Its edits may be partial.
  Check the diff, then raise `-TimeoutSec` or split the task.
- `nonzero-exit`: Codex failed. Read the `stderr` log to find why. Its edits may
  be partial.

A failed run can leave a new worktree behind. If the output has `worktree_root`,
follow Cleaning up.

When `status` is `ok`, Codex's last message (`last_message` file) is a **claim,
not proof**. Before reporting:

1. Read the diff: `git -C "<workdir>" diff` (and `git -C "<workdir>" status` for
   new files).
2. Run the real checks yourself (the project's tests / build / lint). Read the
   actual output.
3. If something is wrong, fix it, or send a follow-up to Codex (see Resuming),
   then re-check.

You are the verifier for this delegated work — that is what the preamble assumes
when it tells Codex not to start its own.

### 5. Report

Tell the user: what Codex changed, where the work is (path and branch), the
result of the checks **you** ran, and the event-log path. Then say which case
applies:

- `created_worktree=True`, or you made the worktree in step 2: the change is on
  its own branch in that worktree, not on the user's branch.
- `created_worktree=False` otherwise: Codex worked in `workdir` in place, on
  whatever branch was already there. Do not offer to delete that branch or
  worktree, because they existed before this run.

After a `-ReadOnly` run, report what Codex found; nothing changed. Otherwise ask
whether to commit or merge the change; do not merge on your own.

## Resuming a Codex session

To send Codex a follow-up on the same task, find the session id in the event log
(`log` path — the `thread_id` field of the `thread.started` event), then:

`codex exec resume` has no `-C` flag, so run it **from inside the worktree**, and
it keeps the autonomous edit rights the first run set up:

```powershell
Set-Location "<workdir>"
"<follow-up text>" | codex exec resume <thread-id> --ignore-user-config
```

Or `codex exec resume --last …` to resume the most recent session.

## Cleaning up

Remove only a worktree and branch that this run made, because any other one is
the user's and may hold their work.

- `created_worktree=True`: remove `worktree_root` and `branch` from the output.
- You made the worktree in step 2: remove the path and branch that you made.
- Otherwise (an existing worktree, `-NoWorktree`, `-ReadOnly`, or not a git
  repository): remove nothing. The printed `branch` is the user's.

In the first two cases, wait until the user has merged or discarded the work.
Codex leaves its changes uncommitted, so a plain `git worktree remove` is
refused. Force-remove the worktree and delete its branch:

```powershell
git -C "<repo-root>" worktree remove --force "<worktree_root>"
git -C "<repo-root>" branch -D "<branch>"
```

Script-made worktrees live under `<repo-root>/.worktrees/` and are git-ignored
locally.
