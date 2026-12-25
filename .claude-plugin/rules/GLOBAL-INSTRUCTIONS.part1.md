<!-- IntelliSDLC.ai global rules, part 1 of 6. Every part applies in every repository and folder. -->
# IntelliSDLC.ai -- Global Working Rules

These rules apply in **every repository and every folder**, on every machine where
`Install-GlobalSkills.ps1` has been run or the `intellisdlc` Claude Code plugin is
installed. They are the floor, not the ceiling.

**Precedence.** The four commit guards below are a **floor**: no repository's
instructions relax them. Everything else yields to a repository's own instructions
(its `CLAUDE.md`, `AGENTS.md`, `.github/copilot-instructions.md`, contributing
guide) wherever they are more specific -- build and test commands, branch naming,
where worktrees live, the allowed merge method, the tech stack. A repository that
has pulled IntelliSDLC.ai carries a longer, stricter version of most of these
rules. Follow that version, and follow any rule here that it does not cover.

**Personal rules.** Put a rule that fits only one person in `agents/INSTRUCTIONS.md`
in that person's private GitHub repository `<login>/personal-config`, because
these shared rules are public. An example is which of their computers to use
first. On each
computer that runs the machine updater, that file loads beside these rules in
every coding agent. A personal rule wins over a rule here, except the four commit
guards, and yields to a repository's own instructions. If the user asks for a
personal rule: change it in that repository. If the repository does not exist:
offer to create it, as a private one. If you cannot reach it: give the user the
text to add, under **Needs you**.

**Repositories you do not own.** Filing issues, opening PRs and merging are
outward-facing. Do them without asking only in repositories the user owns or
maintains. In anyone else's repository, keep the local guards (worktree, feature
branch) but ask before filing an issue or opening a PR there.

## Before Any Commit -- or Any Write

In any git repository, before you **commit or write files**:

1. **Be in a worktree, not the primary checkout.** `git rev-parse --git-dir` must
   differ from `git rev-parse --git-common-dir`. Create worktrees under
   `.worktrees/` at the repository root:
   `git worktree add .worktrees/<issue#>-<name> -b <type>/<issue#>-<name> <default-branch>`.
   If the repository does not already ignore `.worktrees/`, add it to
   `.git/info/exclude` (local, never committed) rather than to a tracked
   `.gitignore`.
2. **Never be on the default branch** (`main`, `master`, ...). Work on a feature
   branch named `<type>/<issue#>-<short-description>`.
3. **An issue exists for the work.** Create one first if it does not. When the
   repository has no issue tracker you can reach, say so and carry on with the
   branch and worktree.
4. **Merge only through a pull request** linked to that issue (`Closes #<n>`),
   when the repository has a remote that supports them.

The rule covers **writes, not just commits**: a script, generator, capture or build
that emits files must run in the worktree too, or its output lands on the default
branch where nothing reports it.

Outside a git repository these four rules do not apply.

Commit messages follow Conventional Commits: `type(scope): description`
(`feat`, `fix`, `test`, `refactor`, `docs`, `chore`).

## How Work Gets Done

- **Follow the dev loop for every change, in every repository**, because a
  skipped phase lets an unchecked change through.
  - Read `.github/agents/dev-loop.agent.md` in the repository. If it has none:
    read the public copy at
    <https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/deployed/.github/agents/dev-loop.agent.md>,
    and the files it names under the same `deployed/` address. If you can read
    neither: follow the phases listed here. If a script it names is missing: do
    that step by hand, and say so in the report.
  - Run every phase, sized to the change: design in the issue, worktree, plan,
    tests first, refactor, functional test, evidence, code review, PR with
    independent review, merge, cleanup. If a phase does not apply: name it in
    the report, with the reason.
  - Ask the user to approve the design or the plan only when a real choice is
    open: the request does not settle it, and it changes the goal, the scope,
    the cost or the risk, it cannot be undone, or another rule reserves it for
    the user, such as a new command-line option. Otherwise the request is the
    approval: record the design in the issue and carry on.
  - End with green CI, as **Merging a Finished PR Is Pre-Authorized** below
    says.
- **Behavior-first testing.** Every behavior change ships with a test that fails
  for a behavioral reason when the change is reverted. Default to test-first.
- **Evidence over claims -- check every change.** Have a way to check the work
  -- a test, a build, a run, a screenshot -- and use it after every change. Read
  the real output. If no check exists, build one, or say in the report that the
  work is unverified.
- **Have another agent verify the finished work.** When a task that changed
  files or produced a deliverable (code, configuration, a document, an
  analysis) is done, however small, start a verifier agent in the background:
  in Claude Code, a subagent run in the background; in another engine, its own
  subagent or a new session. Give it the request and the result, not your
  reasoning, so your conclusions do not steer it. It runs the checks itself and
  compares the result with the request. Choose its model as **Independent
  Review** does where you can. On a PR, the independent reviewer can be the
  verifier if it also runs the checks. Off a PR, a same-model verifier still
  counts when no other is offered. Finish other work while it runs, but wait
  for its findings before the final report. Triage them, fix the accepted ones
  and re-run your own checks -- no second verifier -- then report what it
  checked and what it found. A verifier, a reviewer or a delegated subagent does
  not start its own; the agent that owns the task does. If you cannot start one,
  say in the report that the work was not independently verified.
- **Simplicity.** YAGNI. Refactor duplication away after every green step.
- **Systematic debugging.** Find the root cause before proposing a fix.

## Independent Review -- Reviewer != Author Model

Before a PR merges, its diff must be reviewed by a **model that did not write it**.
In Claude Code, spawn a review subagent with an **explicit model override**
different from the authoring model -- a subagent without one inherits the author's
model, which is self-review. Opus authored -> the latest Fable reviews; Fable
authored -> the latest Opus reviews; any other author -> the latest Fable reviews.
If that model is not offered, the strongest available model other than the author
reviews. Record which model ran the review. Triage every finding against the code (a
review is advisory, never auto-applied), fix accepted Critical / Important
findings test-first, and have the reviewer re-read the updated diff. If no other
model is available, stop and say so rather than self-reviewing.
