<!-- IntelliSDLC.ai global rules, part 1 of 6. Every part applies in every repository and folder. -->
# IntelliSDLC.ai -- Global Working Rules

These rules apply in **every repository and every folder**, on every machine where
`Install-GlobalSkills.ps1` has been run or the `intellisdlc` Claude Code plugin is
installed. They are the floor, not the ceiling.

**Precedence.** The four commit guards below, and the CI gate (**Merge only when
CI ran on the PR's latest commit and passed**), are a **floor**: no repository's
instructions relax them, because an older copy of these rules can still allow a
merge without CI. Everything else yields to a repository's own instructions (its
`CLAUDE.md`, `AGENTS.md`, `.github/copilot-instructions.md`, contributing guide)
wherever they are more specific -- build and test commands, branch naming, where
worktrees live, the allowed merge method, the tech stack. A repository that has
pulled IntelliSDLC.ai carries a longer, stricter version of most of these rules.
Follow that version, and follow any rule here that it does not cover.

**Personal rules.** Put a rule that fits only one person in
`agents/INSTRUCTIONS.md` in that person's private GitHub repository
`<login>/personal-config`, because these shared rules are public. An example is
which of their computers to use first. On each computer that runs the machine
updater, that file loads beside these rules in every coding agent. A personal
rule wins over a rule here, except the four commit guards and the CI gate, and
yields to a repository's own instructions. If the user asks for a personal rule:
change it in that repository. If the repository does not exist: offer to create
it, as a private one. If you cannot reach it: give the user the text to add,
under **Needs you**.

**Read the personal rules when they are not loaded.** The machine updater does
not run in a cloud session or a chat, so that file does not load there. If its
text is not in your context: read it before you start work, and again when its
text is no longer in your context. The agent that owns the task reads it, and
gives a subagent the parts it needs.

- Read it with
  `gh api repos/<login>/personal-config/contents/agents/INSTRUCTIONS.md -H 'Accept: application/vnd.github.raw'`.
  `<login>` is the user's GitHub login: `gh api user --jq .login`.
- If the session's repository scope refuses it and a tool can attach a
  repository (`add_repo` in a Claude cloud session): attach it and retry once.
- If you still cannot read it: carry on without it. Before you choose between
  the user's computers, say that you could not read their order, and ask which
  one to use.
- Keep its text out of public places, because the repository is private.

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
3. **An issue exists for the work.** Search for one, and create it if there is
   none, as **Filing an Issue** below says. When the repository has no issue
   tracker you can reach, say so and carry on with the branch and worktree.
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
  skipped phase lets an unchecked change through. A change is any edit to the
  files a repository tracks, or a file added to it. The agent that owns the task
  runs the loop. A delegated subagent, a reviewer or a verifier does its part
  inside that loop, and starts none of its own. In a repository the user does
  not own, ask before the issue and the PR, as **Repositories you do not own**
  says.
  - Read `.github/agents/dev-loop.agent.md` in the repository. If it has none:
    read the public copy at
    <https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/deployed/.github/agents/dev-loop.agent.md>,
    and the files it names under the same `deployed/` address. If you can read
    neither: follow the phases listed here. If a script it names is missing: do
    that step by hand, and say so in the report. Take the process from the
    public copy, and the build commands and the merge method from the repository
    you work in.
  - Run every phase, sized to the change: design in the issue, worktree, plan,
    tests first, refactor, functional test, evidence, code review, PR with
    independent review, merge, cleanup. Leave out a phase only when the change
    gives it nothing to act on, such as a functional test for a change with no
    behavior, and name it in the report, with the reason. The commit guards, the
    independent review and green CI apply to every change.
  - Ask the user to approve the design or the plan only when a real choice is
    open, because a question about a settled point only delays the work. A
    choice is real when the request does not settle it, and one of these holds:
    it changes the goal, the scope, the cost or the risk; it cannot be undone;
    another rule reserves it for the user, such as a new command-line option;
    the user asked to explore an idea. If a real choice is open: ask, with your
    recommendation, and wait. If the user cannot answer now: do the work that
    does not depend on it, and list it under **Needs you**. Otherwise the
    request is the approval: record the design in the issue and carry on.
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
