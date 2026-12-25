#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for the /test-review skill (issue #685).
#
# The skill reviews a project's tests and ends with a Stryker analysis. Agents
# run it unattended in many repositories, so these tests pin each clause that
# keeps the result honest (bail off, no partial runs, live tests left out of
# Stryker) or keeps the run safe (analysis only, no production accounts).

BeforeAll {
    $script:RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '../../..') | Select-Object -ExpandProperty Path
    $script:SkillDir = Join-Path $script:RepoRoot '.github/skills/test-review'
    $script:Skill = Get-Content -Raw -LiteralPath (Join-Path $script:SkillDir 'SKILL.md')
    $script:Mutation = Get-Content -Raw -LiteralPath (Join-Path $script:SkillDir 'references/mutation-testing.md')

    # The level-2 section whose heading starts with $Heading.
    function Get-Section {
        param([string]$Text, [string]$Heading)
        $m = [regex]::Match($Text, "(?ms)^## $([regex]::Escape($Heading)).*?(?=^## |\z)")
        $m.Success | Should -BeTrue -Because "the section '$Heading' must exist"
        $m.Value
    }

    # Whole clauses, not single words. Line breaks and bold do not matter.
    function Assert-Clause {
        param([string]$Text, [string[]]$Clause)
        $flat = ($Text -replace '\*\*', '') -replace '\s+', ' '
        foreach ($c in $Clause) { $flat.Contains($c) | Should -BeTrue -Because "the section must say: $c" }
    }
}

Describe 'The /test-review skill is offered everywhere' {
    It 'is named after its folder, so the command is /test-review' {
        $script:Skill | Should -Match '(?s)\A---\r?\nname: test-review\r?\n'
    }

    It 'names the requests that start it, within the 1024 characters a description may have' {
        $description = [regex]::Match($script:Skill, '(?m)^description: "(.*)"\r?$').Groups[1].Value
        $description | Should -Match '/test-review'
        $description | Should -Match 'Stryker'
        $description | Should -Match 'live tests'
        $description.Length | Should -BeLessOrEqual 1024
    }

    It 'ships in the plugin, which is also the list for the machine-wide install' {
        $manifest = Get-Content -Raw -LiteralPath (Join-Path $script:RepoRoot '.claude-plugin/plugin.json') | ConvertFrom-Json
        $manifest.skills | Should -Contain './.github/skills/test-review'
    }

    It 'is in the skills table of the shared instructions' {
        Get-Content -Raw -LiteralPath (Join-Path $script:RepoRoot '.github/copilot-instructions.md') |
            Should -Match '(?m)^\| `test-review` \|'
    }

    It 'has no separate Stryker skill beside it' {
        Join-Path $script:RepoRoot '.github/skills/stryker' | Should -Not -Exist
    }
}

Describe 'The review' {
    It 'delivers through a pull request, and does only the part the user names' {
        Assert-Clause ($script:Skill -split '(?m)^## ')[0] @(
            'do them on a feature branch and deliver them through a pull request'
            'If the user names only a part, such as "only coverage" or "run Stryker": do step 1 and that part.'
            'If a step cannot run: do the other steps, and say in the report what was not done and why.'
            'If the repository has no remote: commit on the branch, and say so in the report.'
            'If a skill named here is not installed: read it from the [shared skills]'
        )
    }

    It 'lists every integration first, and saves reports outside the repository' {
        Assert-Clause (Get-Section $script:Skill '1.') @(
            'List every integration'
            'Run the whole unit test suite.'
            'Find the test projects, how each one runs, and which tests CI runs.'
            'For each one, list its operations and the live tests that cover them.'
            'If a test fails: do step 4 for it before you go on.'
            'Create the report folder `~/test-review/<repository>/<yyyy-MM-dd-HHmm>/`, and save each report there with the commit it came from.'
        )
    }

    It 'adds unit tests for important behavior, not for a percentage' {
        Assert-Clause (Get-Section $script:Skill '2.') @(
            'Measure coverage per file, by line and by branch'
            'If it has none: add the usual one for the language'
            'Read the uncovered code, the most important first.'
            'Add a unit test for each important behavior that no test checks, as the `behavior-first-testing` skill says.'
            'not from what the code returns today, because a test copied from the output passes on a defect.'
            'Check that each new test can fail: break the code that it protects, watch the test fail, and restore the code. A test that already failed on a defect has passed this check.'
            'Do not add tests for generated code or simple pass-through code to raise the percentage.'
            'Important code is code whose failure costs the most: money, data loss, security, or the main task of the product.'
            'Commit it with the tests, so that the next review can measure the same way.'
            'Stop when the important behavior is covered.'
            'Start with the operations that delete, replace or send data.'
            'Look for defects while you read'
            'test these inputs too: a mistyped number or date, and an empty list or value. Expect no change, and an error unless the documentation says otherwise.'
            'test the commands in the test process, with a fake service, a temporary folder and no real sign-in, because a test of the inner functions does not show that the command reads its arguments correctly.'
            'test that each option it passes exists there. If the wrapper has a dry run: test that it changes nothing.'
            'If the code handles dates or times: run the suite once in a distant time zone (for example `TZ=Pacific/Auckland`), because a date that is right in one zone can be a day off in another. .NET on Windows ignores `TZ`, so use a fake `TimeProvider` there. If the code reads the clock directly: list it as not checked.'
            'List what you left uncovered, and why.'
        )
    }

    It 'runs live tests on a test account, and has an action for each other case' {
        Assert-Clause (Get-Section $script:Skill '3.') @(
            'Provider and Service Boundaries -- Live Tests Are Required'
            'If a test account or a local instance of the service is available: add a live test and run it.'
            'If only a personal or production account is available: ask the user before you use it'
            'If no account is available: add the live test, let it skip with a stated reason, and ask the user for a test account.'
            'write it as an opt-in test, as Provider and Service Boundaries says, and leave its switch off. List the operation in the report as not tested live.'
            'Run the live tests that exist.'
            'Mark each live test the way the project does.'
            'If one fails because an integration behaves differently than the test expects: do step 4 for it. If one tests no integration of the project: ask the user what it is for.'
            'If the project has no copy: read the [shared copy]'
            'use the first case that fits: - If running it is not reasonable even with a test account or a local instance, because the operation costs money, reaches other people or cannot be undone:'
            'Look for one in the project''s documentation, its secret store and its test configuration.'
            'Say which service, which permissions, and where to store the sign-in.'
            'use a category (`Category=Live`) in C#, and a separate folder with its own test command in TypeScript.'
            'If the local instance is not running: start it for the test run, and stop it afterwards.'
            'Make sure that the normal unit test command leaves the live tests out'
            'Keep the sign-in itself out of the chat.'
        )
    }

    It 'fixes the code and not the test, and asks when it cannot tell which is wrong' {
        Assert-Clause (Get-Section $script:Skill '4.') @(
            'Fix the code, not the test'
            'For each failing test, find out which side is wrong. Compare the test with the documentation, the specification and the purpose of the code.'
            'If the code is wrong: keep the failing test, because it reproduces the defect.'
            'Find the root cause'
            'If the test expects the wrong result: correct the test, and say so in the report.'
            'If you cannot tell: ask the user, and do not change either one.'
            'If the fix is large or changes the design: file an issue for it'
        )
    }

    It 'runs Stryker last, and links the file that says how' {
        $step = Get-Section $script:Skill '5.'
        Assert-Clause $step @(
            'Do this step last, so that it also judges the new tests.'
            'The pull request with steps 2 to 4 does not wait for the user''s answer to this step.'
            'Carry out the recommendations that the user picks in a new pull request.'
        )
        $step | Should -Match '\(references/mutation-testing\.md\)'
    }

    It 'reports coverage before and after, live tests, defects and gaps' {
        Assert-Clause (Get-Section $script:Skill '6.') @(
            'Coverage before and after'
            'how many live tests ran, failed and were skipped'
            'Each defect found'
            'What is still uncovered or was not run, and why.'
            'The questions for the user: missing test accounts, unclear expected results, and which recommendations of step 5 to carry out.'
        )
    }
}

Describe 'The mutation testing step' {
    It 'only analyzes' {
        Assert-Clause $script:Mutation @(
            'This step only analyzes. Leave every test, production file and committed configuration file as it is'
        )
    }

    It 'picks the tool by language, and reuses only a complete, current run with bail off' {
        Assert-Clause (Get-Section $script:Mutation '1.') @(
            'If the repository holds C#: use Stryker.NET'
            'If it holds TypeScript or JavaScript: use StrykerJS. If it holds both: run both.'
            'If it holds neither: skip this step and tell the user.'
            'bail was disabled and that the run was complete and belongs to a commit, and if no production, test or dependency file changed since that commit. Otherwise: run again.'
            'Read the current option list'
            'Look for an existing Stryker configuration in the repository, and for saved results in `~/test-review/<repository>/`. Start from those.'
            'If Stryker is missing: install it without changing a committed file.'
            'Create a folder for each production project inside the report folder of the review.'
            '`dotnet tool install dotnet-stryker --tool-path <folder>`, with a folder outside the repository.'
            '`npm install --no-save @stryker-mutator/core`'
            'With another package manager, install in a temporary copy of the repository.'
            'The built-in `command` runner cannot say which test killed a mutant, so do not use it here.'
        )
    }

    It 'leaves live tests out, and stops when the unit tests fail' {
        Assert-Clause (Get-Section $script:Mutation '1.') @(
            'Leave out the tests that call a live service, post anything or need a real account'
            'Run the remaining tests without Stryker. If one fails: stop and report it'
            '`--test-case-filter`, such as `"Category!=Live"`'
            'rejects categories for xUnit v3 and TUnit, so filter by name there'
            'TypeScript: `testFiles`'
        )
    }

    It 'sets <Name>' -ForEach @(
        @{ Name = 'bail off';                Net = '--disable-bail';                     Js = '--disableBail' }
        @{ Name = 'the JSON and HTML reports'; Net = '-r json -r html';                  Js = '--reporters json,html' }
        @{ Name = 'per-test coverage';       Net = '"coverage-analysis": "perTest"';     Js = '"coverageAnalysis": "perTest"' }
        @{ Name = 'partial runs off';        Net = 'No `since`, no `baseline`';          Js = '"incremental": false' }
        @{ Name = 'the report place';        Net = '-O <folder>';                        Js = '`jsonReporter.fileName` and `htmlReporter.fileName`, as absolute paths' }
        @{ Name = 'unrelated Jest tests on'; Net = 'Not needed';                         Js = '"jest": { "enableFindRelatedTests": false }' }
        @{ Name = 'unrelated tests on';      Net = 'Not needed';                         Js = '"vitest": { "related": false }' }
    ) {
        $rows = (Get-Section $script:Mutation '2.') -split '\r?\n' | Where-Object { $_ -like '|*' }
        @($rows | Where-Object { $_.Contains($Net) -and $_.Contains($Js) }).Count | Should -Be 1
    }

    It 'estimates from one small project, and splits a run of more than 4 hours' {
        Assert-Clause (Get-Section $script:Mutation '2.') @(
            'run one small project first. From its time per tested mutant, estimate the full run and tell the user the estimate.'
            'If the estimate is 4 hours or less: run everything. If it is more: run project by project, the most important code first.'
        )
    }

    It 'records the commit and the command, because the report does not' {
        Assert-Clause (Get-Section $script:Mutation '2.') @(
            'write the run record `run.json` in the project''s report folder: the full commit, or a note that the results match no commit, the exact command, the configuration, the tool version, the tests left out, and whether the run finished.'
            'and remove what the run left in it.'
            'its log warns when these mutants are slow, and gives their share of the time. If the share is more than half: stop the run, set `"ignoreStatic": true`, start again, estimate again, and report the static mutants as not run. Otherwise: keep `"ignoreStatic": false`.'
            'If Stryker stops on a file that it cannot process: add `!<file>` to `mutate`, run again, and report the file as not run.'
            'A nonzero exit code can mean only that the score is below the configured threshold.'
            'Check that the repository is unchanged (`git status`)'
            'If the JSON report exists and is complete: continue.'
            'Otherwise: stop this step and report the error.'
        )
    }

    It 'commits only its own changes, and changes only a copy of the configuration' {
        Assert-Clause (Get-Section $script:Mutation '2.') @(
            'The results must belong to one commit.'
            'If the working tree holds the changes of steps 2 to 4 of the skill: commit them on the feature branch first.'
            'If it holds other changes: leave them uncommitted, and note in the run record that the results match no commit.'
            'Put the options in a configuration file in the report folder, and pass its path: `-f <file>` for Stryker.NET, `stryker run <file>` for StrykerJS.'
            'a value that starts with `-` is a command-line flag. Each other value belongs in the file.'
            'If the repository has a Stryker configuration: copy it there and change the copy.'
        )
    }

    It 'defines groups A to D' {
        Assert-Clause (Get-Section $script:Mutation '3.') @(
            'A. Covers mutated code but kills nothing. It covers a tested mutant, and no `killedBy` lists it.'
            'B. Covers no mutated code. No tested mutant lists it in `coveredBy` or `killedBy`.'
            'C. Redundant. Each mutant that it kills is also killed by at least one other test.'
            'Useful. It is the only test that kills some mutant.'
            'Put each test into the first group that fits'
            'important code with mutants that have the status `Survived` or `NoCoverage`.'
            'Compute the groups with a script, not by eye.'
            'Treat the cases of one parameterized test as one test: they share the file and the name, or the file and the line.'
            'join the runs before you judge a test'
            'D. Code that needs a better test'
            'Count only mutants with the status `Killed`, `Survived` or `Timeout` as tested.'
            'An `Ignored` or `CompileError` mutant can list covering tests, but no test ran against it.'
            'Match the tests by file and name'
            'If a test can reach a production project that Stryker has not run yet: do not put it in A, B or C, because that run can still show its value. List it in the report as not judged.'
        )
    }

    It 'reads the code before it judges, and marks what Stryker cannot see' {
        Assert-Clause (Get-Section $script:Mutation '3.') @(
            'Read the code of each test in A and B before you judge it, and of each test in C before you recommend removing it'
            'If the test failed when you broke the code by hand in step 2 of the skill: recommend keep.'
            'Before you list one in D, make the same change by hand in a temporary copy of the repository and run the tests. If a test fails: leave the mutant out of D, and say in the report that Stryker misreported it. Otherwise: list it.'
            'A static mutant can be reported as `Survived` although a test catches it.'
            'The result also settles the tests that are uncertain because of that mutant.'
            'configuration, wiring, serialization, a past bug, a documented limit, or code that Stryker skipped: recommend keep'
            'If the test covers a `Timeout` mutant: mark it uncertain.'
            'such as a static constructor or a module constant: mark it uncertain.'
        )
    }

    It 'never removes two tests that are each other''s only backup' {
        Assert-Clause (Get-Section $script:Mutation '3.') @(
            'choose the removals one at a time.'
            'Recommend removing a test only if each mutant it kills is still killed by a test that stays.'
        )
    }

    It 'reports totals, the 10 clearest suspects, a full list and the gaps, then asks' {
        Assert-Clause (Get-Section $script:Mutation '4.') @(
            'tests, mutants, mutation score, and the number of tests in A, B, C and useful'
            'Show the 10 clearest suspects.'
            'For each one give the test name, the file and line, why it proves nothing, and one recommendation: delete, strengthen, merge or keep. Say when it is uncertain.'
            'Put the full list of A, B, C and D in `weak-tests.md` in the report folder, with the facts of parts 2 and 3 for every entry.'
            'Show the most important entries of D, each with its file and line and the behavior that no test checks.'
            'also hand the user the files'
            'If no user is present: return the question with the report.'
            'the commit the reports came from'
            'Say what you did not run or could not check'
            'Ask the user which recommendations to carry out, and wait for the answer.'
        )
    }
}
