---
name: test-review
description: "Review and improve a project's tests: measure code coverage, add missing unit tests, add and run live tests for each integration with a test account, fix the defects they find, then run Stryker mutation testing to find tests that prove nothing. Use when the user says /test-review, or asks to review test coverage, add missing tests, run mutation testing or Stryker, or check whether the tests are worth keeping."
---

# Test Review

Make a project's tests worth trusting. Steps 1 to 4 change the project, so do
them on a feature branch and deliver them through a pull request, as the
project's instructions say. Step 5 only analyzes, and then asks the user.

- If the user names only a part, such as "only coverage" or "run Stryker": do
  step 1 and that part.
- If a step cannot run: do the other steps, and say in the report what was not
  done and why.

## 1. Look at what exists

1. Find the test projects, how each one runs, and which tests CI runs.
2. List every integration: each place where the code calls something outside the
   project, such as a web API, a database, a cloud service or a device. For
   each one, list its operations and the live tests that cover them.
3. Run the whole unit test suite. If a test fails: treat it as a defect (step 4)
   before you go on.
4. Create the report folder `~/test-review/<repository>/<short commit>/`, and
   save each report there. It is outside the repository, so nobody commits it,
   and it stays when a worktree is removed.

## 2. Add the missing unit tests

1. Measure coverage per file, by line and by branch, with the project's
   coverage tool. If it has none: use the usual one for the language, such as
   `coverlet.collector` for C#, the coverage provider of Vitest or Jest for
   TypeScript, or Pester's `CodeCoverage` setting for PowerShell.
2. Read the uncovered code, the most important first. Important code is code
   whose failure costs the most: money, data loss, security, or the main task
   of the product.
3. Add a unit test for each important behavior that no test checks, as the
   `behavior-first-testing` skill says. Take the expected result from the
   documentation, the specification or the purpose of the code, not from what
   the code returns today, because a test copied from the output passes on a
   defect.
4. Check that each new test can fail: break the code that it protects, watch
   the test fail, and restore the code.
5. Stop when the important behavior is covered. Do not add tests for generated
   code or simple pass-through code to raise the percentage. List what you left
   uncovered, and why.

## 3. Add and run the live tests

Follow **Provider and Service Boundaries -- Live Tests Are Required** in the
project's `.github/copilot-instructions.md`. If the project has no copy: read
the [shared copy](https://raw.githubusercontent.com/IntelliTect-Samples/IntelliSDLC.ai/deployed/.github/copilot-instructions.md).

For each operation from step 1 that has no live test:

- If a test account or a local instance of the service is available: add a live
  test and run it. Look for one in the project's documentation, its secret
  store and its test configuration.
- If only a personal or production account is available: ask the user before you
  use it, because a test can change or expose real data.
- If no account is available: add the live test, let it skip with a stated
  reason, and ask the user for a test account. Say which service, which
  permissions, and where to store the sign-in. Keep the sign-in itself out of
  the chat.
- If a live test is not reasonable, because the operation costs money, reaches
  other people or cannot be undone: do not run it. Test up to the boundary, and
  list the operation in the report.

Mark each live test with the project's category for live tests, such as
`Category=Live`, so that the unit test run and step 5 can leave it out.

## 4. Fix the defects found

For each test that fails because the code is wrong:

1. Keep the failing test, because it reproduces the defect.
2. Find the root cause, as the `systematic-debugging` skill says.
3. Fix the code, not the test, and run all the tests again.

If you cannot tell whether the code or the expected result is wrong: ask the
user, and do not change either one. If the fix is large or changes the design:
file an issue for it, and list it in the report.

## 5. Find the tests that prove nothing

Run Stryker and analyze its report, as
[references/mutation-testing.md](references/mutation-testing.md) says. It covers
C# and TypeScript. Do this step last, so that it also judges the new tests.

The pull request with steps 2 to 4 does not wait for the user's answer to this
step. Carry out the recommendations that the user picks in a new pull request.

## 6. Report

Report in this order:

1. Coverage before and after, by line and by branch.
2. The unit tests and live tests added, and how many live tests ran, failed and
   were skipped.
3. Each defect found: what was wrong, and whether it is fixed.
4. The results of step 5.
5. What is still uncovered or was not run, and why.
6. The questions for the user: missing test accounts, unclear expected results,
   and which recommendations of step 5 to carry out.
