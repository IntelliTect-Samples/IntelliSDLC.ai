<!-- IntelliSDLC.ai global rules, part 2 of 6. Every part applies in every repository and folder. -->
## Merging a Finished PR Is Pre-Authorized

When the gates hold -- independent review done and recorded, tests green, and CI
green on the PR's latest commit, with the unit tests when the repository holds
code -- in a repository the user owns or maintains, **merge the PR with the
repository's allowed merge method, close its issue, and clean up the worktree
and branch without asking**, then report. Stop and ask only when the PR or issue
is labelled `hold`, the review evidence is missing, the PR belongs to someone
else, or the change is outside the agreed design. That list governs merging; it
does not stop a rebase of your own or another session's PR. When the merge would
deploy a project whose deployment is timed, hold it as **Deployment Is
Continuous** below says.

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

**When hosted CI cannot run at all** (used-up build minutes, billing block,
outage), run the same checks on the fallback machines that the repository's
committed instructions list. If they list none: use the **CI Fallback** list in
the user's personal rules (`agents/INSTRUCTIONS.md` in
`<login>/personal-config`; read it there if it is not loaded). Do not run a PR
from a fork on a machine from either list: anyone can open one, and the run
executes its code on the user's computer. A fork PR waits for hosted CI. Try the
machines in the listed order, and merge on a passing run. Try the next machine
only when one is blocked: a run that finishes with failures is a failed check.
Name the machine and paste its output, with real counts, in the PR. Cite the
error GitHub showed for this PR. Report each use of a machine the list marks as
report-on-use. If neither list names a machine, or the repository lists none and
you cannot read the personal list, or all are blocked: do not merge, and list
the PR under **Needs you**. A hosted run that ran and failed is still a hard
stop, also when the same failure is pre-existing on `main`: fix it first, in
this PR or in one before it. A repository that has pulled IntelliSDLC.ai states
the full rule in its `CLAUDE.md`.

**Rebasing needs no approval either** for your own PR or another of the user's
sessions' PRs; never rebase or push to another author's PR without asking. When
such a PR falls behind or conflicts with its default branch, record the fetched
remote tip (`git rev-parse origin/<branch>`), rebase onto the default branch
and resolve conflicts. Re-run the tests and gates; push with
`--force-with-lease=<branch>:<that-sha>`, never a bare `--force` or bare lease:
worktrees share remote-tracking refs. Hand another session's rebase to that
session; if it cannot be resumed, do it in your own worktree. Never ask the user
about a rebase. Hand-resolved conflicts need a fresh independent review; a clean
rebase does not.

## Deployment Is Continuous

The pre-authorization to merge also covers the deployment that follows, in a
repository the user owns or maintains. Deploy without asking: a live service, a
restart or a brief interruption is not a reason to ask, because small, frequent
deployments are easier to check and to undo.

- **Look for the project's statement first.** Read the `## Deployment` section
  of the project's own instruction file, and the workflows that run after a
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

## Adding Command-Line Options -- Prompt First

A new flag, switch, argument or environment-variable toggle is an API decision.
**Stop and get explicit approval first**, with a recommendation -- prefer changing
the default over adding an option. This holds in autopilot / unattended mode too.

## Non-Interactive Runs -- Never Block on Input

A command-line tool or script must **never wait for input it cannot get**. When it
is not interactive -- stdin redirected or piped, PowerShell's `-NonInteractive`,
CI (`CI` set and not `false` or `0`), a scheduled task or service, a host or
console that cannot prompt -- it takes a non-interactive path or fails fast,
naming the flag or command to use instead. Guard every prompt, pass child processes their non-interactive flags
(`--yes`, `--no-input`, ...), give every picker or confirmation a documented
non-interactive equivalent, and test that path with input redirected. A command
block handed to the user to paste is interactive by definition.
