#Requires -Version 7.0
<#
    Pins the rule that tells sessions which platform CI tests a suite on, and
    that the jobs it names exist and run there (issue #697).
#>
BeforeAll {
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
    $script:Rule = (Get-Content -LiteralPath (Join-Path $RepoRoot '.github/instructions/project.instructions.md') -Raw) -replace '\*\*' -replace '\s+', ' '
    $script:Workflows = (Get-ChildItem -LiteralPath (Join-Path $RepoRoot '.github/workflows') -Filter *.yml |
            ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
}

Describe 'The rule on test platforms' {
    It 'says: <_>' -ForEach @(
        'CI runs each suite on one platform only, so a green run says nothing about the other one:'
        'If a change behaves differently on the platform that its suite does not run on: run that suite there by hand, and give the platform and the counts in the PR.'
        'If you cannot reach that platform: say so in the PR, under Not covered.'
    ) { $Rule.Contains($_) | Should -BeTrue }

    It 'names the job "<job>", which runs on <runner>' -ForEach @(
        @{ job = 'Pester tests (repo root, Windows)'; runner = 'windows' }
        @{ job = 'Pester tests (.github/)'; runner = 'ubuntu' }
    ) {
        $Rule.Contains("`"$job`"") | Should -BeTrue
        $Workflows | Should -Match "(?s)name: $([regex]::Escape($job))((?!\n  \w).)*?runs-on: $runner"
    }
}
