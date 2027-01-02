# CLAUDE.md

This file provides orientation for AI assistants working in this repository.

> **⚠️ Generic instructions — no project-specific content. Upstream-only edits.**
> These instruction files are shared across multiple projects. Never add
> project names, architecture details, domain concepts, specific dependencies,
> or hardcoded paths. All changes must be made in the
> [IntelliSDLC.ai](https://github.com/IntelliTect-Samples/IntelliSDLC.ai)
> repo and pulled into consuming projects — never edited locally and pushed back.
> To ask for a change from a consuming project, file an
> [instruction request](https://github.com/IntelliTect-Samples/IntelliSDLC.ai/issues/new?template=instruction-request.yml).
> That repository is public, so leave private details out.
> Project-specific context belongs in the consuming project's own
> `CLAUDE.project.md` and `.github/instructions/project.instructions.md`.
> See `README.md` for details.

## Init Protocol for Consuming Projects

When an AI agent runs first-time setup (e.g., Claude Code's `/init`) in a project
that consumes IntelliSDLC.ai, follow this protocol:

**DO NOT modify any upstream-managed file:**

- `CLAUDE.md`
- `.github/copilot-instructions.md`
- `.github/agents/*`
- `.github/instructions/*` (except `project.instructions.md`)
- `.github/skills/*` (shared skills -- but **not** the consumer-owned `.github/skills/project-*/`)
- `.claude/skills/next-issue/` and `.claude/skills/wrap-up/` (the issue-queue
  slash commands -- the rest of `.claude/` is the consumer's own)

These are pulled from IntelliSDLC.ai and any local edits will be lost
on the next sync. The Validate Instructions workflow may also flag leaks.

**DO create or extend the consumer-owned files:**

- `.github/instructions/project.instructions.md` -- copy from
  `project.instructions.md.template` if missing. Document project name,
  architecture, tech stack, build commands, key conventions, and domain
  glossary here. Read by all coding agents.
- `CLAUDE.project.md` -- copy from `CLAUDE.project.md.template` if missing.
  Auto-imported by Claude Code via the `@CLAUDE.project.md` line at the
  bottom of this file. Use for Claude-specific orientation overrides.
- `.github/skills/project-<name>/SKILL.md` -- optional per-repo skills. Any
  skill directory whose name starts with `project-` is consumer-owned: the
  sync never overwrites or deletes it and the leak-scan skips it, so it may
  contain project-specific names. No upstream change is required. (Exception:
  files named `*.template` or `.gitkeep` stay upstream-managed even inside a
  `project-*/` directory, so avoid those two filenames for consumer content.)
- `README.md` -- copy from `README.md.template` if missing. The default
  skeleton covers GitHub's five README questions (what / why / start /
  help / who) using `##` headings so GitHub auto-generates the Outline.

If a `*.template` file is present but the corresponding consumer-owned file
is not, copy the template (drop the `.template` suffix) and fill in the
sections. `Pull-SDLC.ai.ps1` does this automatically on first sync.

## GitHub Repository

Determine the repository owner and name from the git remote:

```bash
git remote get-url origin
```

When calling GitHub MCP tools, use the `owner` and `repo` values parsed from the
remote URL. Do **not** infer these values from the local directory name.

## ⛔ Before ANY Commit

**STOP and verify these before every `git commit`:**

1. **You are inside a worktree** (NOT the repo root). Run `git rev-parse --git-dir` — the
   path must differ from `git rev-parse --git-common-dir`. If they are the same, you are in
   the repo root: create a worktree immediately.
2. **You are NOT on `main`.** Run `git branch --show-current` — if it says `main`, stop
   and create a worktree/feature branch first.
3. **A GitHub issue exists** for the work you are committing. If not, create one first.
4. **You plan to open a PR** linking to that issue. Never merge to `main` directly.

A pre-commit hook (`.githooks/pre-commit`) enforces rules 1 and 2 automatically. Activate it:

```powershell
git config core.hooksPath .githooks
```

**The rule covers writes, not just commits.** "I am not committing, I am only
running a script" is how the root checkout gets polluted: tooling writes output
relative to the working directory, the files land on the protected branch where
commits are blocked, and nothing reports it. Be in a worktree before running
anything that produces files. `.githooks/check-dirty-primary-checkout` reports
a dirty primary checkout on the protected branch and can be wired into an agent
harness as an end-of-turn check. See **The Rule Covers WRITES, Not Just
Commits** in `.github/copilot-instructions.md`.

## Independent Code Review -- Reviewer != Author Model

**The invariant: before a PR merges, the diff must have been reviewed by a model
that did not write it.** That is the requirement. GitHub Copilot review is *one
way of satisfying* it -- not the requirement itself, and not the only transport.

**Substitution rule.** Run the review with a **different model than the authoring
model** whenever either is true:

1. **Copilot review is not available** for the repository or organization, or
2. **The dev loop is running inside Claude Code** -- always, because an
   independent reviewer is available immediately by spawning a review subagent
   on a different model, with no dependency on a GitHub-side feature.

**Which model reviews.** It follows from the authoring model:

- Opus authored -> the **latest Fable** reviews.
- Fable authored -> the **latest Opus** reviews.
- Any other author -> the **latest Fable** reviews.

If that model is not offered, the strongest available model other than the
author reviews; record which one did.

**Enforce the difference mechanically -- do not assume it.** A subagent spawned
without an explicit model override **inherits the authoring model**, which would
be self-review dressed up as independent review. Always pass an explicit model
override when launching the reviewer, and **record which model actually ran the
review** in a PR comment before the merge, and in the loop summary. "I spawned a
review subagent" is not evidence the invariant held; the reviewer's model name
is.

If the runtime genuinely offers **no model other than the authoring one**, stop
and request a re-run with an eligible model rather than self-reviewing -- the
same last-resort escape as the Phase 6 independence gate.

When the substitution rule applies, **you may skip the Copilot-specific
instructions in `.github/agents/dev-loop.agent.md`**: the
`gh pr edit --add-reviewer "@copilot"` call, the `submittedAt` polling, and the
`resolveReviewThread` GraphQL loop are Copilot's *transport*, not the
requirement. What must still happen is exactly what those steps exist to
produce:

- an independent reviewer read the full diff,
- its findings were triaged (accepted or rejected with a rationale validated
  against the code -- a review is advisory, never auto-applied),
- every accepted Critical / Important finding was fixed using behavior-first
  testing,
- it ran under an explicit model override, so the reviewer was demonstrably
  not the authoring model, and
- the reviewer re-read the updated diff and reported no new accepted
  Critical / Important findings.

**Detection -- do not guess.** The Copilot reviewer request *appearing to
succeed is not evidence that it worked*: `gh pr edit --add-reviewer "@copilot"`
exits 0 and `POST /pulls/<n>/requested_reviewers` returns `200` even when
Copilot code review is disabled, and nothing registers. After requesting,
confirm it:

```bash
gh api repos/<owner>/<repo>/pulls/<pr-number>/requested_reviewers
```

An **empty** result means Copilot review is not enabled -- fall through to the
different-model path immediately rather than polling for a review that will
never arrive.

## Merging a Finished PR Is Pre-Authorized

**When the dev loop's exit criteria hold, merge the PR, close its issue, and
clean up the worktree without asking -- then report.** This is the durable
authorization: do not seek per-PR confirmation. A merge is outward-facing, and
agent harnesses default to confirming such actions unless durably authorized;
this section is that authorization.

**The independent review is mandatory; the permission is not.** Merging without
asking weakens no gate: the different-model review above, behavior-first tests,
and evidence capture must all still hold. Being unsure whether the review gate
held is a reason to finish the review, not to ask about the merge.

**Then report**, using the Task Complete Summary Format (below): what was
implemented, the PR and issue links, the result display, **Assumptions**, and
anything that needs the user. The report replaces the permission prompt; it is
not optional.

**Record the review in the PR, then run the merge as a command of its own.**
Before the merge, check that a PR comment names the reviewer's model, the last
commit it read and the outcome, because other sessions and a permission check
see only what the PR shows. If none does: post it, and check that it is there.
If no review was done, or you cannot name the model: do not write a record, and
finish the review first. Then run the merge without any other step in the same
command, because a permission check that refuses one step refuses the whole
command, and the record with it. If the check refuses the merge, and the PR had
no such record: add the record, and try the merge once more. If the PR had the
record, or the second try is refused: follow **Respect a block** below, and say
what refused it.

**Merge only when CI ran on the PR's latest commit and passed**, because a check
that did not run proves nothing. This covers every change, including a
documentation-only or generated-file change. If the repository holds code, CI
must run its unit tests. If CI is still running: wait for it. If CI did not run
on that commit, for example because of a path filter or because a workflow
opened the PR: make it run there first. Correct the filter, or close and reopen
the PR. A skipped job counts as passed only when the repository's CI skips it
because the change cannot affect what it checks, and another job on the same
commit checked the change. A job that checks nothing does not count. The only
substitute is a passing run on the fallback machines below, when hosted CI
cannot run at all. A repository that has no CI is not that case: add CI.

**When the repository has no CI, or its CI leaves out these checks**, add them
first, in this PR or in one before it:

- If the repository holds code: make CI build it and run its unit tests. If it
  has no unit tests: add tests for the behavior the PR changes.
- If it holds no code, such as a documentation repository: make CI check what it
  holds, such as links, formatting or file syntax.
- If you cannot add them: do not merge, and list the PR under **Needs you**.

In the report, name the CI job that ran the checks, so that the user can see the
condition was checked.

**Hosted CI that cannot run is not "CI red".** When hosted CI cannot run at all
(used-up build minutes, billing block, outage), a recorded local run of the same
checks satisfies the CI gate -- provided the repository's switch to local CI is
developer-confirmed and recorded, and the PR carries the local runner's output
with real counts pasted in. The developer confirms the switch once; a session
does not decide it on its own. The confirmation must be verifiable by any
session or reviewer -- a linked, timestamped developer comment cited in the PR,
the repository's own committed instructions or config, or the **CI Fallback**
list in the user's personal rules, which is committed and which the user's
sessions can read (below). A personal or session-local memory note does not
count. While a repository is on local CI, hosted CI is rechecked daily and the
repository switches back as soon as it works; that belongs to the shared
local-CI runner and is not implemented by hand in a session. If hosted CI ran
and failed, that is still a hard stop, also when the same failure is
pre-existing on `main`: fix it first, in this PR or in one before it.

**Where the local run happens -- the fallback machines.** A repository names its
fallback machines, in order, in the **Local CI Fallback** section of its
`.github/instructions/project.instructions.md`. If it lists none: use the **CI
Fallback** section of the user's personal rules, which is
`agents/INSTRUCTIONS.md` in the private GitHub repository
`<login>/personal-config`. Read it there if the session did not load it. Either
list is committed, so it is the developer's standing confirmation, and a session
does not ask again each time hosted CI cannot run. Do not run a PR from a fork
on a machine from either list: anyone can open one, and the run executes its
code on the user's computer. A fork PR waits for hosted CI. When hosted CI
cannot run at all:

1. Run the same checks on the first listed machine. If it is blocked, try the
   next one, in the listed order. A machine is blocked when the run cannot
   start or cannot finish there. A run that finishes with failures is a failed
   check, not a blocked machine: do not try the next machine, fix the failure.
2. Name the machine that ran the checks in the PR, next to the runner's output.
   Cite the evidence that hosted CI could not run for this PR's head commit,
   such as the error or annotation GitHub showed. Any reviewer can then check
   both.
3. If a run used a machine that the list marks as report-on-use, pass or fail,
   say so each time. Put it in a numbered Results item of the end-of-turn
   report, and in the PR next to that run's output. The owner asked to hear
   about each use of such a machine.
4. If neither list names a fallback machine and no developer comment names where
   to run, or the repository lists none and you cannot read the personal list,
   or every listed machine is blocked: do not merge. List the PR under **Needs
   you**, with what blocked each machine, or why you could not read the list.

**Stop and ask only when:**

- the PR or its issue carries the `hold` label, or is otherwise explicitly held;
- the independent-review evidence cannot be found -- the reviewer's model is not
  recorded;
- the PR belongs to another session or another author -- this governs merging
  that PR; it does not stop a rebase of your own or another session's PR (see
  **Rebasing a PR Is Pre-Authorized** below);
- the change is outside the approved design and needs an owner decision.

When the merge would deploy a project whose deployment is timed, hold it as
**Deployment Is Continuous** below says.

## Deployment Is Continuous

The pre-authorization to merge also covers the deployment that follows, in a
repository the user owns or maintains. Deploy without asking: a live service, a
restart or a brief interruption is not a reason to ask, because small, frequent
deployments are easier to check and to undo.

- **Look for the project's statement first.** Read the `## Deployment` section
  of `.github/instructions/project.instructions.md`, and the workflows that run after a
  merge, to learn how it deploys. Deployment is timed only when the repository's
  committed instructions, or the user, say that it waits for a time, an event or
  a person. Example: "Deployment is timed: deploy only after the owner approves
  the release." Without such a statement, deployment is continuous. If the user
  asks for timed deployment in one project: add that section there, so that
  later sessions follow it.
- **Continuous: let green CI on the default branch start the deployment, with no
  agent in the step**, because a deployment that needs an agent waits for a
  session and for permission prompts.
  - If the deployment starts by itself: merge, and follow it to its end.
  - If someone must run a documented step: run it after the merge, and request
    the automated step.
  - If the project runs a service or publishes something that users install, but
    documents no deployment: stop after the merge, do not invent a step, and
    request the automated step.
  - If it does neither, such as a documentation repository: stop after the merge.
  - If you cannot tell: stop after the merge, and say so in the report.
  - To request the automated step: file an issue in the project, unless one is
    open. Link it in the project's `## Deployment` section and in the report. Ask
    for a step that does all of this:
    - starts only when CI passed on the commit;
    - checks the result;
    - restores the earlier version when that check fails.
  - If the project runs on a Linux server with systemd: name the shared job in
    the issue. It starts the deployment, and the project adds only a script that
    deploys, checks and restores:
    <https://github.com/IntelliTect-Samples/IntelliSDLC.ai/tree/deployed/.github/actions/auto-deploy>.
- **Timed: wait for the time, event or person it names.** If the merge itself
  deploys: hold the merge until then. Otherwise: merge, and hold only the
  deployment. If it waits for a person: list it under **Needs you**. Otherwise:
  say in the report what it waits for, and do not ask.
- **Check the result**, because a finished deployment can still leave a broken
  service. Use the repository's health check, or a short run of what changed. If
  it failed: restore the earlier version, with the repository's rollback or a PR
  that reverts the change. Then find the cause, and report the failure, what you
  restored and the cause. If you cannot restore it: make no further change to the
  service, and list it first under **Needs you**, with what is down and what you
  tried.
- **Respect a block.** If the agent platform or the code host blocks the merge
  or the deployment: do not work around it, because its checks guard more than
  these rules can see. Use its approval prompt, or list the step under **Needs
  you** with what blocked it.

## Rebasing a PR Is Pre-Authorized

**When your PR, or a PR of another of the user's sessions, falls behind its
default branch or conflicts with it, rebase it onto the default branch and
resolve the conflicts without asking.** A PR by another author is not covered:
do not rebase or push to it without asking. Fetch first and record the remote
tip (`git rev-parse origin/<branch>`); the branch must contain that tip before
you rebase (`git merge-base --is-ancestor <that-sha> HEAD`). Re-run the tests
and gates, then push with an explicit lease:
`git push --force-with-lease=<branch>:<that-sha>`. Never
use a bare `--force`, and do not rely on a bare `--force-with-lease`: worktrees
of one clone share remote-tracking refs, so only the explicit SHA makes the
lease hold. When another session's PR blocks your work and needs a rebase, hand
the rebase to that session without asking -- it has the context. If it cannot
be resumed, rebase it yourself in your own worktree, never in that session's,
and comment the new head SHA on the PR. Never raise a rebase as a question for
the user.

Rebasing is not merging: the stop list above governs merging only. **A
hand-applied rebase is new authorship** -- conflicts resolved by hand need a
fresh independent review (reviewer != author model) before the PR merges; a
rebase that applies cleanly does not. See the canonical **Rebasing a PR Is
Pre-Authorized** section in
[`.github/copilot-instructions.md`](./.github/copilot-instructions.md).

## Key References

- **Development conventions**: [`.github/copilot-instructions.md`](./.github/copilot-instructions.md) -- code style, testing conventions, branching strategy, commit format, and workflow.
- **Skills**: [`.github/skills/`](./.github/skills/) -- reusable process definitions (behavior-first testing, refactoring, code review, debugging, functional testing, phase gates).
- **Agents**: [`.github/agents/`](./.github/agents/) -- orchestrators and interactive workflows (dev loop, planning, code review, instructions, PRD).
- **Language conventions**: [`.github/instructions/`](./.github/instructions/) -- C#, PowerShell, TypeScript, behavior-first testing principles, and console UI ([`console-ui.instructions.md`](./.github/instructions/console-ui.instructions.md) -- progress and live status in a terminal).

## Repository Structure

Discover the project layout by examining the root directory. A typical C#/.NET project follows:

```
<RepoRoot>/
├── src/                           # Production source code
│   ├── <ProjectName>/             # Core library or application project(s)
│   └── <ProjectName>.*/           # Additional projects (API, CLI, Web, etc.)
├── tests/
│   └── unit/                      # xUnit unit tests mirroring src structure
├── docs/                          # Additional documentation
├── *.sln or *.slnx                # Solution file
└── .github/
    ├── copilot-instructions.md    # Primary dev conventions (read this first)
    ├── agents/                    # Agent prompt files (.agent.md)
    ├── skills/                    # Reusable process skills (SKILL.md)
    ├── instructions/              # Language/practice-specific instructions
    └── workflows/                 # GitHub Actions (CI setup steps)
```

## Technology Stack

| Layer | Technology |
|---|---|
| Language | C# / .NET 10+ |
| Testing | xUnit, Moq, FluentAssertions |

> Discover the full technology stack from solution/project files, `README.md`, and
> NuGet package references. Do not assume specific runtime hosts or external APIs.

## Shell Preference

Use **PowerShell** as the default shell for all commands. If PowerShell is not available, fall back to bash.

> **Encoding warning:** On Windows, the `gh` CLI garbles Unicode and collapses
> newlines when body text is passed inline. Never read an existing PR body with
> `--jq` and re-interpolate — PowerShell destroys newlines. Always construct the
> full body from scratch and use `--body-file`. See the **PR & Issue Body
> Formatting** section in `copilot-instructions.md`.

## Essential Commands

```powershell
# Build
dotnet build --no-restore

# Test
dotnet test --no-build --verbosity normal

# Format
dotnet format
```

Always run `dotnet build` and `dotnet test` after every code change. Fix all errors before proceeding.

## Development Workflow

Follow the full dev loop for every change, sized to the change. **Execution
Guidelines** in `.github/agents/dev-loop.agent.md` says when to leave out a
phase.

```
Sync Instructions → Brainstorm+Issue → Worktree → Plan → [TDD → Refactor → Functional Test → Code Review+Fix → PR+Independent Review+Dry Run]* → Merge → Cleanup
```

Use `@dev-loop` to orchestrate the full cycle. Phases 3-7 use an expanding loop -- each
phase is a quality gate, and any failure routes back to Phase 3 (TDD). The loop exits
only when an independent review (a reviewer that is not the authoring model)
passes with zero issues and the dry run succeeds.
See `.github/copilot-instructions.md` -> **Skills & Agents** for the complete reference.

- **Sync instructions first:** Before starting any dev loop, check whether the shared
  IntelliSDLC.ai have been updated upstream. Pull and merge the latest, then
  reload instructions so the current session uses the most recent rules.

- **Plan tracking:** Brainstorm (Phase 0) is delegated to the `@plan` agent,
  which produces the GitHub issue that captures the design. It asks the user
  only when a real choice is open (**Hard Gate** in
  `.github/agents/plan.agent.md`). Update that issue with the implementation
  checklist in Phase 2. Link the PR with `Closes #<issue-number>` so merging
  auto-closes the issue.
- **Issue-before-implementation:** When using plan mode before a dev loop, create
  the GitHub issue at the end of planning (before implementation starts). The dev
  loop then references the existing issue instead of creating a new one.
- **Autopilot mode:** When autopilot is used to implement a plan, always use the
  Dev Loop agent (`@dev-loop`). Never skip the full quality cycle for plan work.

## Adding Command-Line Options -- Prompt First

A new command-line option (flag, switch, positional argument, or environment-variable
toggle) is a deliberate API decision, not an implementation detail. **STOP and get
explicit human approval before adding one** -- surface a recommendation (prefer changing
the default over accumulating an option) and wait for confirmation before writing the
option, its parsing, help text, or tests. This applies even in autopilot / autonomous
mode. See the canonical **Adding Command-Line Options -- Prompt First** section in
[`.github/copilot-instructions.md`](./.github/copilot-instructions.md) for the full rule.

## Non-Interactive Runs -- Never Block on Input

A command-line tool or script must never wait for input it cannot get. When it is
not interactive -- stdin redirected or piped, `-NonInteractive`, CI, a scheduled
task or service, a host that cannot prompt -- it takes a non-interactive path or
fails fast, naming the flag or command to use instead. Guard every prompt, pass
native tools their non-interactive flags, give every picker or confirmation a
documented non-interactive equivalent, and test that path with input redirected.
See the canonical **Non-Interactive Runs -- Never Block on Input** section in
[`.github/copilot-instructions.md`](./.github/copilot-instructions.md).

## Surfacing Assumptions -- Report What You Decided Without Me

When you proceed without the user because they are unavailable (autopilot,
background / `bg:` tasks, or any other unattended continuation) and you resolve
an ambiguity by making your own assumption instead of asking, **record it and
surface it at the end for review**. List every such assumption with what you
assumed and the decision it drove, so the user can confirm or correct it; say
"None" when you made no autonomous assumptions. This applies to **all** cases
where you continued on your own judgment because the user could not be
consulted, and is enforced as the mandatory **Assumptions** field of the **Task
Complete Summary Format**. See the canonical **Surfacing Assumptions -- Report
What You Decided Without Me** section in
[`.github/copilot-instructions.md`](./.github/copilot-instructions.md).

## Task Complete Summaries

The numbering rule at the end of this section is scoped wider than the section
itself: it binds every end-of-turn report, whatever layout the harness imposes.
So do the **Questions** field, the order of the list sections, and the
self-contained rule for Needs-you and Questions items. Everything else here
describes the `task_complete` summary specifically.

When calling `task_complete`, include the following fields whenever the data
exists (omit any that don't apply, e.g., a Q&A turn with no PR). The **Result
display** is the exception: it is mandatory on every dev-loop run and must not be
omitted -- only the PR link may be dropped when no PR exists. The **Assumptions**
field is **always present** in every summary -- state "None" when there were no
autonomous assumptions.

- **Issue** -- `[#NNN](https://github.com/<owner>/<repo>/issues/NNN)`
- **PR** -- `[#NNN](https://github.com/<owner>/<repo>/pull/NNN)`
- **Branch** -- `` [`<branch>`](https://github.com/<owner>/<repo>/tree/<branch>) ``
- **Test** -- exact local verification command (e.g., `dotnet test --no-build`,
  `Invoke-Pester -Path .\...`)
- **Result display** -- the actual result so the user sees the change worked
  without re-running it. **Required on every dev-loop run.** Inline (ANSI-stripped,
  fenced) captured output for CLI/markdown changes; a `file:///` link for
  UI/binary changes. Omit the inline output only when the user opted out
  (`-SkipDisplay`), and note it was skipped by user request.
- **Results** -- the list of what was done or found, one item per outcome;
  not the **Result display**, which is the single captured output.
- **Assumptions** -- every assumption you made while proceeding without the user
  (autopilot / unattended), each with what you assumed and the decision it drove,
  so they can be reviewed and corrected. **Always present in every summary** --
  state "None" when you made no autonomous assumptions.
- **Closed** -- every `N` item the user answered since the last report,
  under its same number, just above **Needs you**: what was decided, the
  answer, and what you did with it. An item withdrawn without an answer moves
  here too, with the reason. Each item appears here once, then drops. Omit
  when no item was answered or withdrawn.
- **Needs you** -- every decision, question, approval, or command the user must
  act on, each one self-contained: what is being decided and why it needs the
  user, in plain words (a number, issue/PR reference or label is not context,
  and a link never replaces the explanation); how the thing stands today, with
  exact names; the options, numbered **1**, **2** and so on: what each does,
  what it can cost or break, and whether it can be undone, with the exact command for
  anything the user must run; the recommendation and why; what the answer
  unblocks and how to answer (`N3: 2`, or a note that its buttons follow where
  the harness shows clickable choices). Omit when nothing needs the user.
- **Evidence (local)** -- clickable `file:///` URL to
  `.evidence/<phase-id>/evidence.md` (the entry-point file). Required when
  Phase 5b ran.
- **Evidence (PR)** -- PR-comment URL (or CI-artifact URL for files > 25 MB).
  Required when Phase 5b ran and the PR exists.
- **Questions** -- the answer to every question the user asked since the last
  report, numbered `Q1`, `Q2`: a short quote of the question, then the answer.
  Answer each once, so the bottom of each report holds only new answers. Work
  that an answer starts also gets an `N` or `A` item.
  This is the last section, because the user reads from the bottom up. Omit
  when the user asked nothing.

Keep the list sections in this order: Results, Assumptions, Closed, Needs you,
and Questions last. Write every Needs-you and Questions item as if the user
has not read Results, Assumptions or Closed: never point to them, and restate
any fact from them that the item needs.

**Number the items in the Results, Assumptions, Needs you, and Questions lists** with the
section's letter plus a number -- `R1`, `A1`, `N1`, `Q1` -- so the user can answer
one by name. `N` numbers are stable for the whole session: never reused, every
open item re-listed under its same number until answered, then moved once to
**Closed**. Mark nothing as closed inside **Needs you**.
A **Closed** item keeps its `N` number.
`R`, `A` and `Q` numbers restart at 1 in each end-of-turn report.
The **Result display** is not numbered. See **Numbering Report Items**.

The numbering binds **every end-of-turn report**, not only a `task_complete`
summary. A chat or thread message that reports work, asks the user for
something, or answers their question is an end-of-turn report, however short,
because the user answers its items by number too. When an output style, a
persona, or any other harness-level instruction imposes its own report layout,
carry the letters into that layout and use this format's section names in place
of its own, such as Results for "Done" and "Still working" -- a layout that asks
for a bullet list is not an exemption. If the active layout genuinely cannot
carry them, say so in the report rather than dropping them silently -- and
reach for that near-never, since `**R1.**` fits wherever the item's own text
fits.

**Every Needs-you item stands on its own**: the user decides from the item
alone, without scrolling back, opening an issue, or searching. A re-listed item
repeats its full explanation every time -- never "unchanged", "see above", or
the number plus a terse label. Like the numbering, this binds every end-of-turn
report, whatever its layout. A spoken reply is the exception: see **Keep a
spoken reply short** in `GLOBAL-INSTRUCTIONS.md`. A card or buttons do not
replace the item: the message still carries every part, also when the app asks
for a short message. An item passed on from another agent or thread keeps every
part too, with the same option numbers. See **Self-Contained Needs-You Items**.

**Keep one topic in one item**: when a result or an assumption leads to
something the user must decide or do, write it once, as the `N` item, with the
facts behind it, and leave out the separate `R` or `A` item, because a split
topic makes the user search for its other half. Make an assumption an `N` item
when later work depends on the user's answer; otherwise it stays an `A` item.
An assumption stated in an `N` item counts as listed: when no other is left,
Assumptions says "None beyond N2", with that item's number. The PR description
still mirrors it. This too binds every end-of-turn report.

See the **Task Complete Summary Format** subsection of
`.github/copilot-instructions.md` for the canonical specification.

## Branching & Commits

- Never commit to `main` directly — always use a feature branch in a **worktree**.
- Create worktrees in `.worktrees/`: `git worktree add .worktrees/<issue#>-<name> -b <branch> main`.
- Branch naming: `<type>/<issue#>-<short-description>` (e.g., `feat/42-user-auth`)
- Commit format: `type(scope): description` (Conventional Commits)
- Merge to `main` only via pull request after the dev loop passes. **This repo
  only allows rebase merges** -- use `gh pr merge <pr-number> --rebase --delete-branch`.
  Merging is pre-authorized -- do not ask. Never merge while hosted CI is red; for
  when hosted CI cannot run, see **Merging a Finished PR Is Pre-Authorized**.
- **All commits must come from a worktree** — the pre-commit hook blocks commits from the repo root.
  See the "Concurrent Session Safety" section in `.github/copilot-instructions.md` for details.
- **After a PR closes**, clean up the worktree and local branch. The recommended
  workflow is to run the `Cleanup-Worktree.ps1` script at the repo root, which
  performs all steps below automatically (auto-detects the branch when invoked
  from inside the worktree):

  ```powershell
  ./Cleanup-Worktree.ps1                           # targeted (auto-detect)
  ./Cleanup-Worktree.ps1 -Branch <name> -Force     # PR closed unmerged
  ./Cleanup-Worktree.ps1 -Sweep                    # + prune stale branches/refs
  ```

  Manual fallback (in order):
  1. Ensure your shell is **not** inside the worktree (e.g., `cd` back to the repo root).
  2. Unlock if needed, then remove the worktree: `git worktree unlock .worktrees/<issue#>-<name> || true; git worktree remove .worktrees/<issue#>-<name>`.
  3. Switch to `main` and pull latest: `git checkout main && git pull`.
  4. If the branch was merged, delete it safely: `git branch -d <branch-name>`.
     - If the PR was closed **without** merging and you still want to delete the branch,
       you must force‑delete it: `git branch -D <branch-name>` (this discards any unmerged work).

## Project-Specific Extensions

Project-specific orientation lives in `CLAUDE.project.md` (created by the consuming project from `CLAUDE.project.md.template`). The line below auto-imports it when present; Claude Code silently ignores the import if the file is absent.

@CLAUDE.project.md
