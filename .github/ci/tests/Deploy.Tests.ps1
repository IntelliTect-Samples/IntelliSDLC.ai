#Requires -Modules @{ ModuleName='Pester'; ModuleVersion='5.0.0' }

# Tests for Deploy.psm1 (issue #621, item 7): the module behind the Deploy
# workflow, which moves the `deployed` branch to a `main` commit once every
# required CI check has passed on it, and the change detection that lets the
# root-test jobs always report, so every `main` commit can be deployed.

BeforeAll {
    $script:ModulePath = Join-Path $PSScriptRoot '..' 'Deploy.psm1' | Resolve-Path | Select-Object -ExpandProperty Path
    Import-Module $script:ModulePath -Force

    $script:Required = Get-RequiredCheck
    $script:Sha = 'a' * 40

    function New-Run([string]$Name, [string]$Conclusion = 'success', [string]$Status = 'completed', [long]$Id = 1) {
        [pscustomobject]@{ name = $Name; status = $Status; conclusion = $Conclusion; id = $Id }
    }
    function New-GreenRuns { $Required | ForEach-Object { New-Run $_ } }
}

Describe 'Get-RequiredCheck' {
    It 'names every CI job that must pass before a deploy, by job name' {
        $Required | Should -Contain 'validate'
        $Required | Should -Contain 'Pester tests (.github/)'
        $Required | Should -Contain 'Pester tests (repo root, Windows)'
        $Required | Should -Contain 'Claude plugin validate'
    }
}

Describe 'Test-RootTestsNeeded' {
    It 'runs the root tests for <_>' -ForEach @(
        'Sync-SharedSettings.ps1', 'README.md', '.gitattributes', '.githooks/pre-commit', 'templates/x',
        '.github/ci/Deploy.psm1', '.claude-plugin/hooks/SharedSettings.psm1', '.claude/skills/wrap-up/SKILL.md',
        '.claude/settings.json', '.github/skills/x/SKILL.md', '.github/workflows/root-tests.yml',
        '.github/workflows/sync-global-rules.yml', '.github/actions/sync-global-rules/action.yml', '.claude/CLAUDE.md'
    ) {
        Test-RootTestsNeeded -ChangedPath @($_) | Should -BeTrue
    }

    It 'skips the root tests for <_>' -ForEach @('.github/agents/dev-loop.agent.md', 'docs/designs/x.md', '.github/workflows/deploy.yml', '.claude/hooks/session-start.sh') {
        Test-RootTestsNeeded -ChangedPath @($_) | Should -BeFalse
    }

    It 'lists a file moved away from the root as removed from the root' {
        $repo = Join-Path ([System.IO.Path]::GetTempPath()) ("rename-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $repo | Out-Null
        Push-Location $repo
        try {
            git init -q; git config user.email t@t; git config user.name t
            New-Item -ItemType Directory docs | Out-Null
            Set-Content Foo.ps1 ('x' * 200); git add -A; git commit -qm one
            $base = git rev-parse HEAD
            git mv Foo.ps1 docs/Foo.ps1; git commit -qm two
            Get-ChangedPath -Base $base -Head (git rev-parse HEAD) | Should -Contain 'Foo.ps1'
        }
        finally { Pop-Location; Remove-Item -Recurse -Force $repo }
    }

    It 'runs the root tests when the changed files are unknown' {
        Test-RootTestsNeeded -ChangedPath $null | Should -BeTrue
    }
}

Describe 'Get-DeployVerdict' {
    It 'is ready when every required check succeeded or was skipped' {
        $runs = @(New-GreenRuns)
        $runs[0].conclusion = 'skipped'
        (Get-DeployVerdict -CheckRun $runs).Ready | Should -BeTrue
    }

    It 'waits while a required check is still running' {
        $runs = @(New-GreenRuns)
        $runs[1].status = 'in_progress'; $runs[1].conclusion = $null
        $v = Get-DeployVerdict -CheckRun $runs
        $v.Ready | Should -BeFalse
        $v.Pending | Should -Contain $Required[1]
    }

    It 'refuses when a required check is missing' {
        $v = Get-DeployVerdict -CheckRun @(New-GreenRuns | Select-Object -Skip 1)
        $v.Ready | Should -BeFalse
        $v.Missing | Should -Contain $Required[0]
    }

    It 'refuses when a required check failed' {
        $runs = @(New-GreenRuns)
        $runs[2].conclusion = 'failure'
        $v = Get-DeployVerdict -CheckRun $runs
        $v.Ready | Should -BeFalse
        ($v.Failed -join "`n") | Should -Match ([regex]::Escape($Required[2]))
    }

    It 'judges a re-run check by its latest run' {
        $runs = @(New-GreenRuns) + @(New-Run $Required[0] 'failure' -Id 0)
        (Get-DeployVerdict -CheckRun $runs).Ready | Should -BeTrue
    }
}

Describe 'Invoke-Deploy' {
    BeforeEach {
        $script:Pushed = @()
        Mock -ModuleName Deploy Invoke-DeployGit {
            switch -Regex ($Arguments -join ' ') {
                '^fetch' { return }
                '^merge-base --is-ancestor (\S+) origin/main$' { $global:LASTEXITCODE = $script:OnMain; return }
                '^merge-base --is-ancestor (\S+) origin/deployed$' {
                    $global:LASTEXITCODE = if ($Matches[1] -eq 'origin/deployed') { 0 } else { $script:AlreadyDeployed }; return
                }
                '^merge-base --is-ancestor origin/deployed (\S+)$' { $global:LASTEXITCODE = $script:FastForward; return }
                '^push' { $script:Pushed += , ($Arguments -join ' '); $global:LASTEXITCODE = 0; return }
                default { throw "unexpected git $($Arguments -join ' ')" }
            }
        }
        Mock -ModuleName Deploy Get-CommitCheckRun { $script:Runs }
        $script:OnMain = 0; $script:AlreadyDeployed = 1; $script:FastForward = 0
        $script:Runs = @(New-GreenRuns)
    }

    It 'pushes exactly the CI-green main commit to deployed' {
        $r = Invoke-Deploy -HeadSha $Sha -Repository 'o/r'
        $r.Deployed | Should -BeTrue
        $Pushed | Should -Be @("push origin $($Sha):refs/heads/deployed")
    }

    It 'does nothing while deploys are paused' {
        $r = Invoke-Deploy -HeadSha $Sha -Repository 'o/r' -Paused 'true'
        $r.Deployed | Should -BeFalse
        $r.Reason | Should -Match 'DEPLOY_PAUSED'
        $Pushed | Should -BeNullOrEmpty
    }

    It 'does nothing for a commit that is not on main' {
        $script:OnMain = 1
        (Invoke-Deploy -HeadSha $Sha -Repository 'o/r').Deployed | Should -BeFalse
        $Pushed | Should -BeNullOrEmpty
    }

    It 'leaves the push to a later run while another required check is pending' {
        $script:Runs[0].status = 'queued'; $script:Runs[0].conclusion = $null
        $r = Invoke-Deploy -HeadSha $Sha -Repository 'o/r'
        $r.Deployed | Should -BeFalse
        $r.Reason | Should -Match ([regex]::Escape($Required[0]))
        $Pushed | Should -BeNullOrEmpty
    }

    It 'fails loudly when a required check failed' {
        $script:Runs[0].conclusion = 'failure'
        { Invoke-Deploy -HeadSha $Sha -Repository 'o/r' } | Should -Throw '*failed*'
        $Pushed | Should -BeNullOrEmpty
    }

    It 'does nothing when deployed already contains the commit (an older run finishing late)' {
        $script:AlreadyDeployed = 0
        (Invoke-Deploy -HeadSha $Sha -Repository 'o/r').Deployed | Should -BeFalse
        $Pushed | Should -BeNullOrEmpty
    }

    It 'fails loudly instead of force-pushing when deployed is not behind the commit' {
        $script:FastForward = 1
        { Invoke-Deploy -HeadSha $Sha -Repository 'o/r' } | Should -Throw '*fast-forward*'
        $Pushed | Should -BeNullOrEmpty
    }

    It 'rejects a head SHA that is not a full commit id' {
        { Invoke-Deploy -HeadSha 'main' -Repository 'o/r' } | Should -Throw
        $Pushed | Should -BeNullOrEmpty
    }
}

Describe 'Workflows' {
    BeforeAll {
        $script:Workflows = Join-Path $PSScriptRoot '..' '..' 'workflows' | Resolve-Path | Select-Object -ExpandProperty Path
        $script:RootTests = Get-Content -Raw (Join-Path $Workflows 'root-tests.yml')
        $script:DeployYml = Get-Content -Raw (Join-Path $Workflows 'deploy.yml')
        # The `on:` block: from `on:` to the next top-level key.
        function Get-OnBlock([string]$Text) { [regex]::Match($Text, '(?ms)^on:\s*$.*?(?=^\S)').Value }
    }

    It 'root tests filter by path at the job level, so every commit reports every required check' {
        Get-OnBlock $RootTests | Should -Not -Match 'paths'
        $RootTests | Should -Match 'Test-RootTestsNeeded'
        foreach ($job in 'Pester tests \(repo root, Windows\)', 'Claude plugin validate') { $RootTests | Should -Match "name: $job" }
        ([regex]::Matches($RootTests, "needs\.changes\.outputs\.root == 'true'")).Count | Should -Be 2
    }

    It 'root tests run, not skip, when change detection itself fails' {
        ([regex]::Matches($RootTests, "always\(\) && \(needs\.changes\.result != 'success' \|\|")).Count | Should -Be 2
    }

    It 'root tests on a push compare against deployed, so a skipped job never hides an undeployed change' {
        $RootTests | Should -Match 'origin/deployed'
    }

    It 'deploy runs after each CI workflow that reports a required check' {
        $on = Get-OnBlock $DeployYml
        $on | Should -Match 'workflow_run'
        foreach ($file in 'validate-instructions.yml', 'root-tests.yml') {
            $name = [regex]::Match((Get-Content -Raw (Join-Path $Workflows $file)), '(?m)^name:\s*"?([^"\r\n]+)"?').Groups[1].Value
            $on | Should -Match ([regex]::Escape("`"$name`""))
        }
    }

    It 'deploy acts only on a successful push run on main, one run at a time, with full history' {
        $DeployYml | Should -Match "workflow_run\.event == 'push'"
        $DeployYml | Should -Match "workflow_run\.conclusion == 'success'"
        $DeployYml | Should -Match 'concurrency:'
        $DeployYml | Should -Match 'group: deploy-\$\{\{ github\.event\.workflow_run\.head_sha \}\}'
        $DeployYml | Should -Match 'fetch-depth: 0'
        $DeployYml | Should -Match 'Invoke-Deploy'
        $DeployYml | Should -Match 'vars\.DEPLOY_PAUSED'
    }

    It 'deploy pushes with the built-in token, so that it needs no secret' {
        $DeployYml | Should -Not -Match 'secrets\.'
        [regex]::Match($DeployYml, '(?ms)^permissions:\s*$.*?(?=^\S)').Value | Should -Match '(?m)^  contents: write\s*$'
    }

    It 'the merging agent waits for the workflow, and pushes by hand only when it did not deploy' {
        $rule = Get-Content -Raw (Join-Path $PSScriptRoot '..' '..' '..' '.claude' 'CLAUDE.md')
        $rule | Should -Match '4\. Wait until the Deploy workflow \(`\.github/workflows/deploy\.yml`\) has moved\s+`deployed` to the commit'
        $rule | Should -Match 'If `deployed` contains the commit: go to step 5'
        $rule | Should -Match '10 minutes after the last required check finished:\s+push exactly that commit as a fast-forward'
        $rule | Should -Match 'Report what the Deploy runs\s+said, or that none started'
        $rule | Should -Match 'whether the workflow or you\s+moved it'
    }
}
