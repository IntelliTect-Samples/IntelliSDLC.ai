<!-- IntelliSDLC.ai global rules, part 2 of 4. Every part applies in every repository and folder. -->
## Deployment Is Continuous

The approval to merge also covers the deployment that follows, in a repository
the user owns or maintains. Deploy without asking: a live service, a restart or
a brief interruption is not a reason to ask, because small, frequent
deployments are easier to check and to undo.

- **Deploy after each merge.** If the merge deploys by itself: merge, and
  follow the deployment to its end. If the repository documents a separate
  deployment step: run it after the merge. If it documents no deployment: stop
  after the merge, and do not invent a step.
- **Check the result**, with the repository's health check or a short run of
  what changed. If it failed: make sure the earlier version runs again, through
  the repository's rollback or a PR that reverts the change. Then find the
  cause, and report both.
- **Wait only when deployment is timed.** If the repository's committed
  instructions, or the user, say that deployment is timed: follow the time,
  event or person they name. If the merge itself deploys: hold the merge until
  then. Otherwise: merge, and hold only the deployment. List what waits under
  **Needs you** when it needs a person. Without such a statement, deployment is
  continuous.
- **Know where a project says so.** It has a `## Deployment` section in its own
  instruction file that starts, for example, "Deployment is timed: deploy only
  after the owner approves the release." If the user asks for timed deployment in
  one project: add that section there, so that later sessions follow it.
- **Respect the platform's own checks.** If the agent platform's safety check
  blocks the merge or the deployment: do not work around it. Use its permission
  prompt, or list the step under **Needs you** with what blocked it.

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

## Reporting

- **Surface assumptions.** When you continue without the user and resolve an
  ambiguity yourself, list every such assumption (what you assumed, what it drove)
  at the end. Say "None" when there were none. Mirror them in the PR description.
- **Number report items** so the user can answer one by name: results `R1`,
  assumptions `A1`, items needing the user `N1`, answers to the user's
  questions `Q1`. `N` numbers are stable for the
  session -- never reused, re-listed until answered. In the next report, an
  answered item moves, under its same number, to a **Closed** section just
  above **Needs you**, with the answer and what you did with it. It appears
  there once. An item withdrawn without an answer moves there too, with the
  reason. Omit the section when no item was answered or withdrawn. Keep **Needs you**
  for open items only. `R`, `A` and `Q` restart in
  each report. This applies to every end-of-turn report, whatever its layout.
  A chat or thread message that reports work, asks the user for something, or
  answers their question is an end-of-turn report, however short, because the
  user answers its items by number too. Leave out an empty section, except
  Assumptions, which then says "None". Example:
  ```markdown
  - **Results**:
    - **R1.** The export button works in Safari again, and a test covers it.
  - **Assumptions**:
    - **A1.** Only Safari 17 and later matter, so older versions are untested.
  - **Needs you**:
    - **N1.** The library that writes the export files needs a paid license
      from 1 March, and only you can buy it. Options: **1** buy it for $99 a
      year; **2** use the free library, which cannot write PDF files. Recommend
      **1**, because customers export PDF files. Your answer decides which
      library the next release ships. Reply `N1: 1` or `N1: 2`.
  - **Questions**:
    - **Q1.** "Does export work offline?" Yes. It runs in the browser.
  ```
- **Answer the user's questions in a Questions section, last.** Order the list
  sections Results, Assumptions, Closed, Needs you, Questions: the user reads
  from the bottom up and often skips the first three. Open each `Q` item with
  a short quote of the question, then answer it. Answer each question once, so
  the bottom of each report holds only new answers.
  Work that an answer starts also gets an `N` or `A` item.
- **Every Needs-you item stands on its own.** The user must decide from the item
  alone, without scrolling back, opening an issue, or searching. Write it, and
  every `Q` item, as if the user has not read Results, Assumptions or Closed:
  never point to them, and restate any fact from them that the item needs. Give what is
  being decided and why it needs them, in plain words (a number, issue/PR
  reference or label is not context; a link never replaces the explanation);
  the options and what each does, with the exact command for anything they must
  run; your recommendation and why; what the answer unblocks and how to answer
  ("reply N3: 2", or its buttons -- next bullet). A re-listed item repeats its
  full explanation every time -- never "unchanged" or "see above". Short, but
  complete. This too applies to every end-of-turn report.
- **Keep one topic in one item.** When a result or an assumption leads to
  something the user must decide or do, write it once, as the `N` item, with
  the facts behind it, and leave out the separate `R` or `A` item, because a
  topic split between two sections makes the user search for its other half.
  Make an assumption an `N` item when later work depends on the user's answer;
  otherwise it stays an `A` item. An assumption stated in an `N` item counts as
  listed: when no other is left, Assumptions says "None beyond N2", with that
  item's number. The PR description still mirrors it.
- **Offer each Needs-you decision as buttons** when a user is present and the
  harness has a tool that shows clickable choices (in Claude Code,
  `AskUserQuestion`). Not in an unattended run or a subagent: there, the text
  list is the whole answer. Write the report first. Then ask through the tool,
  once any work that does not depend on the answers is done or running in the
  background. Ask one question per decision, each option a button, with the
  item number (`N3`) in the question. Put the recommended option first, with
  "(Recommended)" in its label. Ask up to four questions in one dialog, and the
  next four in a new dialog after each dialog is answered. Use buttons only for a
  choice between two and four options; an item that is a command to run, a
  typed value, or more than four options stays text only. Each question stands
  on its own, because the dialog can hide the report.
- **Keep the text list, and respect a typed or skipped answer.** Keep the
  numbered Needs-you list in the report text too, as the record, and so the user
  can still reply by item number in chat. Never ask the user to type an option
  number when buttons are available: the text item says its buttons follow, in
  place of "reply N3: 2". Do not tell the user to use the "Other" row. A message
  the user types in the chat instead is their answer, or a question to answer
  first. A skipped question, or one returned with no preference, means the user
  is not ready yet. It is not a decision: do not act on it. Keep the item open.
  Do not ask it again in the same turn; ask it again with buttons in the next
  report, until it is answered.
- **Write prose about 80% of the way to ASD-STE100** (Simplified Technical
  English) when a person reads it, such as reports, explanations, Needs-you
  items, PR and issue bodies, hand-off comments and review findings. Write one
  instruction per sentence, verb first. Keep a sentence that instructs to 20
  words or fewer, and a sentence that describes to 25. Use the active voice.
  Use one term for one thing -- never rotate synonyms. Use a verb, not a noun
  made from one. Put three or more parallel points in a list. Keep every hedge
  that carries meaning: "may have failed" stays "may have failed". The other
  20% is for meaning: use a longer sentence when a trade-off, risk or cause
  needs it, and never drop a fact to shorten one. The rule shapes sentences,
  not structure: the `R`/`A`/`N`/`Q` numbers, and the options and the
  recommendation in every Needs-you item, stay. Do not apply it to code,
  commands or quoted output. Do not apply it to text a person publishes or
  sends as their own: that text keeps the person's own style.
