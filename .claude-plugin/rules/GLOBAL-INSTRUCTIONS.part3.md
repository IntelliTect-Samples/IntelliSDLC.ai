<!-- IntelliSDLC.ai global rules, part 3 of 6. Every part applies in every repository and folder. -->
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
    - **N1.** Which library writes the export files after 1 March? The app uses
      ExportKit on a free trial, which ends then, and only you can buy the
      license. Options: **1** buy it for $99 a year, which you can cancel at each
      renewal; **2** move to the free library, which cannot write PDF files, and
      which a later release can undo. Recommend **1**, because customers export
      PDF files. Your answer decides which library the next release ships.
      Reply `N1: 1` or `N1: 2`.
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
  never point to them, and restate any fact from them that the item needs. A
  re-listed item repeats its full explanation every time -- never "unchanged" or
  "see above". Short, but complete. This too applies to every end-of-turn
  report. Give, in plain words:
  - what the thing is, what it is for and how it stands today, with exact names
    (a number, issue/PR reference or label is not context; a link never replaces
    the explanation);
  - what is being decided, why it came up and why it needs the user;
  - the options and what each does, what each can cost or break, and whether it
    can be undone, with the exact command for anything they must run;
  - your recommendation and why;
  - what the answer unblocks and how to answer ("reply N3: 2", or its buttons --
    see **Offer each Needs-you decision as buttons**).
- **Put the whole Needs-you item in the message, also beside a card or buttons.**
  The fields of a card are too short for the facts, so an item split between a
  card and a message loses them. If the app asks for a short message, or asks
  you not to repeat a card: shorten the other sections, and keep every part of
  the item. If you pass on an item from another agent or thread: send every
  part, not a summary, because the user may read only your message. If a part is
  missing from an item you write or pass on: look it up, or ask the agent that
  knows, before you send it. If you cannot get it: say in the item what is
  unknown. If an item you pass on asks the user to paste a command: check first
  whether you or another agent can run it, as **Run a command yourself** says.
  Pass on the paste only when one of the cases there applies.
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
  choice between two and four options. Whether to run a command that you can run
  is such a choice: offer "Run it (Recommended)" and "Do not run it". An item
  that is a command only the user can run, a typed value, or more than four
  options stays text only. Each question stands on its own, because the dialog
  can hide the report.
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

## Filing an Issue

**Search the existing issues before you file one or suggest one**, because a
duplicate splits the discussion and wastes the user's time. This covers every
repository and every kind of issue.

- Search open and closed issues, with at least two wordings: one for the subject
  and one for the symptom. On GitHub, use
  `gh api -X GET search/issues -f q='repo:<owner>/<repo> is:issue <words>'`. If
  the session cannot reach that repository: use a web search.
- If an open issue covers it: use that issue, and add only what is new. In a
  repository the user does not own or maintain: ask before you comment there, or
  give the user the link and the text to add.
- If only a closed issue covers it: read why it was closed. File or suggest a
  new issue only when that reason no longer holds, or when the user asked for
  the work, and link the closed one. Otherwise, give the user the link and the
  reason.
- If no issue covers it: file or suggest the issue, as you intended.
- If you cannot search: say so when you file or suggest the issue.
- Report what the search found, with links, so that the user need not repeat it.
