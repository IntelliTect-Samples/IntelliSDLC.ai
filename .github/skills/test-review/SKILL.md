---
name: test-review
description: "Review and improve a project's tests: measure code coverage, add missing unit tests, add and run live tests for each integration with a test account, fix the defects they find, then run Stryker mutation testing to find tests that prove nothing. Use when the user says /test-review, or asks to review test coverage, add missing tests, run mutation testing or Stryker, or check whether the tests are worth keeping."
---

# Test Review

Make a project's tests worth trusting. Steps 1 to 4 change the project, so do
them on a feature branch and deliver them through a pull request, as the
project's instructions say. If the repository has no remote: commit on the
branch, and say so in the report. Step 5 only analyzes, and then asks the user.

- If the user names only a part, such as "only coverage" or "run Stryker": do
  step 1 and that part.
- If a step cannot run: do the other steps, and say in the report what was not
  done and why.
- If a skill named here is not installed: read it from the
  [shared skills](https://github.com/IntelliTect-Samples/IntelliSDLC.ai/tree/deployed/.github/skills).

## 1. Look at what exists

1. Find the test projects, how each one runs, and which tests CI runs.
2. List every integration: each place where the code calls something outside the
   project, such as a web API, a database, a cloud service or a device. For
   each one, list its operations and the live tests that cover them.
3. Run the whole unit test suite. If a test fails: do step 4 for it before you
   go on.
4. Create the report folder `~/test-review/<repository>/<yyyy-MM-dd-HHmm>/`, and
   save each report there with the commit it came from. The folder is outside
   the repository, so nobody commits it, and it stays when a worktree is
   removed.

## 2. Add the missing unit tests

1. Measure coverage per file, by line and by branch, with the project's
   coverage tool. If it has none: add the usual one for the language, such as
   `coverlet.collector` for C# or the coverage provider of Vitest or Jest for
   TypeScript, or use Pester's `CodeCoverage` setting for PowerShell. Commit it
   with the tests, so that the next review can measure the same way.
2. Read the uncovered code, the most important first. Important code is code
   whose failure costs the most: money, data loss, security, or the main task
   of the product. Start with the operations that delete, replace or send data.
   Look for defects while you read, because reading finds defects that a
   coverage number does not show.
3. Add a unit test for each important behavior that no test checks, as the
   `behavior-first-testing` skill says. Take the expected result from the
   documentation, the specification or the purpose of the code, not from what
   the code returns today, because a test copied from the output passes on a
   defect.
4. For each operation that deletes, replaces or sends data, test these inputs
   too: a mistyped number or date, and an empty list or value. Expect no
   change, and an error unless the documentation says otherwise. A wrong value
   can remove a limit, and an empty one can select everything.
5. If the project has a command line: test the commands in the test process,
   with a fake service, a temporary folder and no real sign-in, because a test
   of the inner functions does not show that the command reads its arguments
   correctly. If a module or script wraps another command line: test that each
   option it passes exists there. If the wrapper has a dry run: test that it
   changes nothing.
6. If the code handles dates or times: run the suite once in a distant time zone
   (for example `TZ=Pacific/Auckland`), because a date that is right in one zone
   can be a day off in another. .NET on Windows ignores `TZ`, so use a fake
   `TimeProvider` there. If the code reads the clock directly: list it as not
   checked.
7. Check that each new test can fail: break the code that it protects, watch
   the test fail, and restore the code. A test that already failed on a defect
   has passed this check.
8. Stop when the important behavior is covered. Do not add tests for generated
   code or simple pass-through code to raise the percentage. List what you left
   uncovered, and why.

## 3. Add and run the live tests

Follow **Provider and Service Boundaries -- Live Tests Are Required** in the
project's `.github/copilot-instructions.md`. If the project has no copy: read
the [shared copy](https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/deployed/.github/copilot-instructions.md).

Run the live tests that exist. If one fails because an integration behaves
differently than the test expects: do step 4 for it. If one tests no integration
of the project: ask the user what it is for.

For each operation from step 1 that has no live test, use the first case that
fits:

- If running it is not reasonable even with a test account or a local instance,
  because the operation costs money, reaches other people or cannot be undone:
  write it as an opt-in test, as **Provider and Service Boundaries** says, and
  leave its switch off. List the operation in the report as not tested live.
- If a test account or a local instance of the service is available: add a live
  test and run it. Look for one in the project's documentation, its secret
  store and its test configuration. If the local instance is not running: start
  it for the test run, and stop it afterwards.
- If only a personal or production account is available: ask the user before you
  use it, because a test can change or expose real data.
- If no account is available: add the live test, let it skip with a stated
  reason, and ask the user for a test account. Say which service, which
  permissions, and where to store the sign-in. Keep the sign-in itself out of
  the chat.

Mark each live test the way the project does. If it has no way yet: use a
category (`Category=Live`) in C#, and a separate folder with its own test
command in TypeScript. Make sure that the normal unit test command leaves the
live tests out, because step 5 runs each unit test many times.

## 4. Fix the defects found

For each failing test, find out which side is wrong. Compare the test with the
documentation, the specification and the purpose of the code.

- If the code is wrong: keep the failing test, because it reproduces the defect.
  Find the root cause, as the `systematic-debugging` skill says. Fix the code,
  not the test, and run all the tests again.
- If the test expects the wrong result: correct the test, and say so in the
  report.
- If you cannot tell: ask the user, and do not change either one.
- If the fix is large or changes the design: file an issue for it, and list it
  in the report.

## 5. Find the tests that prove nothing

Run Stryker and analyze its report, as
[references/mutation-testing.md](references/mutation-testing.md) says. It covers
C#, TypeScript and JavaScript. Do this step last, so that it also judges the new
tests.

The pull request with steps 2 to 4 does not wait for the user's answer to this
step. Carry out the recommendations that the user picks in a new pull request.

## 6. Report

Report these parts, in the project's own report layout if it has one:

1. Coverage before and after, by line and by branch.
2. The unit tests and live tests added, and how many live tests ran, failed and
   were skipped.
3. Each defect found: what was wrong, and whether it is fixed.
4. The results of step 5.
5. What is still uncovered or was not run, and why.
6. The questions for the user: missing test accounts, unclear expected results,
   and which recommendations of step 5 to carry out.
