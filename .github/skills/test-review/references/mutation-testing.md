# Mutation Testing with Stryker

Step 5 of the `test-review` skill.

Stryker makes small changes (mutants) to production code and runs the tests
against each one. A test that fails kills the mutant. A test that kills no
mutant may prove nothing.

This step only analyzes. Leave every test, production file and committed
configuration file as it is, because the user decides at the end which
recommendations to carry out.

## 1. Set up

1. Find the languages. If the repository holds C#: use Stryker.NET
   (`dotnet-stryker`). If it holds TypeScript or JavaScript: use StrykerJS. If
   it holds both: run both. If it holds neither: skip this step and tell the
   user.
2. Look for an existing Stryker configuration in the repository, and for saved
   results in `~/test-review/<repository>/`. Start from those. Reuse a saved
   result only if its run record (below) shows that bail was disabled and that
   the run was complete and belongs to a commit, and if no production, test or
   dependency file changed since that commit. Otherwise: run again.
3. Read the current option list, because options change between versions:
   [Stryker.NET](https://raw.githubusercontent.com/stryker-mutator/stryker-net/master/docs/configuration.md),
   [StrykerJS](https://raw.githubusercontent.com/stryker-mutator/stryker-js/master/docs/configuration.md).
4. Create a folder for each production project inside the report folder of the
   review.
5. If Stryker is missing: install it without changing a committed file.
   - C#: `dotnet tool install dotnet-stryker --tool-path <folder>`, with a
     folder outside the repository.
   - TypeScript: `npm install --no-save @stryker-mutator/core` and the runner
     plugin for the repository's test framework, such as
     `@stryker-mutator/vitest-runner`. With another package manager, install in
     a temporary copy of the repository. The built-in `command` runner cannot
     say which test killed a mutant, so do not use it here.
6. Leave out the tests that call a live service, post anything or need a real
   account, because Stryker runs each test many times.
   - C#: `--test-case-filter`, such as `"Category!=Live"`. The `mtp` test runner
     rejects categories for xUnit v3 and TUnit, so filter by name there, such as
     `"FullyQualifiedName!~LiveTests"`.
   - TypeScript: `testFiles`, or a copy of the test framework's configuration
     that excludes them.
7. Run the remaining tests without Stryker. If one fails: stop and report it,
   because the results of a failing suite mean nothing.

## 2. Run

The results must belong to one commit. If the working tree holds the changes of
steps 2 to 4 of the skill: commit them on the feature branch first. If it holds
other changes: leave them uncommitted, and note in the run record that the
results match no commit.

Put the options in a configuration file in the report folder, and pass its path:
`-f <file>` for Stryker.NET, `stryker run <file>` for StrykerJS. If the
repository has a Stryker configuration: copy it there and change the copy. In
the table, a value that starts with `-` is a command-line flag. Each other value
belongs in the file.

| Setting | Stryker.NET | StrykerJS | Why |
|---|---|---|---|
| Bail off | `--disable-bail` | `--disableBail` | Records every test that kills a mutant, not only the first |
| Reports | `-r json -r html` | `--reporters json,html` | The analysis reads the JSON report |
| Per-test coverage | `"coverage-analysis": "perTest"` (default) | `"coverageAnalysis": "perTest"` | Shows which tests cover each mutant |
| Report place | `-O <folder>`; the reports go in its `reports` folder | `jsonReporter.fileName` and `htmlReporter.fileName`, as absolute paths | Keeps the reports out of the repository |
| Unrelated tests | Not needed | `"vitest": { "related": false }` or `"jest": { "enableFindRelatedTests": false }` | Otherwise group B is missing from the report |
| Partial runs off | No `since`, no `baseline` | `"incremental": false` | A partial run makes good tests look useless |

1. If there is more than one project: run one small project first. From its time
   per tested mutant, estimate the full run and tell the user the estimate.
2. StrykerJS runs every test against each static mutant. After its first test
   run, its log warns when these mutants are slow, and gives their share of the
   time. If the share is more than half: stop the run, set
   `"ignoreStatic": true`, start again, estimate again, and report the static
   mutants as not run. Otherwise: keep `"ignoreStatic": false`.
3. If the estimate is 4 hours or less: run everything. If it is more: run
   project by project, the most important code first. Step 2 of the skill says
   which code is important.
4. After each run, write the run record `run.json` in the project's report
   folder: the full commit, or a note that the results match no commit, the
   exact command, the configuration, the tool version, the tests left out, and
   whether the run finished. The Stryker.NET report does not record its options, so without this file nobody can tell
   later whether bail was off.
5. Check that the repository is unchanged (`git status`), and remove what the
   run left in it.

A nonzero exit code can mean only that the score is below the configured
threshold. If the JSON report exists and is complete: continue. If Stryker stops
on a file that it cannot process: add `!<file>` to `mutate`, run again, and
report the file as not run. Otherwise: stop this step and report the error.

## 3. Analyze the JSON report

Compute the groups with a script, not by eye. In the report, `files` holds the
mutants with `status`, `static`, `coveredBy` and `killedBy`, and `testFiles`
holds the tests with their IDs, names and lines.

Prepare the data:

- Count only mutants with the status `Killed`, `Survived` or `Timeout` as
  tested. An `Ignored` or `CompileError` mutant can list covering tests, but no
  test ran against it.
- Treat the cases of one parameterized test as one test: they share the file and
  the name, or the file and the line. Join their results.
- If several runs share tests: join the runs before you judge a test. Match the
  tests by file and name, because the IDs can change between runs. If a test
  can reach a production project that Stryker has not run yet: do not put it in
  A, B or C, because that run can still show its value. List it in the report as
  not judged.

Put each test into the first group that fits:

- **A. Covers mutated code but kills nothing.** It covers a tested mutant, and
  no `killedBy` lists it. These are the main suspects.
- **B. Covers no mutated code.** No tested mutant lists it in `coveredBy` or
  `killedBy`.
- **C. Redundant.** Each mutant that it kills is also killed by at least one
  other test.
- **Useful.** It is the only test that kills some mutant.

Then list **D. Code that needs a better test**: important code with mutants
that have the status `Survived` or `NoCoverage`.

Read the code of each test in A and B before you judge it, and of each test in C
before you recommend removing it, because Stryker does not see everything:

- If the test checks configuration, wiring, serialization, a past bug, a
  documented limit, or code that Stryker skipped: recommend keep, and say what
  it protects.
- If the test failed when you broke the code by hand in step 2 of the skill:
  recommend keep.
- If the test covers a `Timeout` mutant: mark it uncertain. The report does not
  say which test caused the timeout.
- If the test is in A or B and reaches code that runs once at load, such as a
  static constructor or a module constant: mark it uncertain. The report lists
  no covering tests for these mutants (`"static": true`).

A static mutant can be reported as `Survived` although a test catches it. Before
you list one in D, make the same change by hand in a temporary copy of the
repository and run the tests. If a test fails: leave the mutant out of D, and say
in the report that Stryker misreported it. Otherwise: list it. The result also
settles the tests that are uncertain because of that mutant.

For group C, choose the removals one at a time. Recommend removing a test only
if each mutant it kills is still killed by a test that stays. Two tests that
are each other's only backup are then never both removed.

## 4. Report

Put these parts in the report of the review:

1. Start with the totals: tests, mutants, mutation score, and the number of
   tests in A, B, C and useful.
2. Show the 10 clearest suspects. For each one give the test name, the file and
   line, why it proves nothing, and one recommendation: delete, strengthen,
   merge or keep. Say when it is uncertain.
3. Show the most important entries of D, each with its file and line and the
   behavior that no test checks.
4. Put the full list of A, B, C and D in `weak-tests.md` in the report folder,
   with the facts of parts 2 and 3 for every entry.
5. Give the path of the report folder and the commit the reports came from. If
   the computer is temporary, such as a cloud container: also hand the user the
   files.
6. Say what you did not run or could not check: the tests left out, the
   projects not run, and the uncertain results.
7. Ask the user which recommendations to carry out, and wait for the answer. If
   no user is present: return the question with the report.
