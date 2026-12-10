#Requires -Modules Pester

<#
    Behavior tests for the machine updater (issue #642):

      Update-IntelliSDLC.ps1                     the updater a scheduled task runs
      .claude-plugin/hooks/MachineUpdate.psm1    clone, plugin, task, stamp, version check
      .claude-plugin/hooks/Show-RulesVersion.ps1 the SessionStart hook

    Every test works in a temporary folder with a local git remote and a fake
    claude CLI. Nothing here reads or writes the real user settings, the real
    scheduled tasks, or GitHub.
#>

BeforeAll {
    $script:ModulePath = Join-Path $PSScriptRoot '.claude-plugin/hooks/MachineUpdate.psm1'
    Import-Module $ModulePath -Force

    function New-TestDir {
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("mu-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        return $dir
    }

    function Invoke-TestGit([string[]]$Arguments) {
        $output = & git @Arguments 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' '): $output" }
        $output
    }

    # A bare remote with a `deployed` branch, and a work clone that pushes to it.
    function New-TestRemote([string]$Dir) {
        $remote = Join-Path $Dir 'remote.git'
        $work = Join-Path $Dir 'work'
        Invoke-TestGit @('init', '--quiet', '--bare', $remote) | Out-Null
        Invoke-TestGit @('init', '--quiet', $work) | Out-Null
        Invoke-TestGit @('-C', $work, 'config', 'user.email', 'test@example.com') | Out-Null
        Invoke-TestGit @('-C', $work, 'config', 'user.name', 'test') | Out-Null
        Invoke-TestGit @('-C', $work, 'remote', 'add', 'origin', $remote) | Out-Null
        [pscustomobject]@{ Remote = $remote; Work = $work }
    }

    function Push-Deployed($Repo, [string]$Text) {
        Set-Content -LiteralPath (Join-Path $Repo.Work 'file.txt') -Value $Text
        Invoke-TestGit @('-C', $Repo.Work, 'add', '.') | Out-Null
        Invoke-TestGit @('-C', $Repo.Work, 'commit', '--quiet', '-m', $Text) | Out-Null
        Invoke-TestGit @('-C', $Repo.Work, 'push', '--quiet', 'origin', 'HEAD:deployed') | Out-Null
        ((Invoke-TestGit @('-C', $Repo.Work, 'rev-parse', 'HEAD')) | Select-Object -Last 1).Trim()
    }

    # A fake claude CLI: logs its working folder and arguments, exits $ExitCode.
    function New-FakeClaude([string]$Dir, [int]$ExitCode = 0) {
        $log = Join-Path $Dir 'claude-calls.log'
        $path = Join-Path $Dir 'fake-claude.ps1'
        Set-Content -LiteralPath $path -Value @"
Add-Content -LiteralPath '$log' -Value "`$((Get-Location).Path)|`$(`$args -join ' ')"
exit $ExitCode
"@
        [pscustomobject]@{ Path = $path; Log = $log }
    }

    function Set-InstalledPlugins([string]$ConfigDir, [object[]]$Installs) {
        $dir = Join-Path $ConfigDir 'plugins'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        @{ version = 2; plugins = @{ 'intellisdlc@intellisdlc-ai' = $Installs } } | ConvertTo-Json -Depth 6 |
            Set-Content -LiteralPath (Join-Path $dir 'installed_plugins.json')
    }

    function New-TestPaths([string]$Dir) {
        Get-MachineUpdatePaths -HomeDir (Join-Path $Dir 'home') -LocalAppData (Join-Path $Dir 'appdata') -ClaudeConfigDir ''
    }

    function Get-UtcStamp([datetime]$When) { $When.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
}

Describe 'Get-MachineUpdatePaths' {
    It 'keeps the clone under LOCALAPPDATA and the stamp in the Claude configuration folder' {
        $dir = New-TestDir
        $p = New-TestPaths $dir
        $p.CloneDir | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $dir 'appdata/IntelliSDLC.ai')))
        $p.StampPath | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $dir 'home/.claude/intellisdlc-stamp.json')))
    }

    It 'uses ~/.local/share for the clone and CLAUDE_CONFIG_DIR for the stamp when they apply' {
        $dir = New-TestDir
        $p = Get-MachineUpdatePaths -HomeDir $dir -LocalAppData '' -ClaudeConfigDir (Join-Path $dir 'cfg')
        $p.CloneDir | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $dir '.local/share/IntelliSDLC.ai')))
        $p.StampPath | Should -Be ([System.IO.Path]::GetFullPath((Join-Path $dir 'cfg/intellisdlc-stamp.json')))
    }
}

Describe 'Sync-DeployedClone' {
    It 'clones the deployed branch when the clone is missing' {
        $dir = New-TestDir
        $repo = New-TestRemote $dir
        $first = Push-Deployed $repo 'one'
        $clone = Join-Path $dir 'clone'

        Sync-DeployedClone -CloneDir $clone -RemoteUrl $repo.Remote | Should -Be $first
        Get-Content -LiteralPath (Join-Path $clone 'file.txt') | Should -Be 'one'
    }

    It 'moves to the new deployed commit and discards local changes in the clone' {
        $dir = New-TestDir
        $repo = New-TestRemote $dir
        Push-Deployed $repo 'one' | Out-Null
        $clone = Join-Path $dir 'clone'
        Sync-DeployedClone -CloneDir $clone -RemoteUrl $repo.Remote | Out-Null
        $second = Push-Deployed $repo 'two'
        Set-Content -LiteralPath (Join-Path $clone 'file.txt') -Value 'edited by hand'
        Set-Content -LiteralPath (Join-Path $clone 'stray.txt') -Value 'stray'

        Sync-DeployedClone -CloneDir $clone -RemoteUrl $repo.Remote | Should -Be $second
        Get-Content -LiteralPath (Join-Path $clone 'file.txt') | Should -Be 'two'
        Test-Path -LiteralPath (Join-Path $clone 'stray.txt') | Should -BeFalse
    }

    It 'throws, naming git, when the remote cannot be reached' {
        $dir = New-TestDir
        { Sync-DeployedClone -CloneDir (Join-Path $dir 'clone') -RemoteUrl (Join-Path $dir 'missing.git') } | Should -Throw '*git clone*'
    }
}

Describe 'Find-ClaudeCli' {
    BeforeEach { $script:SavedPath = $env:PATH }
    AfterEach { $env:PATH = $script:SavedPath }

    It 'finds the native installer copy in ~/.local/bin when claude is not on PATH' {
        $dir = New-TestDir
        $env:PATH = (New-TestDir)
        $bin = Join-Path $dir '.local/bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $name = if ($IsWindows) { 'claude.exe' } else { 'claude' }
        Set-Content -LiteralPath (Join-Path $bin $name) -Value ''

        Find-ClaudeCli -HomeDir $dir -LocalAppData '' | Should -Be (Join-Path $bin $name)
    }

    It 'finds the winget link when claude is not on PATH or in ~/.local/bin' {
        $dir = New-TestDir
        $env:PATH = (New-TestDir)
        $links = Join-Path $dir 'appdata/Microsoft/WinGet/Links'
        New-Item -ItemType Directory -Path $links -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $links 'claude.exe') -Value ''

        Find-ClaudeCli -HomeDir $dir -LocalAppData (Join-Path $dir 'appdata') | Should -Be (Join-Path $links 'claude.exe')
    }

    It 'returns nothing when no claude CLI exists' {
        $dir = New-TestDir
        $env:PATH = (New-TestDir)
        Find-ClaudeCli -HomeDir $dir -LocalAppData '' | Should -BeNullOrEmpty
    }
}

Describe 'Update-PluginInstalls' {
    It 'updates the marketplace, the user install, and each project install in its own folder' {
        $dir = New-TestDir
        $config = Join-Path $dir '.claude'
        $project = Join-Path $dir 'project'
        New-Item -ItemType Directory -Path $project -Force | Out-Null
        Set-InstalledPlugins $config @(
            @{ scope = 'user'; version = 'aaaaaaaaaaaa' },
            @{ scope = 'project'; projectPath = $project; version = 'bbbbbbbbbbbb' }
        )
        $fake = New-FakeClaude $dir

        $results = @(Update-PluginInstalls -Claude $fake.Path -ConfigDir $config)

        $results.Status | Should -Not -Contain 'Failed'
        $calls = @(Get-Content -LiteralPath $fake.Log)
        ($calls | Where-Object { $_ -like '*|plugin marketplace update intellisdlc-ai' }).Count | Should -Be 1
        ($calls | Where-Object { $_ -like '*|plugin update intellisdlc@intellisdlc-ai' }).Count | Should -Be 1
        $projectCall = @($calls | Where-Object { $_ -like '*|plugin update intellisdlc@intellisdlc-ai --scope project' })
        $projectCall.Count | Should -Be 1
        ($projectCall[0] -split '\|')[0] | Should -Be (Resolve-Path $project).Path
    }

    It 'skips a project install whose folder is gone, such as a removed worktree' {
        $dir = New-TestDir
        $config = Join-Path $dir '.claude'
        Set-InstalledPlugins $config @(@{ scope = 'project'; projectPath = (Join-Path $dir 'gone'); version = 'bbbbbbbbbbbb' })
        $fake = New-FakeClaude $dir

        $results = @(Update-PluginInstalls -Claude $fake.Path -ConfigDir $config)

        ($results | Where-Object Action -Like '*gone*').Status | Should -Be 'Skipped'
        @(Get-Content -LiteralPath $fake.Log) | Where-Object { $_ -like '*--scope project' } | Should -BeNullOrEmpty
    }

    It 'reports a failed CLI call as Failed' {
        $dir = New-TestDir
        $fake = New-FakeClaude $dir -ExitCode 3

        $results = @(Update-PluginInstalls -Claude $fake.Path -ConfigDir (Join-Path $dir '.claude'))

        $results.Status | Should -Contain 'Failed'
    }
}

Describe 'New-UpdateTaskXml' {
    It 'runs the updater without a window or a prompt, at logon and every 4 hours, one at a time' {
        $xml = [xml](New-UpdateTaskXml -PwshPath 'C:\pwsh\pwsh.exe' -ScriptPath 'C:\Data\IntelliSDLC.ai\Update-IntelliSDLC.ps1' -UserId 'HOST\user')

        $xml.Task.Actions.Exec.Command | Should -Be 'C:\pwsh\pwsh.exe'
        $xml.Task.Actions.Exec.Arguments | Should -Match '-NonInteractive'
        $xml.Task.Actions.Exec.Arguments | Should -Match '-WindowStyle Hidden'
        $xml.Task.Actions.Exec.Arguments | Should -Match ([regex]::Escape('-File "C:\Data\IntelliSDLC.ai\Update-IntelliSDLC.ps1"'))
        $xml.Task.Triggers.LogonTrigger.UserId | Should -Be 'HOST\user'
        $xml.Task.Triggers.TimeTrigger.Repetition.Interval | Should -Be 'PT4H'
        $xml.Task.Settings.MultipleInstancesPolicy | Should -Be 'IgnoreNew'
        $xml.Task.Settings.StartWhenAvailable | Should -Be 'true'
        $xml.Task.Principals.Principal.RunLevel | Should -Be 'LeastPrivilege'
    }

    It 'escapes a path with XML characters' {
        $xml = [xml](New-UpdateTaskXml -PwshPath 'C:\pwsh.exe' -ScriptPath 'C:\A&B\Update-IntelliSDLC.ps1' -UserId 'HOST\user')
        $xml.Task.Actions.Exec.Arguments | Should -Match ([regex]::Escape('C:\A&B\Update-IntelliSDLC.ps1'))
    }
}

Describe 'Invoke-UpdateStep and Write-UpdateStamp' {
    It 'records a failed step and keeps going, and the stamp marks the run as not ok' {
        $dir = New-TestDir
        $paths = New-TestPaths $dir
        $steps = @(
            (Invoke-UpdateStep 'first' { throw 'boom' }),
            (Invoke-UpdateStep 'second' { 'fine' })
        )

        $steps[0].Status | Should -Be 'Failed'
        $steps[0].Detail | Should -Be 'boom'
        $steps[1].Status | Should -Be 'OK'

        Write-UpdateStamp -Paths $paths -Commit ('a' * 40) -Steps $steps | Out-Null
        $stamp = Get-Content -LiteralPath $paths.StampPath -Raw | ConvertFrom-Json
        $stamp.commit | Should -Be ('a' * 40)
        $stamp.ok | Should -BeFalse
        @($stamp.steps).Count | Should -Be 2
        Get-Content -LiteralPath $paths.LogPath -Raw | Should -Match 'first: Failed -- boom'
    }

    It 'treats a step whose result reports Failed as failed' {
        $step = Invoke-UpdateStep 'plugin' { [pscustomobject]@{ Action = 'x'; Status = 'Failed'; Detail = 'exit 3' } }
        $step.Status | Should -Be 'Failed'
    }

    It 'treats a step that reports Skipped as skipped' {
        $step = Invoke-UpdateStep 'task' { [pscustomobject]@{ Status = 'Skipped'; Detail = 'not Windows' } }
        $step.Status | Should -Be 'Skipped'
    }
}

Describe 'Get-LoadedRulesCommit' {
    It 'reads the commit from the plugin cache folder name' {
        Get-LoadedRulesCommit -PluginRoot (Join-Path (New-TestDir) '174b5b2ff543') | Should -Be '174b5b2ff543'
    }

    It 'reads HEAD when the plugin runs from a clone' {
        $dir = New-TestDir
        $repo = New-TestRemote $dir
        $head = Push-Deployed $repo 'one'
        Get-LoadedRulesCommit -PluginRoot $repo.Work | Should -Be $head
    }
}

Describe 'Get-DeployedCommit' {
    It 'uses a cache younger than an hour without asking GitHub' {
        $dir = New-TestDir
        $cache = Join-Path $dir 'deployed.json'
        $now = (Get-Date).ToUniversalTime()
        @{ commit = ('c' * 40); checked = (Get-UtcStamp $now.AddMinutes(-10)) } | ConvertTo-Json | Set-Content -LiteralPath $cache
        Mock -ModuleName MachineUpdate Invoke-LsRemote { throw 'should not be called' }

        Get-DeployedCommit -CachePath $cache -Now $now | Should -Be ('c' * 40)
    }

    It 'asks GitHub when the cache is older than an hour, and caches the answer' {
        $dir = New-TestDir
        $cache = Join-Path $dir 'deployed.json'
        $now = (Get-Date).ToUniversalTime()
        @{ commit = ('c' * 40); checked = (Get-UtcStamp $now.AddHours(-2)) } | ConvertTo-Json | Set-Content -LiteralPath $cache
        Mock -ModuleName MachineUpdate Invoke-LsRemote { 'd' * 40 }

        Get-DeployedCommit -CachePath $cache -Now $now | Should -Be ('d' * 40)
        (Get-Content -LiteralPath $cache -Raw | ConvertFrom-Json).commit | Should -Be ('d' * 40)
    }
}

Describe 'Get-RulesVersionReport' {
    BeforeAll {
        $script:Now = (Get-Date).ToUniversalTime()
        $script:FreshStamp = @{ updated = (Get-UtcStamp $Now.AddHours(-1)); ok = $true; steps = @() }
    }

    It 'prints one line and starts nothing when the session has the deployed rules' {
        $deployed = '174b5b2ff543d4ae0d75b54b59c360a6c024dc6b'
        $report = Get-RulesVersionReport -Loaded '174b5b2ff543' -Deployed $deployed -Stamp $FreshStamp -Now $Now -StartUpdate { throw 'should not start' }
        $report | Should -Be 'IntelliSDLC.ai rules: 174b5b2ff543 (deployed: 174b5b2ff543).'
    }

    It 'says the session is behind and starts the updater when deployed has moved on' {
        $script:Started = $false
        $report = Get-RulesVersionReport -Loaded '4a102bb20de4' -Deployed ('1' * 40) -Stamp $FreshStamp -Now $Now -StartUpdate { $script:Started = $true; 'started the scheduled task' }
        $Started | Should -BeTrue
        $report | Should -Match 'different commit than the deployed one'
        $report | Should -Match 'started the scheduled task'
    }

    It 'starts the updater when its last run is more than a day old' {
        $old = @{ updated = (Get-UtcStamp $Now.AddHours(-30)); ok = $true; steps = @() }
        $report = Get-RulesVersionReport -Loaded ('1' * 12) -Deployed ('1' * 40) -Stamp $old -Now $Now -StartUpdate { 'started the scheduled task' }
        $report | Should -Match 'last ran'
        $report | Should -Match 'started the scheduled task'
    }

    It 'names the failed step when the last run failed' {
        $failed = @{ updated = (Get-UtcStamp $Now.AddHours(-1)); ok = $false; steps = @(@{ step = 'plugin'; status = 'Failed' }) }
        $report = Get-RulesVersionReport -Loaded ('1' * 12) -Deployed ('1' * 40) -Stamp $failed -Now $Now -StartUpdate { 'started the scheduled task' }
        $report | Should -Match 'last run failed: plugin'
    }

    It 'tells the user how to install the updater when there is no stamp and no updater' {
        $report = Get-RulesVersionReport -Loaded ('1' * 12) -Deployed ('1' * 40) -Stamp $null -Now $Now -StartUpdate { $null }
        $report | Should -Match 'never run'
        $report | Should -Match 'Update-IntelliSDLC\.ps1'
    }

    It 'shows unknown, and does not call the session behind, when GitHub cannot be reached' {
        $report = Get-RulesVersionReport -Loaded ('1' * 12) -Deployed '' -Stamp $FreshStamp -Now $Now -StartUpdate { throw 'should not start' }
        $report | Should -Be "IntelliSDLC.ai rules: $('1' * 12) (deployed: unknown)."
    }
}

Describe 'Show-RulesVersion.ps1 (SessionStart hook)' {
    It 'is registered in the plugin hooks after the global rules' {
        $hooks = Get-Content -Raw (Join-Path $PSScriptRoot '.claude-plugin/hooks.json') | ConvertFrom-Json
        $commands = @($hooks.hooks.SessionStart.hooks.command)
        $commands[0] | Should -Match 'GLOBAL-INSTRUCTIONS'
        @($commands | Where-Object { $_ -match 'Show-RulesVersion\.ps1' }).Count | Should -Be 1
    }

    It 'prints the rules line and exits 0 on a machine with no updater' {
        $dir = New-TestDir
        $saved = @{ HOME = $env:HOME; USERPROFILE = $env:USERPROFILE; LOCALAPPDATA = $env:LOCALAPPDATA; CLAUDE_CONFIG_DIR = $env:CLAUDE_CONFIG_DIR }
        try {
            $env:HOME = $dir; $env:USERPROFILE = $dir; $env:LOCALAPPDATA = (Join-Path $dir 'appdata'); $env:CLAUDE_CONFIG_DIR = $null
            # A fresh cache keeps the hook off the network.
            New-Item -ItemType Directory -Path (Join-Path $dir '.claude') -Force | Out-Null
            @{ commit = ('e' * 40); checked = (Get-UtcStamp (Get-Date)) } | ConvertTo-Json |
                Set-Content -LiteralPath (Join-Path $dir '.claude/intellisdlc-deployed.json')
            $output = & pwsh -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot '.claude-plugin/hooks/Show-RulesVersion.ps1')
            $LASTEXITCODE | Should -Be 0
            ($output -join "`n") | Should -Match 'IntelliSDLC\.ai rules: .+ \(deployed: eeeeeeeeeeee\)'
            ($output -join "`n") | Should -Match 'not installed'
        }
        finally { foreach ($k in $saved.Keys) { Set-Item -Path "env:$k" -Value $saved[$k] } }
    }
}
