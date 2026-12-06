# Writing Instructions for Agents

Agents read instruction files (`CLAUDE.md`, `GLOBAL-INSTRUCTIONS.md`,
`.github/copilot-instructions.md`, agents, skills) at the start of every
session. This file lists the practices that make those instructions work, and a
checklist to review them. Use it when you write or review any instruction in
this repository.

## Why this matters

An instruction file loads into every session, so a weak line costs every
session. Current models follow instructions closely and literally. A vague rule
gets guessed at. A rule that only names one incident does not reach the next,
similar case. A rule in capital letters gets applied where it does not fit.

## The practices

1. **Say what to do, in the imperative.** Write "Run the tests after each
   change", not "Tests should be run". When you must forbid something, give the
   thing to do instead in the same sentence: "Use `--body-file`, not `--body`."
   A bare "don't" leaves the agent to guess the right action.
2. **Give the reason.** Add one clause on why the rule exists: "...because
   inline bodies lose newlines on Windows." With the reason, the agent can apply
   the rule to cases it does not name, and can tell when it does not apply.
3. **Be specific and checkable.** Name the command, file, field, threshold or
   value. "Keep a sentence to 20 words or fewer" can be checked; "keep it
   short" cannot. A reviewer must be able to say whether the rule was followed.
4. **Put the condition first, and cover every branch.** Write "If X: do A.
   Otherwise: do B." Say what happens when the normal path fails (the
   fallback), and what happens when the input is missing.
5. **Keep emphasis calm.** Write "Use this tool when..." rather than
   "CRITICAL: you MUST...". Strong emphasis makes current models over-apply a
   rule, and it weakens the few real hard stops. Keep bold and "never" for
   rules whose break cannot be undone.
6. **Generalize from the request.** An owner's request usually names one
   incident, one machine or one file. Write the general rule, and keep the
   incident as the reason or the example. Keep project names, machine names and
   personal details out of shared files; they belong in the consuming
   project's own files.
7. **Keep one rule in one place.** Before you add a rule, search for rules on
   the same subject. Change or replace the existing rule rather than adding a
   second one beside it. Other files link to the one source. Two versions of a
   rule drift apart and then contradict each other.
8. **State the scope.** Say who and what the rule applies to (every report,
   every block handed to the user, this repository only), and what it
   overrides.
9. **Be concise.** Cut what an agent already does without being told. Cut
   history: the issue and the commit message hold it. Prefer one short example
   to a paragraph of description, for any rule about the shape of an output.
10. **Make examples match the rule exactly.** Agents copy examples closely. An
    example that breaks the rule teaches the break.
11. **Write the prose for a reader, not a lawyer.** Follow the plain-language
    rule in `GLOBAL-INSTRUCTIONS.md` (about 80% of the way to ASD-STE100): one
    instruction per sentence, verb first, active voice, one term for one thing.
12. **Pin it with a test.** In this repository, a Pester test checks each
    clause of a rule, so a later edit that drops it fails CI.

## Rewriting an owner's request

The owner's words state the intent. They are not finished instruction text.

1. Find what the owner wants to change, and why (the incident behind it).
2. Search the instruction files for every rule on the same subject.
3. Write the rule with the practices above. Fit it into the existing rule, or
   replace that rule.
4. Keep every decision the owner made. If the rewrite changes a decision,
   or the request leaves one open, ask the owner. Do not decide it silently.
5. Quote the owner's request in the issue, and put the rewritten rule in the
   PR body, so the owner can compare the two.

## Review checklist

For each instruction a change adds or edits, check:

- [ ] It says what to do, in the imperative, with the alternative to any
      prohibition. (1)
- [ ] It gives the reason. (2)
- [ ] A reviewer can tell whether it was followed. (3)
- [ ] Each condition comes first, and every branch, including the fallback,
      has an action. (4)
- [ ] It uses no capital letters, "MUST", bold or "never" that the risk does
      not justify. (5)
- [ ] It states a general rule, with no project, machine or personal names in a
      shared file. (6)
- [ ] No other rule covers the same subject or contradicts it. (7)
- [ ] Its scope is clear. (8)
- [ ] It holds no history, and nothing the agent does by default. (9)
- [ ] Its examples follow it exactly. (10)
- [ ] Its prose follows the plain-language rule. (11)
- [ ] A test pins each clause. (12)

## Sources

- Anthropic, [Prompting best practices](https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices):
  be explicit, add context and motivation, say what to do instead of what not
  to do, use examples, soften aggressive emphasis.
- Anthropic, [Using CLAUDE.md files](https://claude.com/resources/articles/using-claude-md-files):
  keep the file concise, add only what solves a real problem, iterate on it.
- ASD-STE100 Simplified Technical English, as applied in
  `GLOBAL-INSTRUCTIONS.md`.
