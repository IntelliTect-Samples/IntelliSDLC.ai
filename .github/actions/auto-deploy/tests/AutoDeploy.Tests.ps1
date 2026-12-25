#Requires -Version 7.4

<#
    Tests of the automatic deployment (issue #702). The server's half runs
    against real local git repositories; only GitHub's API is a stand-in.
    Run with: Invoke-Pester -Path ./.github/actions/auto-deploy
#>

BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot) 'AutoDeploy.psm1') -Force

    function Invoke-TestGit {
        $output = git -c user.name=test -c user.email=test@example.invalid @args 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git $args failed: $output" }
        return "$output".Trim()
    }
}

Describe 'Publish-GreenCommit' {
    BeforeEach {
        $script:Old = 'a' * 40
        $script:New = 'b' * 40
        # GitHub's git data API, as far as the function uses it.
        $global:Hub = @{ Marked = $null; Head = $null; Status = 'ahead'; Writes = [Collections.Generic.List[object]]::new() }
        function global:gh {
            $body = @($input) -join ''
            $path, $method = $args[1], $args[3]
            $global:LASTEXITCODE = 0
            if ($method -ne 'GET') { $global:Hub.Writes.Add(@{ Method = $method; Path = $path; Body = $body | ConvertFrom-Json }) }
            switch -Regex ("$method $path") {
                '^GET .*/git/ref/heads/ci-green-main$' {
                    if ($global:Hub.Head) { return "{`"object`":{`"sha`":`"$($global:Hub.Head)`"}}" }
                    $global:LASTEXITCODE = 1
                    return 'gh: Not Found (HTTP 404)'
                }
                '^GET .*/contents/' {
                    $content = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($global:Hub.Marked)`n"))
                    return "{`"content`":`"$content\n`"}"
                }
                '^GET .*/compare/' { return "{`"status`":`"$($global:Hub.Status)`"}" }
                default { return '{"sha":"cccc"}' }
            }
        }
    }
    AfterEach {
        Remove-Item function:global:gh
        Remove-Variable Hub -Scope Global
    }

    It 'makes the branch the first time, with nothing but the commit id in it' {
        Publish-GreenCommit -Repository me/app -Commit $New | Should -Be "Marked $New as green."

        $Hub.Writes.Path | Should -Be @('repos/me/app/git/trees', 'repos/me/app/git/commits', 'repos/me/app/git/refs')
        $Hub.Writes[0].Body.tree | Should -HaveCount 1
        $Hub.Writes[0].Body.tree[0].path | Should -Be 'commit'
        $Hub.Writes[0].Body.tree[0].content | Should -Be "$New`n"
        $Hub.Writes[0].Body.PSObject.Properties.Name | Should -Not -Contain 'base_tree'
        $Hub.Writes[1].Body.parents | Should -BeNullOrEmpty
        $Hub.Writes[2].Body.ref | Should -Be 'refs/heads/ci-green-main'
    }

    It 'moves the mark forward without force' {
        $Hub.Head = 'd' * 40; $Hub.Marked = $Old
        Publish-GreenCommit -Repository me/app -Commit $New | Out-Null

        $Hub.Writes[1].Body.parents | Should -Be @('d' * 40)
        $Hub.Writes[2].Method | Should -Be 'PATCH'
        $Hub.Writes[2].Body.force | Should -BeFalse
    }

    It 'does not move the mark for a commit that is <_>' -ForEach 'behind', 'identical' {
        $Hub.Head = 'd' * 40; $Hub.Marked = $Old; $Hub.Status = $_
        Publish-GreenCommit -Repository me/app -Commit $New | Should -BeLike 'Nothing to mark*'
        $Hub.Writes | Should -BeNullOrEmpty
    }

    It 'fails for a commit that does not follow the marked one' {
        $Hub.Head = 'd' * 40; $Hub.Marked = $Old; $Hub.Status = 'diverged'
        { Publish-GreenCommit -Repository me/app -Commit $New } | Should -Throw '*does not follow*'
        $Hub.Writes | Should -BeNullOrEmpty
    }

    It 'looks again when another run moved the mark meanwhile' {
        $Hub.Head = 'd' * 40; $Hub.Marked = $Old
        $answer = ${function:global:gh}
        $Hub.Answer = $answer
        function global:gh {
            if ($args[3] -eq 'PATCH' -and $global:Hub.Head -eq 'd' * 40) {
                $null = @($input)
                # The other run marked a newer commit.
                $global:Hub.Head = 'e' * 40; $global:Hub.Status = 'behind'
                $global:LASTEXITCODE = 1
                return 'gh: Update is not a fast forward (HTTP 422)'
            }
            $input | & $global:Hub.Answer @args
        }
        Mock Start-Sleep -ModuleName AutoDeploy
        Publish-GreenCommit -Repository me/app -Commit $New | Should -BeLike 'Nothing to mark*'
    }

    It 'fails when GitHub refuses the write' {
        function global:gh { $null = @($input); $global:LASTEXITCODE = 1; 'gh: Resource not accessible by integration (HTTP 403)' }
        { Publish-GreenCommit -Repository me/app -Commit $New } | Should -Throw '*HTTP 403*'
    }
}

Describe 'Update-AutoDeployProject' {
    BeforeEach {
        $script:Work = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:Origin = Join-Path $Work 'origin'
        $script:Root = Join-Path $Work 'root'
        $script:Log = Join-Path $Work 'log'
        $script:Exit = Join-Path $Work 'exit'
        New-Item -ItemType Directory -Path $Origin, $Root | Out-Null
        Invoke-TestGit init -q -b main $Origin
        $script:Project = @{ name = 'app'; url = $Origin; script = 'deploy.sh' }
        $script:Start = [DateTimeOffset]'2026-01-01T00:00:00Z'

        # Notes the commit it runs in and the live commit it is given, then exits as the test wants.
        function Add-Commit([string]$Text) {
            Set-Content -LiteralPath (Join-Path $Origin 'text') -Value $Text
            $file = Join-Path $Origin 'deploy.sh'
            Set-Content -LiteralPath $file -Value "#!/bin/bash`necho `"`$(git rev-parse HEAD) [`$1] `$(cat text)`" >> '$Log'`ntouch leftover`necho the reason`nexit `$(cat '$Exit')"
            chmod +x $file
            Invoke-TestGit -C $Origin add -A | Out-Null
            Invoke-TestGit -C $Origin commit -q -m $Text | Out-Null
            Invoke-TestGit -C $Origin rev-parse HEAD
        }
        function Set-Mark([string]$Commit) {
            $blob = $Commit | git -C $Origin hash-object -w --stdin
            $tree = "100644 blob $blob`tcommit" | git -C $Origin mktree
            $mark = Invoke-TestGit -C $Origin commit-tree $tree -m mark
            Invoke-TestGit -C $Origin update-ref refs/heads/ci-green-main $mark | Out-Null
        }
        function Set-Exit([int]$Code) { Set-Content -LiteralPath $Exit -Value $Code }
        function Get-Run { @(if (Test-Path $Log) { Get-Content $Log }) }
        function Step([int]$Minutes = 0) { Update-AutoDeployProject -Root $Root -Project $Project -Now $Start.AddMinutes($Minutes) 6>$null }
        Set-Exit 0
        Mock Send-AutoDeployNotice -ModuleName AutoDeploy
        $script:First = Add-Commit one
    }

    It 'does nothing while no commit is marked' {
        Step | Should -Be 'Current'
        Get-Run | Should -BeNullOrEmpty
    }

    It 'deploys the marked commit once, not the newer one on main' {
        Set-Mark $First
        Add-Commit two | Out-Null
        Step | Should -Be 'Deployed'
        Step 5 | Should -Be 'Current'
        Get-Run | Should -Be @("$First [] one")
    }

    It 'gives the script the commit that was live, in a clean checkout' {
        Set-Mark $First
        Step | Out-Null
        $second = Add-Commit two
        Set-Mark $second
        Step 5 | Should -Be 'Deployed'
        Get-Run | Should -Be @("$First [] one", "$second [$First] two")
        Set-Content (Join-Path $Origin 'deploy.sh') "#!/bin/bash`ntest ! -e leftover"
        Invoke-TestGit -C $Origin commit -qam three | Out-Null
        Set-Mark (Invoke-TestGit -C $Origin rev-parse HEAD)
        Step 10 | Should -Be 'Deployed'
    }

    It 'does not go back to an older marked commit' {
        $second = Add-Commit two
        Set-Mark $second
        Step | Out-Null
        Set-Mark $First
        Step 5 | Should -Be 'Current'
        Get-Run | Should -HaveCount 1
    }

    It 'never runs a marked commit that is not on main' {
        Invoke-TestGit -C $Origin checkout -q -b other
        $stray = Add-Commit stray
        Invoke-TestGit -C $Origin checkout -q main
        Set-Mark $stray
        Step | Should -Be 'NotNow'
        Get-Run | Should -BeNullOrEmpty
    }

    It 'never runs a mark that is not a commit id' {
        Set-Mark 'main; touch /tmp/x'
        Step | Should -Be 'NotNow'
        Get-Run | Should -BeNullOrEmpty
    }

    It 'runs a failed commit once, tells it once, and keeps the live commit' {
        Set-Mark $First
        Step | Out-Null
        $second = Add-Commit two
        Set-Mark $second
        Set-Exit 1
        Step 5 | Should -Be 'Failed'
        Step 10 | Should -Be 'Current'
        Should -Invoke Send-AutoDeployNotice -ModuleName AutoDeploy -Times 1 -Exactly -ParameterFilter { $Message -like '*the reason' }

        $third = Add-Commit three
        Set-Mark $third
        Set-Exit 0
        Step 15 | Should -Be 'Deployed'
        Get-Run | Should -Be @("$First [] one", "$second [$First] two", "$third [$First] three")
    }

    It 'counts an error in a PowerShell script as a failure' {
        Set-Content (Join-Path $Origin 'deploy.ps1') 'param($Live) throw "broken"'
        Invoke-TestGit -C $Origin add -A | Out-Null
        Invoke-TestGit -C $Origin commit -qm ps | Out-Null
        Set-Mark (Invoke-TestGit -C $Origin rev-parse HEAD)
        $Project.script = 'deploy.ps1'
        Step | Should -Be 'Failed'
    }

    It 'tries again after "not now", with a growing pause, and tells it once after 3 hours' {
        Set-Mark $First
        Set-Exit 75
        Step 0 | Should -Be 'NotNow'
        Step 5 | Should -Be 'NotNow'
        Step 9 | Should -Be 'Waiting'
        Step 10 | Should -Be 'NotNow'
        Step 19 | Should -Be 'Waiting'
        Step 20 | Should -Be 'NotNow'
        Should -Invoke Send-AutoDeployNotice -ModuleName AutoDeploy -Times 0 -Exactly
        Step 180 | Should -Be 'NotNow'
        Step 240 | Should -Be 'NotNow'
        Should -Invoke Send-AutoDeployNotice -ModuleName AutoDeploy -Times 1 -Exactly
        Step 264 | Should -Be 'Waiting'
        Step 265 | Should -Be 'NotNow'
        Step 295 | Should -Be 'NotNow'
        # 30 minutes is the longest pause.
        Step 324 | Should -Be 'Waiting'
        Set-Exit 0
        Step 325 | Should -Be 'Deployed'
        (Get-Content (Join-Path $Root 'projects/app/state.json') | ConvertFrom-Json).tries | Should -Be 0
    }

    It 'tries again after a run that was cut off, and tells it after 3 hours' {
        # Stops the job itself, as a restart of the server does.
        Set-Content (Join-Path $Origin 'deploy.sh') "#!/bin/bash`nkill -9 `$(cat '$Work/pid')"
        Invoke-TestGit -C $Origin commit -qam kill | Out-Null
        Set-Mark (Invoke-TestGit -C $Origin rev-parse HEAD)
        $module = Join-Path (Split-Path $PSScriptRoot) 'AutoDeploy.psm1'
        $run = {
            param($Minutes)
            pwsh -NoProfile -NonInteractive -Command "`$PID > '$Work/pid'; Import-Module '$module'; Update-AutoDeployProject -Root '$Root' -Project @{ name = 'app'; url = '$Origin'; script = 'deploy.sh' } -Now ([DateTimeOffset]'2026-01-01T00:00:00Z').AddMinutes($Minutes)" 2>&1
        }
        & $run 0 | Out-Null
        $LASTEXITCODE | Should -Not -Be 0
        # A lock that git left behind, too.
        New-Item (Join-Path $Root 'projects/app/repo/.git/index.lock') | Out-Null
        & $run 5 | Out-Null
        (Get-Content (Join-Path $Root 'projects/app/state.json') | ConvertFrom-Json).tries | Should -Be 2
        "$(& $run 180)" | Should -BeLike '*NOTICE: app could not be deployed for 3 hours*did not finish*'
    }

    It 'stops a script that runs too long, and tries again' {
        InModuleScope AutoDeploy { $script:ScriptLimit = '1s' }
        try {
            Set-Content (Join-Path $Origin 'deploy.sh') "#!/bin/bash`nsleep 60"
            Invoke-TestGit -C $Origin commit -qam sleep | Out-Null
            Set-Mark (Invoke-TestGit -C $Origin rev-parse HEAD)
            Step | Should -Be 'NotNow'
        }
        finally { InModuleScope AutoDeploy { $script:ScriptLimit = '1h' } }
    }

    It 'follows the project to a new address' {
        Rename-Item $Origin 'moved'
        $Project.url = Join-Path $Work 'moved'
        $script:Origin = $Project.url
        Set-Mark $First
        Step | Should -Be 'Deployed'
        Rename-Item $Origin 'again'
        $Project.url = Join-Path $Work 'again'
        Step 5 | Should -Be 'Current'
    }

    It 'tries again when the repository cannot be reached' {
        Set-Mark $First
        Rename-Item $Origin 'gone'
        Step | Should -Be 'NotNow'
        Rename-Item (Join-Path $Work 'gone') 'origin'
        Step 5 | Should -Be 'Deployed'
    }
}

Describe 'Invoke-AutoDeploy' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $Root | Out-Null
        ConvertTo-Json @(@{ name = 'one'; url = 'x'; script = 's' }, @{ name = 'two'; url = 'y'; script = 't' }) |
            Set-Content (Join-Path $Root 'projects.json')
        Mock Update-AutoDeployProject -ModuleName AutoDeploy { if ($Project.name -eq 'one') { throw 'trouble' } }
    }

    It 'gives every project its turn, also after trouble in one' {
        Invoke-AutoDeploy -Root $Root 6>$null
        Should -Invoke Update-AutoDeployProject -ModuleName AutoDeploy -Times 1 -Exactly -ParameterFilter { $Project.name -eq 'two' }
    }

    It 'does nothing while another run is in progress' {
        $held = [IO.File]::Open((Join-Path $Root 'lock'), 'OpenOrCreate', 'ReadWrite', 'None')
        try { Invoke-AutoDeploy -Root $Root 6>$null }
        finally { $held.Dispose() }
        Should -Invoke Update-AutoDeployProject -ModuleName AutoDeploy -Times 0 -Exactly
    }
}

# The installer is for Linux only; systemd and GitHub are stand-ins, ssh-keygen is real.
Describe 'Install-AutoDeploy.ps1' -Skip:(-not $IsLinux) {
    BeforeEach {
        $script:FakeHome = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $FakeHome | Out-Null
        $installer = Join-Path (Split-Path $PSScriptRoot) 'Install-AutoDeploy.ps1'
        $script:Runner = Join-Path $FakeHome 'run.ps1'
        Set-Content -LiteralPath $Runner -Value @"
param([string]`$Name, [string]`$Linger = 'yes')
`$ErrorActionPreference = 'Stop'
function global:loginctl { `$global:LASTEXITCODE = 0; `$Linger }
function global:systemctl { `$global:LASTEXITCODE = 0; Add-Content -LiteralPath '$FakeHome/systemctl' -Value "`$args" }
function global:Invoke-RestMethod { [pscustomobject]@{ ssh_keys = @('ssh-ed25519 AAAA') } }
& '$installer' -Name `$Name -Url "git@github.com:me/`$Name.git" -Script deploy.sh
"@
        function Install([string]$Name, [string]$Linger = 'yes') {
            $before = $env:HOME
            try { $env:HOME = $FakeHome; pwsh -NoProfile -NonInteractive -File $Runner $Name $Linger 2>&1 }
            finally { $env:HOME = $before }
        }
        $script:Root = Join-Path $FakeHome 'auto-deploy'
    }

    It 'installs a project and prints its public key' {
        $output = Install app
        $LASTEXITCODE | Should -Be 0 -Because "$output"
        $output[-1] | Should -Be (Get-Content (Join-Path $Root 'projects/app/key.pub'))
        Get-Content (Join-Path $Root 'known_hosts') | Should -Be 'github.com ssh-ed25519 AAAA'
        Join-Path $Root 'AutoDeploy.psm1' | Should -Exist
        Get-Content (Join-Path $FakeHome 'systemctl') | Should -Contain '--user enable --quiet auto-deploy.timer'
        Get-Content (Join-Path $FakeHome '.config/systemd/user/auto-deploy.service') -Raw | Should -Match 'ExecStart=/\S+ -NoProfile -NonInteractive'
    }

    It 'keeps the other projects and the keys when it runs again' {
        Install one | Out-Null
        $key = Get-Content (Join-Path $Root 'projects/one/key.pub')
        Install two | Out-Null
        Install one | Out-Null
        (Get-Content (Join-Path $Root 'projects.json') -Raw | ConvertFrom-Json).name | Should -Be @('two', 'one')
        Get-Content (Join-Path $Root 'projects/one/key.pub') | Should -Be $key
    }

    It 'changes nothing for an account whose timers stop at logout' {
        "$(Install app no)" | Should -BeLike '*enable-linger*'
        $LASTEXITCODE | Should -Not -Be 0
        $Root | Should -Not -Exist
    }
}
