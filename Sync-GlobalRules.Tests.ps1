#Requires -Modules Pester

<#
    Behavior tests for Sync-GlobalRules.ps1 and the reusable Sync Global Rules
    workflow (issue #638): the global rules reach a Claude project's cloud
    thread through .claude/rules/intellisdlc-global.md in each repository.
#>

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot 'Sync-GlobalRules.ps1'
    $script:Workflow = Join-Path $PSScriptRoot '.github/workflows/sync-global-rules.yml'
    $script:Action = Join-Path $PSScriptRoot '.github/actions/sync-global-rules/action.yml'
    $script:Rules = Join-Path $PSScriptRoot 'GLOBAL-INSTRUCTIONS.md'
    $script:RelativeTarget = '.claude/rules/intellisdlc-global.md'
}

Describe 'Sync-GlobalRules.ps1' {
    BeforeEach {
        $script:Repo = Join-Path ([System.IO.Path]::GetTempPath()) ("sync-rules-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $Repo | Out-Null
        $script:Target = Join-Path $Repo $RelativeTarget
    }
    AfterEach { Remove-Item -Recurse -Force $Repo -ErrorAction SilentlyContinue }

    It 'creates the rules file in a repository that has no .claude folder' {
        $r = & $Script -RepoRoot $Repo
        $r.Status | Should -Be 'Created'
        $Target | Should -Exist
    }

    It 'writes the global rules unchanged after a generated-file header' {
        & $Script -RepoRoot $Repo | Out-Null
        $written = [System.IO.File]::ReadAllText($Target)
        $written | Should -Match '^<!--\n  GENERATED FILE -- do not edit\.'
        $expected = ((Get-Content -Raw $Rules) -replace "`r`n", "`n").TrimEnd("`n") + "`n"
        $written.EndsWith($expected, [System.StringComparison]::Ordinal) | Should -BeTrue
        $written | Should -Not -Match "`r"
    }

    It 'reports Unchanged and leaves the file alone when it is current' {
        & $Script -RepoRoot $Repo | Out-Null
        $before = (Get-Item $Target).LastWriteTimeUtc
        Start-Sleep -Milliseconds 50
        (& $Script -RepoRoot $Repo).Status | Should -Be 'Unchanged'
        (Get-Item $Target).LastWriteTimeUtc | Should -Be $before
    }

    It 'overwrites a local edit and reports Updated' {
        & $Script -RepoRoot $Repo | Out-Null
        Add-Content -Path $Target -Value 'a local edit'
        (& $Script -RepoRoot $Repo).Status | Should -Be 'Updated'
        [System.IO.File]::ReadAllText($Target) | Should -Not -Match 'a local edit'
    }

    It 'writes nothing else in the repository' {
        & $Script -RepoRoot $Repo | Out-Null
        @(Get-ChildItem -Recurse -File $Repo).Count | Should -Be 1
    }

    It 'writes into a relative -RepoRoot from the current PowerShell location' {
        Push-Location $Repo
        try {
            New-Item -ItemType Directory -Path 'inner' | Out-Null
            (& $Script -RepoRoot 'inner').Status | Should -Be 'Created'
        }
        finally { Pop-Location }
        Join-Path $Repo "inner/$RelativeTarget" | Should -Exist
    }

    It 'throws when the source rules file is missing' {
        { & $Script -RepoRoot $Repo -Source (Join-Path $Repo 'missing.md') } | Should -Throw '*not found*'
    }

    It 'runs to completion with no input available' {
        '' | pwsh -NoProfile -NonInteractive -File $Script -RepoRoot $Repo
        $LASTEXITCODE | Should -Be 0
        $Target | Should -Exist
    }
}

Describe 'Sync Global Rules workflow' {
    BeforeAll { $script:Yaml = Get-Content -Raw $Workflow }

    It 'is callable from another repository' {
        $Yaml | Should -Match '(?m)^on:\s*\n\s+workflow_call:'
    }

    It 'runs the action from the deployed branch, the commit every plugin follows' {
        $Yaml | Should -Match '(?m)^\s+uses: IntelliTect-Samples/IntelliSDLC\.ai/\.github/actions/sync-global-rules@deployed\s*$'
    }

    It 'asks for no permissions, so an older caller still starts (issue #691)' {
        $Yaml | Should -Not -Match '(?m)^\s*permissions:'
    }
}

Describe 'Sync Global Rules action' {
    BeforeAll { $script:Yaml = Get-Content -Raw $Action }

    It 'is a composite action, so it runs on the runner the caller chose (issue #681)' {
        $Yaml | Should -Match '(?m)^runs:\s*\n\s+using: composite\s*$'
    }

    It 'finds Sync-GlobalRules.ps1 from the folder of the action' {
        $Yaml -match 'ACTION_PATH ''([^'']+)''' | Should -BeTrue
        (Resolve-Path (Join-Path (Split-Path $Action) $Matches[1])).Path | Should -Be (Resolve-Path $Script).Path
    }

    It 'publishes the file through the script that waits for CI (issue #691)' {
        $Yaml | Should -Match "Join-Path \`$env:ACTION_PATH 'Publish-GlobalRules\.ps1'"
        Join-Path (Split-Path $Action) 'Publish-GlobalRules.ps1' | Should -Exist
    }

    It 'pushes nothing itself' {
        $Yaml | Should -Not -Match 'git push'
    }
}

Describe 'Cloud-session wiring in this repository' {
    It 'imports the global rules from .claude/CLAUDE.md' {
        Get-Content -Raw (Join-Path $PSScriptRoot '.claude/CLAUDE.md') | Should -Match '(?m)^@\.\./GLOBAL-INSTRUCTIONS\.md\s*$'
    }

    It 'documents the caller workflow, pinned to the deployed branch' {
        Get-Content -Raw (Join-Path $PSScriptRoot 'README.md') |
            Should -Match ([regex]::Escape('uses: IntelliTect-Samples/IntelliSDLC.ai/.github/workflows/sync-global-rules.yml@deployed'))
    }

    It 'documents the second daily run and the permissions that both callers need (issues #691, #694, #700)' {
        $readme = Get-Content -Raw (Join-Path $PSScriptRoot 'README.md')
        [regex]::Matches($readme, '(?m)^\s+actions: write').Count | Should -Be 2
        [regex]::Matches($readme, '(?m)^\s+statuses: write').Count | Should -Be 2   # issue #700
        # The first run starts CI and the second one lands the update. GitHub
        # starts no workflow_run for a CI run that a workflow's token started.
        $readme | Should -Match "(?m)^    - cron: '17 9,10 \* \* \*'"
        $readme | Should -Not -Match '(?m)^  workflow_run:'
    }

    It 'documents the caller that falls back to a self-hosted runner' {
        $readme = Get-Content -Raw (Join-Path $PSScriptRoot 'README.md')
        $readme | Should -Match ([regex]::Escape('uses: IntelliTect-Samples/IntelliSDLC.ai/.github/actions/sync-global-rules@deployed'))
        $readme | Should -Match "(?m)^    runs-on: \S+ needs\.hosted-runner-probe\.outputs\.hosted == 'true' && 'ubuntu-latest' \|\| fromJSON"
        $readme | Should -Match '(?m)^    needs: hosted-runner-probe$'
        $readme | Should -Match '(?m)^    continue-on-error: true$'
    }
}
