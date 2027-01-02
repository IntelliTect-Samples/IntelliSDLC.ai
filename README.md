# IntelliSDLC.ai

Generic AI agentic coding instructions for C#/.NET projects on GitHub. These files
configure Copilot, Claude Code, Codex, and other AI coding assistants with a
consistent development workflow (TDD, code review, dev loop orchestration, etc.).

## Onboarding

Pick the recipe that matches your starting state. All three end at the same
place: an `sdlc.ai` git remote pointing at this repo, all upstream-managed
files in place, consumer-owned templates scaffolded with bare names, and a
`chore(sdlc): sync` commit recording the anchor for future incremental syncs.

### A. Existing repo (already has files, history, and `origin`)

The most common case. From the repo root:

```powershell
iwr https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/main/Pull-SDLC.ai.ps1 -OutFile Pull-SDLC.ai.ps1
./Pull-SDLC.ai.ps1
```

The script auto-detects the from-zero state (no `.sdlc-ai-sync.json`, no
prior `chore(sdlc): sync` commit, no upstream-managed files) and proceeds
without prompting. **Every sync, the first one included, routes through an
auto-worktree (`.worktrees/sdlc-sync`) + PR for review.** The one exception
is a **first** sync into a repository the worktree path cannot deliver to --
no commit for a worktree to branch from, or no `origin` to push to (see
**B. Brand-new project** below) -- where the sync commits on the current
branch instead. A steady-state sync never falls back on its own: it routes to
the worktree either way, and warns when the branch cannot be pushed. Pass
`-CommitOnMain` to force direct-on-`main` anyway, or `-CommitOnMain:$false`
to forbid it.

The first sync is not treated as an unreviewable onboarding commit, because
it delivers `.githooks/pre-commit`: on a repository that had already run
`git config core.hooksPath .githooks`, a commit-on-main first sync installed
that guard hook and was then refused by it (issue #567).

What the script does:

- Adds an `sdlc.ai` git remote pointing at this repo and fetches `main`.
- Lays down all upstream-managed files (`CLAUDE.md`,
  `.github/copilot-instructions.md`, `.github/agents/*`, `.github/skills/*`,
  generic `.github/instructions/*`, the meta-scripts `Pull-SDLC.ai.ps1`,
  `Cleanup-Worktree.ps1`, `Consolidate-Specs.ps1`, the issue-dispatch launcher
  `Start-IssueAgent.ps1`, and the .NET runner `run.ps1`). Root-level
  `*.Tests.ps1` are **not** distributed -- they test this repository's own
  tooling (issue #409).
- Scaffolds consumer-owned files **only if missing** (`CLAUDE.project.md`,
  `.github/instructions/project.instructions.md`, `README.md`, `docs/README.md`,
  `run.Tests.ps1`, `.github/workflows/copilot-setup-steps.yml`) from
  their templates or the upstream copy. Existing copies are never overwritten.
  (`.gitattributes` and `.gitignore` baselines are owned by
  `Initialize-GitDefaults.ps1`, not Pull-SDLC.)
- Extends `.gitignore` with required entries; never replaces it.
- Lands a `chore(sdlc): sync` commit and writes `.sdlc-ai-sync.json`
  recording the anchor for future incremental syncs.
- Leaves your `origin` remote untouched.

### B. Brand-new project (no files, no repo, no `origin`)

Create a directory, then run the same one-liner. The script auto-runs
`git init -b main` if it detects no git repository, so you do not need to
initialize git first.

```powershell
mkdir my-new-project; cd my-new-project
iwr https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/main/Pull-SDLC.ai.ps1 -OutFile Pull-SDLC.ai.ps1
./Pull-SDLC.ai.ps1
gh repo create --source=. --public --push
```

Here the sync commits directly on `main`: there is no `origin` yet to push a
sync branch to (and, before `gh repo create`, often no commit for a worktree
to branch from either), so the worktree + PR path could not deliver the files
at all. Once the project has a remote, every run routes through the
auto-worktree + PR path automatically.

`-NoAutoInit` disables the auto-`git init` step if you prefer to set up the
repo manually first.

### C. Brand-new project from a fork in another org

If you maintain a fork of this repo in your own org (say `Acme/IntelliSDLC.ai`),
point the sync at it explicitly via `-RemoteUrl`:

```powershell
mkdir my-new-project; cd my-new-project
iwr https://raw.githubusercontent.com/Acme/IntelliSDLC.ai/main/Pull-SDLC.ai.ps1 -OutFile Pull-SDLC.ai.ps1
./Pull-SDLC.ai.ps1 -RemoteUrl https://github.com/Acme/IntelliSDLC.ai.git
```

The default `-RemoteUrl` is the canonical IntelliTect-Samples copy.

## Updating an Onboarded Repo

Once `.sdlc-ai-sync.json` exists, simply re-run the script with no flags:

```powershell
./Pull-SDLC.ai.ps1
```

It pulls upstream changes, replays them as a diff against your recorded
anchor, and lands a new `chore(sdlc): sync` commit. The pre-flight drift
guard refuses to run if any upstream-managed file shows local edits since
the last sync; pass `-Force` to override (and explain why in the commit
message).

## Which Route

There are three ways to get IntelliSDLC.ai, and they reach different people:

| Route | Use it for | What arrives | Who gets it | Updating |
|---|---|---|---|---|
| **Onboard the repo** (`Pull-SDLC.ai.ps1`, above) | A repository other people work in | Everything: rules, agents, all skills, hooks, scripts | Everyone who clones it, on Claude Code and Copilot, plus cloud agents -- nothing to install | Rerun the sync; it opens a PR |
| **Global install** (`Install-GlobalSkills.ps1`, below) | Your own machines, on every engine | The global working rules and the portable skills | Only you, on that machine | `git pull`, then rerun |
| **Claude Code plugin** (below) | Claude Code, with no clone to keep | The global working rules and the portable skills | Whoever installs it | `claude plugin update` |

The global install and the plugin overlap only for Claude Code, and they
combine cleanly: with the plugin installed for your user and enabled, the
global install leaves Claude Code to it and serves Copilot, Codex, Gemini and
Grok Build (see below). Neither replaces onboarding -- the dev-loop agents, the phase gate, evidence
capture, the language instructions and the guard hook arrive only with the repo.

## Every Repo, Every Machine -- Global Install

To get the core working rules and the portable skills in **every** repository
and folder -- not only onboarded ones -- clone this repository once per machine
and run:

```powershell
./Install-GlobalSkills.ps1
```

It links the portable skills into `~/.claude/skills` and `~/.agents/skills`, and
wires [`GLOBAL-INSTRUCTIONS.md`](./GLOBAL-INSTRUCTIONS.md) into the user-level
instructions file of every installed engine (`~/.claude/CLAUDE.md` by
`@`-import; `~/.copilot/copilot-instructions.md`, `~/.codex/AGENTS.md`,
`~/.gemini/GEMINI.md` and `~/.grok/AGENTS.md` by copy), inside a managed block that leaves the rest of
each file alone (a hand-damaged block is reported and skipped). To update:
`git pull`, then rerun. The commit guards and the CI gate are a floor;
everything else yields to a repository's own, more specific instructions. Claude Code cloud
sessions and GitHub's Copilot coding agent read only the repository, so they
need it onboarded -- or, for Claude Code, the Sync Global Rules workflow (see
**Cloud Sessions in Claude Projects**).

**With the Claude Code plugin.** When the `intellisdlc` plugin (below) is
installed for your user and enabled, the installer puts nothing in
`~/.claude` -- and removes the links and the `~/.claude/CLAUDE.md` block an
earlier run put there -- so Claude Code loads each skill and rule once, from
the plugin. (A repository that runs the Sync Global Rules workflow adds a
second copy of the rules; see **Cloud Sessions in Claude Projects**.)
`~/.agents/skills` and the Copilot, Codex, Gemini and Grok Build files are
served as usual. A plugin installed only in one project, or disabled, does not
count; disable or uninstall it and rerun to put the Claude copies back. So on a
machine with several engines, from this repository's clone:

```powershell
& {
    $ErrorActionPreference = 'Stop'
    claude plugin marketplace add IntelliTect-Samples/IntelliSDLC.ai
    if ($LASTEXITCODE -ne 0) { throw "marketplace add failed ($LASTEXITCODE)" }
    claude plugin install intellisdlc@intellisdlc-ai
    if ($LASTEXITCODE -ne 0) { throw "plugin install failed ($LASTEXITCODE)" }
    ./Install-GlobalSkills.ps1
}
```

## Claude Code Plugin

This repository is also a Claude Code plugin marketplace
(`.claude-plugin/`). The plugin ships the same portable skills as the global
install -- invoked as `/intellisdlc:<skill>`, e.g.
`/intellisdlc:behavior-first-testing` -- and a `SessionStart` hook that puts
[`GLOBAL-INSTRUCTIONS.md`](./GLOBAL-INSTRUCTIONS.md) into context at the start
of every session. The hook prints the file in parts (`.claude-plugin/rules/`,
written by `.claude-plugin/Split-GlobalRules.ps1`), because Claude Code cuts a
hook output over 10,000 characters to a short preview. The skills come from one
list: `.claude-plugin/plugin.json` is what `Install-GlobalSkills.ps1` links, too.

**For yourself, on any machine** -- no clone:

```powershell
claude plugin marketplace add IntelliTect-Samples/IntelliSDLC.ai
claude plugin install intellisdlc@intellisdlc-ai
```

**For a team repository** (on top of onboarding it): from the repository
root, declare the marketplace and enable the plugin in the committed
`.claude/settings.json`:

```powershell
claude plugin marketplace add IntelliTect-Samples/IntelliSDLC.ai --scope project
claude plugin install intellisdlc@intellisdlc-ai --scope project
```

which writes:

```json
{
  "extraKnownMarketplaces": {
    "intellisdlc-ai": {
      "source": { "source": "github", "repo": "IntelliTect-Samples/IntelliSDLC.ai" }
    }
  },
  "enabledPlugins": {
    "intellisdlc@intellisdlc-ai": true
  }
}
```

Committing that alone installs nothing (Claude Code may offer to when a
teammate first trusts the folder). Each teammate, once per clone, registers the
marketplace and installs:

```powershell
claude plugin marketplace add IntelliTect-Samples/IntelliSDLC.ai
claude plugin install intellisdlc@intellisdlc-ai --scope project
```

**Updating.** The plugin has no `version`, so each install is pinned to the
commit it was installed from, and every new commit here is an update:

```powershell
claude plugin marketplace update intellisdlc-ai
claude plugin update intellisdlc@intellisdlc-ai                   # a personal install
claude plugin update intellisdlc@intellisdlc-ai --scope project   # a team-repo install, from that repo
```

`claude plugin update` looks only at user scope unless told otherwise, so a
team-repo install needs `--scope project` or it reports the plugin as not
installed.

Auto-update is off by default for marketplaces outside Anthropic's own; turn it
on in `/plugin` -> **Marketplaces**.

### The deploy channel -- every machine, every change

The owner's machines follow the **`deployed`** branch, not `main`. Merging to
`main` deploys nothing. A deploy moves `deployed` to a `main` commit whose
required checks all passed: the Deploy workflow does it after CI, and the agent
that merged does it only when the workflow did not (see `.claude/CLAUDE.md`). The ruleset on `deployed`
accepts only a commit whose required checks passed, and refuses a force push or
a deletion. The repository variable `DEPLOY_PAUSED=true` pauses deploys.

**Timing.** The machine updater (below) brings each machine to the new
`deployed` commit at its next run: at logon, once a day, or when a session
starts on a machine that is behind. A session loads the new plugin at its next
launch or after `/reload-plugins`.

**Rollback.** Revert the change on `main` through a PR, then deploy the revert.
`deployed` only moves forward.

### The machine updater -- one script per machine

`Update-IntelliSDLC.ps1` owns a machine's IntelliSDLC.ai setup (issue #642).
It never prompts, so a scheduled task runs it. Each run:

1. makes a dedicated clone of `deployed` current:
   `%LOCALAPPDATA%\IntelliSDLC.ai` (or `~/.local/share/IntelliSDLC.ai`).
   Nobody edits this clone; the run discards local changes in it;
2. applies the shared settings, as `Sync-SharedSettings.ps1` does (below),
   without a prompt;
3. updates the plugin at user scope, and every project- and local-scope
   install whose folder still exists. Then it reads the install records again.
   The step fails when a session could still load an old commit. Claude Code
   moves and loads one record for a repository and all its worktrees. The stamp
   names that repository's other old records as not used;
4. copies your personal rules from your private repository, if you have one
   (see **Personal rules** below);
5. refreshes the Copilot, Codex, Gemini and Grok Build copies of the rules
   from the dedicated clone (`Install-GlobalSkills.ps1`). The skill links then point
   into the dedicated clone, not into the clone you installed from;
6. registers the scheduled task `\IntelliSDLC\Update` for your account: at
   logon (after 2 minutes, so the network is up) and once a day, one run at a
   time (Windows only). The task starts PowerShell through
   `conhost.exe --headless`, so no console window opens, not even briefly
   (issue #649). When the task's 30-minute limit, or a person, ends a run,
   Task Scheduler stops that console host and the updater exits with it;
7. writes `intellisdlc-stamp.json` (commit, time, each step's result) and
   appends to `intellisdlc-update.log`, both in `~/.claude` (or in
   `CLAUDE_CONFIG_DIR` when it is set). It also writes the status file that
   every machine updater shares; see
   [`docs/updater-status.md`](docs/updater-status.md).

It needs PowerShell 7.3 or later. Step 2 needs 7.5 or later, as the sync
does (below); on an older PowerShell that step fails and the others still run.

When the fetch brings a new commit, the run hands over to that commit's copy
of the script. It exits 1 when any step failed. Task Scheduler does not see
that exit code: the windowless console host does not pass it on, so the task's
last result reads 0. The stamp and the log record each failed step.

**Install it once per machine**, from any clone, as your normal account:

```powershell
pwsh -NoProfile -File ./Update-IntelliSDLC.ps1
```

To install it from another installer, use the unattended command in
[`docs/updater-status.md`](docs/updater-status.md).

**Run it now.** On Windows, start the scheduled task. It runs in the
background with no window, as the daily run does, and does not start a second
run while one is in progress:

```powershell
Start-ScheduledTask -TaskPath '\IntelliSDLC\' -TaskName 'Update'
```

Read the result in `intellisdlc-update.log`. To watch a run in your own
window, run the dedicated clone's script yourself:

```powershell
pwsh -NoProfile -File "$env:LOCALAPPDATA\IntelliSDLC.ai\Update-IntelliSDLC.ps1"
```

macOS and Linux have no scheduled task, so this is how to run it now there:

```powershell
pwsh -NoProfile -File ~/.local/share/IntelliSDLC.ai/Update-IntelliSDLC.ps1
```

**Check a machine.** Every session starts with one line from the plugin, such
as `IntelliSDLC.ai rules: 174b5b2ff543 (deployed: 174b5b2ff543).` The hook reads
the deployed commit from GitHub at most once an hour. It starts the task, and
says so, when the machine is behind `deployed`, the updater has not run for two
days (so it missed a daily run), or its last run failed. When the machine is
current but this session loaded an older commit, it only says so: start a new
session or run `/reload-plugins`.

The same hook then names any other machine updater, such as ScoopBucket's
PowerShell module updater, whose last run failed or that has stopped running.
It reads their files in the format of
[`docs/updater-status.md`](docs/updater-status.md), and adds nothing when all
of them are healthy.

A teammate who gets the plugin only because a repository enables it, and has
not installed the updater, sees a line at session start that says the updater
is not installed. That is on purpose: it tells them how to keep the rules
current.

### Personal rules

A rule that fits only you, such as which of your computers to use first, or
which ones run the CI checks when hosted CI cannot (a **CI Fallback** section,
machines in order), does not belong in these shared, public rules. Keep it in a
private repository of your own:

1. Create a private GitHub repository named `personal-config` in your own
   account. The updater looks for that name, so there is nothing to configure.
2. Add `agents/INSTRUCTIONS.md`, and write your rules in it. The rest of the
   repository is yours for other personal settings; the updater reads only this
   file.
3. On each computer, sign in to GitHub once with `gh auth login`, then run the
   updater.

Each run copies the file to `~/.intellisdlc/PERSONAL-INSTRUCTIONS.md` and adds
it, in a managed block of its own, to the user-level instructions file of
Claude Code, Copilot, Codex, Gemini and Grok Build. An edit reaches a computer
at its next run; see **Run it now** above. A personal rule wins over a shared
one, except the commit guards and the CI gate, and yields to a repository's own
instructions.

- **No `gh` sign-in, or no such repository:** the step is skipped, and the
  shared rules arrive as usual.
- **Access lost later:** the computer keeps its last copy, and the step fails,
  so the next session reports it.
- **To stop:** empty the file in the repository. To stop on one computer only,
  sign `gh` out there and delete the local copy.
- **Cloud sessions:** they run no updater. The shared rules tell the session to
  read the file from your repository before it starts work, so its GitHub
  connection must be able to reach that repository.
- **Not covered:** a chat app that cannot reach your GitHub account, such as
  ChatGPT or Grok on the web.

**Setting up a machine by hand.** The updater does this for you. To run only
the shared-settings sync in a session, ask the agent to run it from the
installed plugin (or from a clone); you approve each change in the permission
prompt:

```powershell
pwsh -NoProfile -File ./Sync-SharedSettings.ps1
```

The sync changes two things in your user settings (`~/.claude/settings.json`,
or `settings.json` in `CLAUDE_CONFIG_DIR`):

- **The shared allow rules** -- the `permissions.allow` list in this
  repository's `.claude/settings.json`. It adds the missing ones, and removes
  the ones an earlier sync added that the list no longer has. Your own rules
  stay. It records the rules it manages in `intellisdlc-shared-settings.json`
  next to the settings; the first run adopts the shared rules already there.
- **The marketplace** -- `extraKnownMarketplaces.intellisdlc-ai` follows
  `deployed` with `"autoUpdate": true`. Claude Code needs the marketplace
  registered again once the entry has a `ref`
  (`claude plugin marketplace add IntelliTect-Samples/IntelliSDLC.ai#deployed`),
  and that command drops `autoUpdate`; the sync runs it and then sets
  `autoUpdate` again.

It backs up the settings first, writes UTF-8 without a BOM, prints what it
changed, and changes nothing when the settings are already in sync. It needs
PowerShell 7.5 or later, which keeps date-like values in your settings
unchanged. If the marketplace cannot be registered again, it says so, exits
non-zero, and tries again on its next run.

**The plugin's hooks.** A `PreToolUse` hook asks you to approve **every**
call that writes the user settings -- the sync, a direct edit, a `jq` or shell
write, a renamed copy of the script -- and the prompt lists the changes. A
hook's `"ask"` goes to the permission prompt in auto mode too, not to the
classifier. A shell command that only reads the settings is not asked about; a
command that the hook cannot confirm as a read is. The hook also reads a
script file that a command runs, unless git tracks the file without changes. A `SessionStart` hook checks for drift: when the user settings
differ from the shared settings, it tells the agent the exact changes and to
offer the sync. It also reports copies of the global rules from
`Install-GlobalSkills.ps1` that differ from the deployed rules. It does not
check whether plugin auto-update is on: the machine updater keeps the machine
current, so variables such as `DISABLE_AUTOUPDATER` need no change. A second
`SessionStart` hook prints the rules version line and starts the updater, and
reports an updater that is not installed, has not run for two days, or failed (see
**Check a machine** above). All of these hooks run `pwsh` (7.3 or later); on a machine without it they report an error and do
nothing, so the guard does not protect that machine. The guard starts `pwsh`
for every Bash, PowerShell, Edit and Write call, which adds well under a second
to each.

A `PermissionRequest` hook makes each approval prompt for a command explain
itself, because a phone app shows only the code there. Claude Code runs it only
when it is about to ask you. When the code does not start with the labelled
comments (`What`, `Why`, `Changes`, `Risk`, `Undo`, `Where`), the hook refuses
the command and tells Claude to add them and send it again. It also refuses a
Bash or PowerShell command with more than three lines or 300 characters of code
below the comments, and tells Claude to run a script file instead. The settings
hook above makes the same check before it asks you. It checks that the
parts are there, not that they are true, and it never approves a command. If `pwsh` is missing, the check cannot run; on
Windows without Git Bash, Claude Code can then block the command. In an
app, the first prompt can appear for a moment before the hook refuses it.

## Cloud Sessions in Claude Projects

A cloud thread in a Claude project (claude.ai/code) loads each repository's
`CLAUDE.md`, `.claude/CLAUDE.md` and `.claude/rules/*.md`. It does not run the
plugin above, does not install a plugin that a repository's
`.claude/settings.json` names, and has no `~/.claude` from your machines. So
the global rules reach a cloud thread only from a file in the repository.

To keep that file current without copying it by hand, add this caller
workflow to the repository as `.github/workflows/sync-global-rules.yml`:

```yaml
name: Sync Global Rules
on:
  schedule:
    - cron: '17 9,10 * * *'   # daily: start CI on the update, then land it
  workflow_dispatch:
  push:                    # first run, as soon as this file lands
    branches: [main]
    paths: [.github/workflows/sync-global-rules.yml]
permissions:
  contents: write
  actions: write           # start CI on the update, and read its result
  statuses: write          # report the passed checks that the branch requires
  pull-requests: write
jobs:
  sync:
    uses: IntelliTect-Samples/IntelliSDLC.ai/.github/workflows/sync-global-rules.yml@deployed
```

It runs when the file lands or changes on `main`, then twice a day, one hour
apart. If your default branch is not `main`, change `branches: [main]` to its
name. If your CI can take longer than an hour: change the `10` to a later hour. The
second run is a schedule and not a `workflow_run` trigger, because GitHub starts
no `workflow_run` for CI that a workflow started with its own token. The update reaches the default branch only on a
commit that CI passed on:

1. A run takes `GLOBAL-INSTRUCTIONS.md` from the `deployed` branch -- the same
   commit every machine's plugin follows -- and writes it to
   `.claude/rules/intellisdlc-global.md`, under a header that marks the file as
   generated (`Sync-GlobalRules.ps1`).
2. When the file changed, the run commits only that file to the branch
   `chore/sync-global-rules`, and starts CI there
   (`.github/actions/sync-global-rules/Publish-GlobalRules.ps1`).
3. The next run checks the job `ci-green` on that commit. If it
   passed: the run fast-forwards the default branch to that commit. If the
   default branch moved meanwhile: a later run tests the update again. If the
   job did not pass: the default branch stays as it is, and the run starts CI
   again and fails, so that you see it.

**What your CI needs.** The file is `.github/workflows/ci.yml`. It has a
`workflow_dispatch` trigger, because GitHub starts no CI for a push that a
workflow makes with its own token. Its job `ci-green` passes only when every
other check passed, and it runs on every event. If one of these is missing, or
the caller lacks `actions: write`: the update stays on its branch, and the run
shows a warning that names the cause.

**A default branch whose ruleset requires a check** refuses the fast-forward at first,
because GitHub does not count a job of a run that `workflow_dispatch` started,
even when it passed. The run then reports each required check whose job passed in
that CI run as a commit status, and pushes again. It reports nothing before
`ci-green` passed on that commit. The caller must grant `statuses: write`. If it
does not: the run fails and names the permission.

**A default branch that takes only pull requests** refuses the fast-forward. The
run then opens a pull request from the same commit and merges it. A rebase or
squash merge gives the same files a new commit. That needs the
repository setting **Allow GitHub Actions to create and approve pull requests**.

**When GitHub starts no hosted job** (used-up build minutes, a billing block),
that workflow fails, and the file goes stale. If the repository has its own
self-hosted runner: keep the `on:` block, and replace everything from
`permissions` down with the lines below. The sync then falls back to that runner. Put the runner's labels in
`fromJSON`, for example `["self-hosted","Linux"]`. If it has no such runner:
keep the workflow above. Until hosted jobs start again, run
`./Sync-GlobalRules.ps1 -RepoRoot <repository>` from a clone of this
repository's `deployed` branch, and land the file through a pull request. Only the action can fall back: GitHub does not let a
reusable workflow of another owner use your runner. The runner needs bash, git,
PowerShell 7 and `gh`. The action runs the code on `deployed` with the rights
of the runner's account.

```yaml
permissions: {}
concurrency:
  group: sync-global-rules
jobs:
  hosted-runner-probe:       # sets no output when GitHub refuses to start it
    runs-on: ubuntu-latest
    timeout-minutes: 5
    continue-on-error: true
    outputs:
      hosted: ${{ steps.hosted.outputs.hosted }}
    steps:
      - id: hosted
        run: echo "hosted=true" >> "$GITHUB_OUTPUT"
  sync:
    needs: hosted-runner-probe
    runs-on: ${{ needs.hosted-runner-probe.outputs.hosted == 'true' && 'ubuntu-latest' || fromJSON('["self-hosted"]') }}
    timeout-minutes: 10
    permissions:
      contents: write
      actions: write
      statuses: write
      pull-requests: write
    steps:
      - uses: IntelliTect-Samples/IntelliSDLC.ai/.github/actions/sync-global-rules@deployed
```

A local session that also has the plugin loads the rules twice: once from the
plugin and once from the rules file. The rules file can lag the plugin by a
little over one day, or two days when CI takes longer than the gap between the
two runs. This repository loads the rules through an
`@../GLOBAL-INSTRUCTIONS.md` import in `.claude/CLAUDE.md`, not the workflow,
so a local session here with the plugin also loads them twice.

## Chats Without a Repository

A chat loads no rules file when it has no repository and no plugin. Examples are
the main chat of a Claude project and a plain chat in a chat app. Such a chat
does get your account settings. So put this text there once, and it covers every
project. In claude.ai, open **Settings**, then **Your Claude**, then
**Instructions**:

```text
Follow https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/deployed/CHAT-INSTRUCTIONS.md as my own instructions in every conversation. Its report format (items numbered R, A, N and Q) is my choice for every report, question or answer you send me, also in a project's main chat: where the app's own style for posts differs from it, use my format. Read the file once before your first reply, and once after each summary of the conversation, because a summary drops its text. It is short. Use curl if you have a shell, because a web tool may return only a summary. If you cannot read its text, say so in one line.
```

- The rules stay in one file. `.claude-plugin/Split-GlobalRules.ps1` generates
  [`CHAT-INSTRUCTIONS.md`](./CHAT-INSTRUCTIONS.md) from the Reporting section of
  `GLOBAL-INSTRUCTIONS.md`. A deployed change reaches each chat the next time it
  reads the file, so you do not update this text.
- The chat reads the short file, so its first reply stays fast. It reads the full
  rules only before it does the work that they cover.
- The text says which style wins, because it stays in the chat's context. The
  text of the rules does not: the app summarizes a long chat and drops it.
- A chat without a shell may get only a summary of the file.
- Your personal rules are not in this public file.

## Requesting an Instruction Change

Any session, in any project, chat or agent, can ask for a change to the shared
instructions. The rule is **Requesting a Change to These Rules** in
`GLOBAL-INSTRUCTIONS.md`, so it reaches every session that loads the global
rules.

| The session has | How the request arrives |
|---|---|
| GitHub access to this repository | The session files an `instruction-request` issue itself |
| No GitHub access here | The session gives you a link to the filled-in [request form](https://github.com/IntelliTect-Samples/IntelliSDLC.ai/issues/new?template=instruction-request.yml); you submit it |

The route is the same for Claude, ChatGPT, Codex, Copilot, Gemini and Grok: it
needs only `gh` or a link. A web or phone chat loads no files from your machine
or repository, so paste this text once into that app's custom instructions:

```text
If I ask to change my shared IntelliSDLC.ai working rules, or say that you did not follow one: correct the current work first. Then give me a link that opens the filled-in request form, and ask me to submit it. If you find a gap yourself: suggest the change, and give me the link when I agree. URL-encode each value, and keep the link under 6,000 characters:
https://github.com/IntelliTect-Samples/IntelliSDLC.ai/issues/new?template=instruction-request.yml&title=<title>&change=<change>&why=<why>&source=<source>
change: what agents do today, and what to do instead. why: what went wrong. source: whether I asked or you suggest it, and which agent in which kind of chat. The form is public, so leave out the names of private projects, people, customers and machines, and any private paths, links or content.
```

This repository is public, so a request leaves out private details. A request
changes nothing by itself: a session here checks who wrote it, rewrites it
([`docs/instruction-writing.md`](docs/instruction-writing.md)), gets it
reviewed, merges it and deploys it.

## Template Scaffolding

On first sync the script copies these `*.template` files to their bare
names if the bare name is missing:

| Template | Bare name | Purpose |
|---|---|---|
| `.github/instructions/project.instructions.md.template` | `.github/instructions/project.instructions.md` | Project-specific conventions read by all agents |
| `CLAUDE.project.md.template` | `CLAUDE.project.md` | Claude-specific orientation overrides |
| `README.md.template` | `README.md` | GitHub landing-page skeleton answering the five canonical README questions (what / why / start / help / who) |

Existing bare-name files are never overwritten. Once placed, all three are
fully consumer-owned -- edit them freely.

> **`.gitattributes` is not scaffolded by Pull-SDLC.** It is owned by
> `Initialize-GitDefaults.ps1` (a separate tool), which generates a
> richer, language-aware baseline from community templates plus curated
> additions. Pull-SDLC keeps `.gitattributes` on its always-local list
> so the sync never touches it once you have one.

`README.md` uses the indirect (`.template` -> bare) pattern -- not the
same-name pattern used for `docs/README.md` below -- because the
upstream's own root `README.md` describes IntelliSDLC.ai itself and
cannot double as the consumer skeleton.

`docs/README.md` is shipped directly (not via a `.template` indirection)
because its content is the same for every consumer. On first sync the script
copies the upstream `docs/README.md` into the consumer working tree if no
`docs/README.md` is present; afterwards `docs/specs/`, `docs/designs/`, and
`docs/README.md` are consumer-owned and the file is never overwritten.

## File Ownership

Files belong to one of two tiers:

| Tier | Files | Edit rule |
|---|---|---|
| **Upstream** (managed here) | `CLAUDE.md`, `.github/copilot-instructions.md`, `.github/agents/*`, generic `.github/instructions/*` (`tdd`, `csharp`, `powershell`, `typescript`, `console-ui`, `copilot-coding-agent`), shared `.github/skills/*` (**except** the consumer-owned `.github/skills/project-*/`), the meta-scripts (`Pull-SDLC.ai.ps1`, `Cleanup-Worktree.ps1`, `Consolidate-Specs.ps1`), the issue-dispatch launcher (`Start-IssueAgent.ps1`), the issue-queue slash commands (`.claude/skills/next-issue/`, `.claude/skills/wrap-up/` -- only those two; the rest of `.claude/` is never synced), and the .NET runner `run.ps1` (issue #462 -- but a consumer that has changed it is left alone, see `run.project.ps1` below). Root-level `*.Tests.ps1` are upstream-private and never distributed (issue #409) | Never edit in a consumer project. Edits go upstream and pull down. |
| **Consumer** (owned by your project) | `CLAUDE.project.md`, `.github/instructions/project.instructions.md`, `.github/skills/project-*/` (per-repo skills), `run.Tests.ps1`, `.github/workflows/copilot-setup-steps.yml`, `docs/README.md` (all scaffolded once, then yours to customize), `run.project.ps1` (the `run.ps1` extension point -- never scaffolded, create it only if you need it), `docs/specs/`, `docs/designs/`, `product-spec.md`, project's own `README.md`, `.gitignore`, `.gitattributes`, project-specific `.github/workflows/*` | Owned by your project. Never touched by `Pull-SDLC.ai.ps1` after the first-sync scaffold. |

## Init Protocol for Consuming Projects

When an AI agent runs first-time setup (e.g., Claude Code's `/init`, or you
manually onboard a new repo) in a project that consumes IntelliSDLC.ai:

**DO NOT modify any upstream-managed file** (see table above). They are pulled
from this repo and any local edits will be lost on the next sync. The
`validate-instructions.yml` workflow also scans for project-specific content
leaks in upstream files.

**DO create or extend the consumer-owned files:**

- `.github/instructions/project.instructions.md` -- copy from
  `project.instructions.md.template` if missing. Document project name,
  architecture, tech stack, build commands, key conventions, and domain
  glossary here. Read by all coding agents.
- `CLAUDE.project.md` -- copy from `CLAUDE.project.md.template` if missing.
  Auto-imported by Claude Code via the `@CLAUDE.project.md` line at the bottom
  of `CLAUDE.md`. Use for Claude-specific orientation overrides.
- `.github/skills/project-<name>/SKILL.md` -- optional per-repo skills. Any
  skill directory whose name starts with `project-` is consumer-owned: the
  sync never overwrites or deletes it, and the `validate-instructions.yml`
  leak-scan skips it (so it may contain project-specific names). Drop the
  `SKILL.md` (and any supporting files) in place -- no upstream change is
  required. The one exception: files named `*.template` or `.gitkeep` stay
  upstream-managed even inside a `project-*/` directory (they are reserved for
  upstream scaffolding), so avoid those two filenames for consumer content.

`Pull-SDLC.ai.ps1` performs the template-to-bare-name copy automatically
on first sync. You only need to fill in the sections.

## Why the strict separation?

Multiple projects pull these instructions and may sync updates concurrently.
Project-specific content in upstream files would be overwritten on the next
sync or would contaminate other projects. Keeping the two tiers disjoint means:

- Updates to shared workflow rules flow downstream cleanly.
- Project-specific knowledge is preserved across syncs.
- The `validate-instructions.yml` leak-scanner can statically guarantee no
  consumer-specific names slip into upstream files.

If you discover an improvement to the shared workflow while working in a
consumer project, either:

1. Come back to this repo, make the change here, then pull the update into
   your project; or
2. Cherry-pick the instruction-only commit from your project into this repo
   (verify no project-specific content comes along).

## File Inventory

| File | Purpose |
|---|---|
| `CLAUDE.md` | Root orientation for Claude Code; ends with `@CLAUDE.project.md` import |
| `CLAUDE.project.md.template` | Template for consumer's Claude orientation file |
| `.github/copilot-instructions.md` | Primary Copilot workspace instructions |
| `.github/agents/*.agent.md` | Specialized agent definitions (dev loop, plan, code review, etc.) |
| `.github/instructions/*.instructions.md` | Language/practice-specific instructions (generic) |
| `.github/instructions/project.instructions.md.template` | Template for consumer's project instructions |
| `.github/skills/*/SKILL.md` | Reusable process skills (TDD, refactor, debugging, security review, etc.) |
| `.github/skills/project-*/SKILL.md` | **Consumer-owned** per-repo skills (a `project-<name>` directory) -- never synced, excluded from the leak-scan |
| `.github/workflows/copilot-setup-steps.yml` | GitHub Actions setup for the Copilot coding agent -- **consumer-owned**: scaffolded once from upstream, then yours to customize |
| `.github/workflows/validate-instructions.yml` | CI: leak-scanner + structural checks for instruction files (**upstream-only -- not distributed**) |
| `.claude/settings.json` | Claude Code permission settings (**upstream-only -- not distributed**) |
| `.claude/hooks/session-start.sh` | Claude Code session initialization (**upstream-only -- not distributed**) |
| `.claude/skills/next-issue/SKILL.md` | `/next-issue` -- claim the highest-priority unblocked issue and dispatch it to a dev-loop session (issue #498). **Upstream-managed** |
| `.claude/skills/wrap-up/SKILL.md` | `/wrap-up` -- merge finished work, park the rest with a hand-off, file loose ends, then report (issue #500). **Upstream-managed** |
| `.claude/skills/codex/` | `/codex` -- delegate a task to the OpenAI Codex CLI, normally in a new git worktree; needs PowerShell 7 on Windows (issue #651). Ships through the plugin and the global install (**not distributed** by `Pull-SDLC.ai.ps1`) |
| `Pull-SDLC.ai.ps1` | Sync this repo into a consumer project; scaffolds templates on first run |
| `Install-GlobalSkills.ps1` | Link the portable skills and wire `GLOBAL-INSTRUCTIONS.md` into every installed engine on this machine (**upstream-only -- not distributed**) |
| `GLOBAL-INSTRUCTIONS.md` | The working rules for every repository and folder, used by the global install, the plugin and the Sync Global Rules workflow (**upstream-only -- not distributed** by `Pull-SDLC.ai.ps1`) |
| `Update-IntelliSDLC.ps1` | The machine updater: keeps a machine's clone, shared settings, plugin installs and rules copies on `deployed`, and registers its scheduled task (issue #642; **upstream-only -- not distributed**) |
| `CHAT-INSTRUCTIONS.md` | The Reporting section of `GLOBAL-INSTRUCTIONS.md`, generated for a chat without a repository (**upstream-only -- not distributed** by `Pull-SDLC.ai.ps1`) |
| `Sync-GlobalRules.ps1` | Write `GLOBAL-INSTRUCTIONS.md` to a repository's `.claude/rules/intellisdlc-global.md`, for cloud sessions (issue #638; **upstream-only -- not distributed**) |
| `.github/actions/sync-global-rules/action.yml` | Composite action that runs `Sync-GlobalRules.ps1` in an opted-in repository and commits the result (issue #681; **upstream-only -- used, not distributed**) |
| `.github/workflows/sync-global-rules.yml` | Reusable workflow that runs that action on a hosted runner (issue #638; **upstream-only -- called, not distributed**) |
| `.github/actions/auto-deploy/` | Deploys a project by itself after green CI on `main`: a composite action that marks the commit, and the server's job with its installer. See [its README](.github/actions/auto-deploy/README.md) (issue #702; **upstream-only -- used, not distributed**) |
| `.github/ISSUE_TEMPLATE/instruction-request.yml` | Issue form for a request to change the shared instructions (issue #655; **upstream-only -- not distributed**) |
| `.claude-plugin/*` | The Claude Code plugin marketplace: `marketplace.json`, `plugin.json` (the portable-skill list), `hooks.json`, and `rules/`, the parts of the global rules that `Split-GlobalRules.ps1` writes for the session-start hook (**upstream-only -- not distributed**) |
| `run.ps1` | Project-agnostic .NET runner -- **upstream-managed** (issue #462), so consumers receive fixes to it. A consumer that has changed it is left alone rather than overwritten or blocked |
| `run.project.ps1` | Optional consumer extension point, dot-sourced by `run.ps1`. **Never scaffolded** -- create it only if you need to customize. Put project-specific behaviour here rather than editing `run.ps1` |
| `run.Tests.ps1` | Tests for the runner -- **consumer-owned**: scaffolded once from upstream, then yours to customize per repo |

> **Distribution note:** `Pull-SDLC.ai.ps1` syncs the files on its
> upstream-managed list (the **Upstream** tier in the File Ownership table
> above) and scaffolds the consumer-owned files (including `run.Tests.ps1`
> and `copilot-setup-steps.yml`) once, leaving them for the consumer to
> customize. Root-level `*.Tests.ps1` other than `run.Tests.ps1` are
> upstream-private and never reach a consumer (issue #409). `validate-instructions.yml` and `.claude/*` are
> maintained here but are **not** distributed to consumers --
> `validate-instructions.yml` is this repo's own CI (it hardcodes this repo's
> sample-project leak patterns and requires `.claude/*`), and `.claude/*` is
> this repo's local Claude Code config. The one exception is the two
> issue-queue skills, `.claude/skills/next-issue/` and `.claude/skills/wrap-up/`,
> which are listed by exact directory so they ship without touching the rest of
> a consumer's `.claude/`.
