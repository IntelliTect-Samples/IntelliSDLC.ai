#Requires -Modules Pester

<#
    Behavior tests for Publish-GlobalRules.ps1 (issue #691): a synced rules
    file reaches the default branch only on a commit that CI passed on. git is
    real, against a local bare repository. GitHub's API is a stand-in.
#>

BeforeAll {
    $script:Script = Join-Path $PSScriptRoot '.github/actions/sync-global-rules/Publish-GlobalRules.ps1'
    $script:File = '.claude/rules/intellisdlc-global.md'
    $script:Branch = 'chore/sync-global-rules'

    function script:Invoke-TestGit {
        $out = git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false @args 2>&1 | ForEach-Object { "$_" }
        if ($LASTEXITCODE -ne 0) { throw "git $args failed: $out" }
    }
    function script:Get-Tip([string]$Name) { (git -C $Remote rev-parse --verify --quiet "refs/heads/$Name") }

    # A PowerShell function wins over a program on the path, so the script under
    # test calls this. $GitHub holds the state that a test sets.
    function global:gh {
        $line = $args -join ' '
        $global:SyncTestGitHub.Calls.Add($line)
        $answer = & $global:SyncTestGitHub.Answer $line
        $global:LASTEXITCODE = $answer.Exit
        Write-Error 'a notice from gh' -ErrorAction Continue
        $answer.Text
    }

    <# GitHub as the script sees it: the CI run on the commit, and the pull requests. #>
    function script:Set-GitHub {
        param($Run, [string]$CiGreen = 'success', [int]$RunsError, [int]$DispatchError, [string]$MergeMethod = 'rebase', [int]$PullError, $OpenPull, [string]$JobName = 'ci-green', $Required, [int]$StatusError)
        # Script blocks, because a closure does not see functions of this file.
        $answer = { param($data) @{ Exit = 0; Text = ($data | ConvertTo-Json -Depth 5 -Compress) } }
        $failure = { param($status) @{ Exit = 1; Text = "gh: refused (HTTP $status)" } }
        $global:SyncTestGitHub = @{ Calls = [System.Collections.Generic.List[string]]::new() }
        $global:SyncTestGitHub.Answer = {
            param($line)
            if ($line -match '/runs\?') { if ($RunsError) { & $failure $RunsError } else { & $answer @{ workflow_runs = @($Run | Where-Object { $_ }) } } }
            elseif ($line -match '/jobs\?') { & $answer @{ jobs = @(@{ name = 'test'; conclusion = 'success' }, @{ name = $JobName; conclusion = $CiGreen }) } }
            elseif ($line -match '/rules/branches/main') { @{ Exit = 0; Text = (ConvertTo-Json -Depth 6 -Compress @(@{ type = 'deletion' }, @{ type = 'required_status_checks'; parameters = @{ required_status_checks = @($Required | Where-Object { $_ }) } })) } }
            elseif ($line -match '/statuses/') { if ($StatusError) { & $failure $StatusError } else { & $answer @{ state = 'success' } } }
            elseif ($line -match '/dispatches') { if ($DispatchError) { & $failure $DispatchError } else { @{ Exit = 0; Text = '' } } }
            elseif ($line -match '/merge ') { if ($line -match "merge_method=$MergeMethod ") { & $answer @{ merged = $true } } else { & $failure 405 } }
            elseif ($line -match 'pulls\?') { @{ Exit = 0; Text = (ConvertTo-Json -Compress @($OpenPull | Where-Object { $_ })) } }
            elseif ($PullError) { & $failure $PullError }
            else { & $answer @{ number = 7; html_url = 'https://example.com/pull/7' } }
        }.GetNewClosure()
    }
    $script:Green = @{ id = 1; status = 'completed'; html_url = 'https://example.com/run/1' }

    function script:Invoke-Publish {
        # A new checkout for each run, as on a runner.
        $checkout = Join-Path $Root ([guid]::NewGuid().ToString('N'))
        $url = 'file:///' + ($Remote -replace '\\', '/').TrimStart('/')   # a plain path ignores --depth
        Invoke-TestGit clone -q --depth 1 --branch main $url $checkout
        $path = Join-Path $checkout $File
        New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
        [IO.File]::WriteAllText($path, $Rules)
        & $Script -RepoRoot $checkout -Repository 'o/r' -DefaultBranch main 6>$null
    }
    function script:Add-CommitToMain {
        [IO.File]::WriteAllText((Join-Path $Seed 'other.txt'), [guid]::NewGuid())
        Invoke-TestGit -C $Seed add -A
        Invoke-TestGit -C $Seed commit -q -m other
        Invoke-TestGit -C $Seed push -q origin main
    }
}

AfterAll {
    # The other suites in this process must see the real gh, or none.
    Remove-Item function:gh
    Remove-Variable SyncTestGitHub, SyncTestHook -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Publish-GlobalRules.ps1' {
    BeforeEach {
        $script:Root = Join-Path ([IO.Path]::GetTempPath()) ('publish-rules-' + [guid]::NewGuid().ToString('N'))
        $script:Remote = Join-Path $Root 'remote.git'
        $script:Seed = Join-Path $Root 'seed'
        New-Item -ItemType Directory $Root | Out-Null
        Invoke-TestGit init -q --bare -b main $Remote
        Invoke-TestGit clone -q $Remote $Seed
        Invoke-TestGit -C $Seed checkout -q -B main
        Add-CommitToMain
        $script:Before = Get-Tip main
        $script:Rules = "new rules`n"
    }
    AfterEach { Remove-Item -Recurse -Force $Root -ErrorAction SilentlyContinue }

    It 'pushes the update to its own branch and starts CI, and leaves the default branch alone' {
        Set-GitHub
        $r = Invoke-Publish
        $r.Status | Should -Be 'CiStarted'
        Get-Tip main | Should -Be $Before
        Get-Tip $Branch | Should -Be $r.Commit
        git -C $Remote diff --name-only main $Branch | Should -Be $File
        ($SyncTestGitHub.Calls -match '/workflows/ci\.yml/dispatches -f ref=chore/sync-global-rules').Count | Should -Be 1
    }

    It 'fast-forwards the default branch to the commit that CI passed on, and removes the branch' {
        Set-GitHub
        $tested = (Invoke-Publish).Commit
        Set-GitHub -Run $Green -Required @{ context = 'ci-green' }
        $r = Invoke-Publish
        $r.Status | Should -Be 'Landed'
        ($SyncTestGitHub.Calls -match '/statuses/').Count | Should -Be 0   # only after a refused push
        Get-Tip main | Should -Be $tested
        Get-Tip $Branch | Should -BeNullOrEmpty
        $SyncTestGitHub.Calls[0] | Should -Match "head_sha=$tested&event=workflow_dispatch"
    }

    It 'reports Current, and calls nothing, when the default branch has the rules' {
        Set-GitHub
        Invoke-Publish | Out-Null
        Set-GitHub -Run $Green
        Invoke-Publish | Out-Null
        Set-GitHub
        (Invoke-Publish).Status | Should -Be 'Current'
        $SyncTestGitHub.Calls.Count | Should -Be 0
    }

    # GitHub's pwsh step ends with `exit $LASTEXITCODE`, so an expected failure of
    # git or gh must not leave its exit code behind.
    It 'leaves exit code 0 when the rules are current and there is no branch to remove' {
        Set-GitHub
        Invoke-Publish | Out-Null
        Set-GitHub -Run $Green
        Invoke-Publish | Out-Null
        (Invoke-Publish).Status | Should -Be 'Current'
        $LASTEXITCODE | Should -Be 0
    }

    It 'leaves exit code 0 when the repository has no CI' {
        Set-GitHub -RunsError 404
        (Invoke-Publish).Status | Should -Be 'NoCi'
        $LASTEXITCODE | Should -Be 0
    }

    It 'removes a leftover branch when the default branch has the rules' {
        Set-GitHub
        Invoke-Publish | Out-Null
        Set-GitHub -Run $Green
        Invoke-Publish | Out-Null
        Invoke-TestGit -C $Seed push -q origin "main:$Branch"
        Invoke-Publish | Out-Null
        Get-Tip $Branch | Should -BeNullOrEmpty
    }

    It 'keeps the update on its branch, and starts no other run, when ci.yml has no ci-green job' {
        Set-GitHub
        Invoke-Publish | Out-Null
        Set-GitHub -Run $Green -JobName 'build'
        (Invoke-Publish).Status | Should -Be 'NoCi'
        Get-Tip main | Should -Be $Before
        ($SyncTestGitHub.Calls -match 'dispatches').Count | Should -Be 0
    }

    It 'does nothing more while CI is <State>' -ForEach @{ State = 'queued' }, @{ State = 'in_progress' } {
        Set-GitHub
        Invoke-Publish | Out-Null
        Set-GitHub -Run @{ id = 1; status = $State; html_url = 'u' }
        (Invoke-Publish).Status | Should -Be 'CiRunning'
        Get-Tip main | Should -Be $Before
        ($SyncTestGitHub.Calls -match 'dispatches').Count | Should -Be 0
    }

    It 'starts CI again, fails, and leaves the default branch alone, when ci-green ended as <Conclusion>' -ForEach @(
        @{ Conclusion = 'failure' }, @{ Conclusion = 'skipped' }, @{ Conclusion = 'cancelled' }
    ) {
        Set-GitHub
        Invoke-Publish | Out-Null
        Set-GitHub -Run $Green -CiGreen $Conclusion
        # Red in every such run: nobody else hears about a CI run that a workflow started.
        { Invoke-Publish } | Should -Throw '*ci-green did not pass*started CI again*'
        Get-Tip main | Should -Be $Before
        ($SyncTestGitHub.Calls -match 'dispatches').Count | Should -Be 1
    }

    It 'tests a new commit when the default branch moved after the CI run, <Case>' -ForEach @(
        @{ Case = 'with another file'; Empty = $false }, @{ Case = 'with the same files'; Empty = $true }
    ) {
        Set-GitHub
        $old = (Invoke-Publish).Commit
        if ($Empty) {
            Invoke-TestGit -C $Seed commit -q --allow-empty -m empty
            Invoke-TestGit -C $Seed push -q origin main
        }
        else { Add-CommitToMain }
        $moved = Get-Tip main
        Set-GitHub
        $r = Invoke-Publish
        $r.Commit | Should -Not -Be $old
        git -C $Remote rev-parse "$Branch^" | Should -Be $moved
        Get-Tip main | Should -Be $moved
    }

    It 'replaces a sync branch that holds any other change' {
        Set-GitHub
        Invoke-Publish | Out-Null
        Invoke-TestGit -C $Seed checkout -q -B extra
        New-Item -ItemType Directory -Force (Split-Path (Join-Path $Seed $File)) | Out-Null
        [IO.File]::WriteAllText((Join-Path $Seed $File), $Rules)
        [IO.File]::WriteAllText((Join-Path $Seed 'planted.txt'), 'x')
        Invoke-TestGit -C $Seed add -A
        Invoke-TestGit -C $Seed commit -q -m extra
        Invoke-TestGit -C $Seed push -q -f origin "extra:$Branch"
        Set-GitHub
        Invoke-Publish | Out-Null
        git -C $Remote diff --name-only main $Branch | Should -Be $File
    }

    It 'keeps the update on its branch, without failing, when <Case>' -ForEach @(
        @{ Case = 'the repository has no ci.yml'; State = @{ RunsError = 404 } }
        @{ Case = 'the caller may not read the runs'; State = @{ RunsError = 403 } }
        @{ Case = 'the caller may not start CI'; State = @{ DispatchError = 403 } }
        @{ Case = 'ci.yml has no workflow_dispatch trigger'; State = @{ DispatchError = 422 } }
    ) {
        Set-GitHub @State
        $r = Invoke-Publish
        $r.Status | Should -Be 'NoCi'
        Get-Tip main | Should -Be $Before
        Get-Tip $Branch | Should -Be $r.Commit
    }

    Context 'when the default branch refuses the push' {
        BeforeEach {
            Set-GitHub
            $script:Tested = (Invoke-Publish).Commit
            $hook = Join-Path $Remote 'hooks/update'
            [IO.File]::WriteAllText($hook, "#!/bin/sh`n[ `"`$1`" != refs/heads/main ]`n")
            if (-not $IsWindows) { chmod +x $hook }
        }

        It 'merges the tested commit through a pull request, with the method the repository allows' {
            Set-GitHub -Run $Green -MergeMethod 'squash'
            (Invoke-Publish).Status | Should -Be 'Merged'
            $SyncTestGitHub.Calls[-1] | Should -Be "api -X PUT repos/o/r/pulls/7/merge -f merge_method=squash -f sha=$Tested"
        }

        It 'uses the pull request that is already open' {
            Set-GitHub -Run $Green -OpenPull @{ number = 9; html_url = 'u' }
            (Invoke-Publish).Status | Should -Be 'Merged'
            ($SyncTestGitHub.Calls -match 'pulls/9/merge').Count | Should -Be 1
            ($SyncTestGitHub.Calls -match 'title=').Count | Should -Be 0
        }

        It 'fails when GitHub accepts no merge method' {
            Set-GitHub -Run $Green -MergeMethod 'none'
            { Invoke-Publish } | Should -Throw '*GitHub refused to merge*rebase:*squash:*merge:*'
        }

        # GitHub does not count a job of a workflow_dispatch run for a required
        # check, but it counts a commit status (issue #700).
        It 'lands the tested commit when the default branch requires ci-green' {
            # This branch refuses the push until the commit has the status.
            $flag = (Join-Path $Remote 'has-status') -replace '\\', '/'
            [IO.File]::WriteAllText((Join-Path $Remote 'hooks/update'), "#!/bin/sh`n[ `"`$1`" != refs/heads/main ] || [ -e '$flag' ]`n")
            Set-GitHub -Run $Green -Required @{ context = 'ci-green'; integration_id = 15368 }
            $inner = $SyncTestGitHub.Answer
            $global:SyncTestGitHub.Answer = { param($line) if ($line -match '/statuses/') { New-Item $flag | Out-Null }; & $inner $line }.GetNewClosure()
            (Invoke-Publish).Status | Should -Be 'Landed'
            Get-Tip main | Should -Be $Tested
            $SyncTestGitHub.Calls -match '/statuses/' |
                Should -Match "^api -X POST repos/o/r/statuses/$Tested -f state=success -f context=ci-green -f target_url=https://example\.com/run/1 "
            ($SyncTestGitHub.Calls -match 'pulls').Count | Should -Be 0
        }

        It 'reports only a required check whose job passed in that run, before it uses a pull request' {
            Set-GitHub -Run $Green -Required @{ context = 'test' }, @{ context = 'license/cla' }
            (Invoke-Publish).Status | Should -Be 'Merged'
            $statuses = @($SyncTestGitHub.Calls -match '/statuses/')
            $statuses.Count | Should -Be 1
            $statuses[0] | Should -Match 'context=test '
        }

        It 'does not report a check that another app must set' {
            Set-GitHub -Run $Green -Required @{ context = 'test'; integration_id = 99 }
            Invoke-Publish | Out-Null
            ($SyncTestGitHub.Calls -match '/statuses/').Count | Should -Be 0
        }

        It 'does not report a required check when one of its jobs did not pass' {
            Set-GitHub -Run $Green -Required @{ context = 'test' }
            $inner = $SyncTestGitHub.Answer
            $global:SyncTestGitHub.Answer = {
                param($line)
                if ($line -match '/jobs\?') {
                    $jobs = @{ name = 'ci-green'; conclusion = 'success' }, @{ name = 'test'; conclusion = 'success' }, @{ name = 'test'; conclusion = 'skipped' }
                    @{ Exit = 0; Text = (@{ jobs = $jobs } | ConvertTo-Json -Depth 5 -Compress) }
                }
                else { & $inner $line }
            }.GetNewClosure()
            Invoke-Publish | Out-Null
            ($SyncTestGitHub.Calls -match '/statuses/').Count | Should -Be 0
        }

        It 'reports nothing when ci-green did not pass' {
            Set-GitHub -Run $Green -CiGreen 'failure' -Required @{ context = 'test' }
            { Invoke-Publish } | Should -Throw '*ci-green did not pass*'
            ($SyncTestGitHub.Calls -match '/statuses/').Count | Should -Be 0
        }

        It 'fails and names the permission when the caller may not report a check' {
            Set-GitHub -Run $Green -Required @{ context = 'ci-green' } -StatusError 403
            { Invoke-Publish } | Should -Throw '*statuses: write*'
            Get-Tip main | Should -Be $Before
            Get-Tip $Branch | Should -Be $Tested
        }

        It 'merges nothing when the default branch moved during the run' {
            Remove-Item (Join-Path $Remote 'hooks/update')
            Set-GitHub -Run $Green -Required @{ context = 'ci-green' }
            # The move happens while the script asks for the jobs, after its checkout.
            $inner = $SyncTestGitHub.Answer
            $move = { Add-CommitToMain }
            $global:SyncTestGitHub.Answer = { param($line) if ($line -match '/jobs\?') { & $move }; & $inner $line }.GetNewClosure()
            (Invoke-Publish).Status | Should -Be 'Outdated'
            ($SyncTestGitHub.Calls -match 'pulls|/statuses/').Count | Should -Be 0
            git -C $Remote cat-file -e "main:$File" 2>$null
            $LASTEXITCODE | Should -Not -Be 0
        }

        It 'merges nothing when the default branch moved while the pull request was opened' {
            $hook = Join-Path $Remote 'hooks/update'
            $global:SyncTestHook = $hook
            Set-GitHub -Run $Green
            $inner = $SyncTestGitHub.Answer
            $move = { Remove-Item $SyncTestHook; Add-CommitToMain }
            $global:SyncTestGitHub.Answer = { param($line) if ($line -match 'title=') { & $move }; & $inner $line }.GetNewClosure()
            (Invoke-Publish).Status | Should -Be 'Outdated'
            ($SyncTestGitHub.Calls -match '/merge ').Count | Should -Be 0
        }

        It 'fails and names the setting when Actions may not open a pull request' {
            Set-GitHub -Run $Green -PullError 403
            { Invoke-Publish } | Should -Throw '*Allow GitHub Actions to create and approve pull requests*'
            Get-Tip $Branch | Should -Be $Tested
        }
    }

    It 'commits without the identity, signing and hooks of the runner account' {
        Set-GitHub
        $r = Invoke-Publish
        git -C $Remote log -1 --format='%an <%ae>|%cn' $r.Commit |
            Should -Be 'github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>|github-actions[bot]'
        $text = Get-Content -Raw $Script
        $text | Should -Match 'commit\.gpgsign=false'
        $text | Should -Match 'core\.hooksPath=/dev/null'
    }
}
