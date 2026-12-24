<!-- IntelliSDLC.ai global rules, part 2 of 5. Every part applies in every repository and folder. -->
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
- **Continuous: deploy after each merge.** If the merge deploys by itself:
  merge, and follow the deployment to its end. If the repository documents a
  separate deployment step: run it after the merge. If it documents no
  deployment: stop after the merge, and do not invent a step.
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
