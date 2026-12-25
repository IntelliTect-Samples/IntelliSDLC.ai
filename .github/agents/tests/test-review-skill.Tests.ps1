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
        )
    }

    It 'lists every integration first, and saves reports outside the repository' {
        Assert-Clause (Get-Section $script:Skill '1.') @(
            'List every integration'
            '`~/test-review/<repository>/<short commit>/`'
        )
    }

    It 'adds unit tests for important behavior, not for a percentage' {
        Assert-Clause (Get-Section $script:Skill '2.') @(
            'Measure coverage per file, by line and by branch'
            'not from what the code returns today, because a test copied from the output passes on a defect.'
            'Check that each new test can fail'
            'Do not add tests for generated code or simple pass-through code to raise the percentage.'
        )
    }

    It 'runs live tests on a test account, and has an action for each other case' {
        Assert-Clause (Get-Section $script:Skill '3.') @(
            'Provider and Service Boundaries -- Live Tests Are Required'
            'If a test account or a local instance of the service is available: add a live test and run it.'
            'If only a personal or production account is available: ask the user before you use it'
            'If no account is available: add the live test, let it skip with a stated reason, and ask the user for a test account.'
            'If a live test is not reasonable'
            'Keep the sign-in itself out of the chat.'
        )
    }

    It 'fixes the code and not the test, and asks when it cannot tell which is wrong' {
        Assert-Clause (Get-Section $script:Skill '4.') @(
            'Fix the code, not the test'
            'If you cannot tell whether the code or the expected result is wrong: ask the user, and do not change either one.'
        )
    }

    It 'runs Stryker last, and links the file that says how' {
        $step = Get-Section $script:Skill '5.'
        Assert-Clause $step @('Do this step last, so that it also judges the new tests.')
        $step | Should -Match '\(references/mutation-testing\.md\)'
    }

    It 'reports coverage before and after, live tests, defects and gaps' {
        Assert-Clause (Get-Section $script:Skill '6.') @(
            'Coverage before and after'
            'how many live tests ran, failed and were skipped'
            'Each defect found'
            'What is still uncovered or was not run, and why.'
            'which recommendations of step 5 to carry out'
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
            'If it holds TypeScript: use StrykerJS.'
            'If it holds neither: skip this step and tell the user.'
            'bail was disabled and that the run was complete, and if no production, test or dependency file changed since its commit.'
            'Read the current option list for the installed version'
        )
    }

    It 'leaves live tests out, and stops when the unit tests fail' {
        Assert-Clause (Get-Section $script:Mutation '1.') @(
            'Leave out the tests that call a live service, post anything or need a real account'
            'If one fails: stop and report it'
        )
    }

    It 'sets <Name>' -ForEach @(
        @{ Name = 'bail off';                Net = '--disable-bail';                     Js = '--disableBail' }
        @{ Name = 'the JSON and HTML reports'; Net = '-r json -r html';                  Js = '--reporters json,html' }
        @{ Name = 'per-test coverage';       Net = '"coverage-analysis": "perTest"';     Js = '"coverageAnalysis": "perTest"' }
        @{ Name = 'partial runs off';        Net = 'No `since`, no `baseline`';          Js = '"incremental": false' }
        @{ Name = 'unrelated tests on';      Net = 'Not needed';                         Js = '"vitest": { "related": false }' }
    ) {
        $rows = (Get-Section $script:Mutation '2.') -split '\r?\n' | Where-Object { $_ -like '|*' }
        @($rows | Where-Object { $_.Contains($Net) -and $_.Contains($Js) }).Count | Should -Be 1
    }

    It 'estimates from one small project, and splits a run of more than 4 hours' {
        Assert-Clause (Get-Section $script:Mutation '2.') @(
            'Run one small project first.'
            'If the estimate is 4 hours or less: run everything. If it is more: run project by project, the most important code first.'
        )
    }

    It 'records the commit and the command, because the report does not' {
        Assert-Clause (Get-Section $script:Mutation '2.') @(
            'write the run record `run.json` beside the report: the full commit, the exact command'
        )
    }

    It 'defines groups A to D' {
        Assert-Clause (Get-Section $script:Mutation '3.') @(
            'A. Covers mutated code but kills nothing.'
            'B. Covers no mutated code.'
            'C. Redundant. Another test also kills every mutant that it kills.'
            'D. Code that needs a better test'
            'Count only mutants with the status `Killed`, `Survived` or `Timeout` as tested.'
        )
    }

    It 'reads the code before it judges, and marks what Stryker cannot see' {
        Assert-Clause (Get-Section $script:Mutation '3.') @(
            'Read the code of each test in A and B before you judge it'
            'configuration, wiring, serialization, a past bug, or code that Stryker skipped: recommend keep'
            'If the test covers a `Timeout` mutant: mark it uncertain.'
            'such as a static constructor or a module constant: mark it uncertain.'
        )
    }

    It 'never removes two tests that are each other''s only backup' {
        Assert-Clause (Get-Section $script:Mutation '3.') @(
            'Recommend removing a test only if each mutant it kills is still killed by a test that stays.'
        )
    }

    It 'reports totals, the 10 clearest suspects, a full list and the gaps, then asks' {
        Assert-Clause (Get-Section $script:Mutation '4.') @(
            'tests, mutants, mutation score, and the number of tests in A, B, C and useful'
            'Show the 10 clearest suspects.'
            'one recommendation: delete, strengthen, merge or keep'
            'Put the full list of A, B, C and D in `weak-tests.md`'
            'the commit the reports came from'
            'Say what you did not run or could not check'
            'Ask the user which recommendations to carry out, and wait for the answer.'
        )
    }
}
