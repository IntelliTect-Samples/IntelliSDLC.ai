#Requires -Modules Pester

<#
    Behavior tests for the /codex skill's helper (issue #651).

    The real codex CLI is never run: the helper runs in a child PowerShell whose
    PATH holds a fake codex.cmd, git, PowerShell and System32 only, and whose
    home is a temp folder. A child process also keeps the timeout, which stops
    the caller's process tree, away from the Pester run. The helper is
    Windows-only, so these tests are too.
#>

BeforeDiscovery { $script:NotWindows = -not $IsWindows }

BeforeAll {
    $script:SkillDir = Join-Path $PSScriptRoot '.claude/skills/codex'
    $script:Helper = Join-Path $SkillDir 'scripts/Start-CodexDelegate.ps1'
    $script:Pwsh = (Get-Process -Id $PID).Path

    function Set-Fixture {
        $root = Join-Path ([System.IO.Path]::GetTempPath()) ('codex-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
        foreach ($dir in 'bin', 'home', 'repo/sub') {
            New-Item -ItemType Directory -Path (Join-Path $root $dir) -Force | Out-Null
        }
        Set-Content -LiteralPath (Join-Path $root 'repo/sub/file.txt') -Value 'x'
        $repo = Join-Path $root 'repo'
        git init -q $repo
        git -C $repo add -A
        git -C $repo -c user.email=t@e -c user.name=t -c commit.gpgsign=false commit -q -m init

        # The fake Codex: records its arguments and stdin, then optionally
        # waits (through ping, a child process) and exits with a chosen code.
        Set-Content -LiteralPath (Join-Path $root 'bin/codex.cmd') -Value @'
@echo off
>"%CODEX_STUB_DIR%\args.txt" echo %*
findstr "^" >"%CODEX_STUB_DIR%\stdin.txt"
if defined CODEX_STUB_SLEEP ping -n %CODEX_STUB_SLEEP% 127.0.0.1 >nul
if defined CODEX_STUB_EXIT exit /b %CODEX_STUB_EXIT%
exit /b 0
'@
        Set-Content -LiteralPath (Join-Path $root 'run.ps1') -Value @'
param([string]$Helper, [string]$Directory, [int]$TimeoutSec, [switch]$HideNode, [int]$BystanderPings)
if ($HideNode) {
    # The helper's process queries go through this, so it sees no node or codex.
    function Get-CimInstance { CimCmdlets\Get-CimInstance @args | Where-Object Name -notin 'node.exe', 'codex.exe' }
}
# Something the caller started before the run, which starts a child of its own
# while the run is going.
$bystander = $null
if ($BystanderPings) {
    $bystander = Start-Process cmd.exe -PassThru -NoNewWindow -ArgumentList '/d', '/c', "ping -n 5 127.0.0.1 >nul & ping -n $BystanderPings 127.0.0.1 >nul"
}
& $Helper -Prompt 'do nothing' -Directory $Directory -TimeoutSec $TimeoutSec
$code = $LASTEXITCODE
if ($bystander) {
    "BYSTANDER alive=$(-not $bystander.HasExited)"
    if (-not $bystander.HasExited) { $bystander.Kill($true) }
}
exit $code
'@
        return $root
    }

    function Remove-Fixture([string]$Root) {
        # Delete junctions before their targets so nothing is removed through them.
        Get-ChildItem -LiteralPath $Root -Force | Where-Object LinkType | ForEach-Object { $_.Delete() }
        Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    function Invoke-Delegate {
        param(
            [string]$Root,
            [string]$Directory,
            [int]$TimeoutSec = 60,
            [switch]$HideNode,
            [int]$BystanderPings,
            [int]$StubPings
        )
        $git = Split-Path (Get-Command git -CommandType Application | Select-Object -First 1).Source
        $path = @((Join-Path $Root 'bin'), $git, $PSHOME, (Join-Path $env:SystemRoot 'System32')) -join ';'
        $vars = @{
            PATH = $path; HOME = (Join-Path $Root 'home'); USERPROFILE = (Join-Path $Root 'home')
            CODEX_STUB_DIR = $Root; CODEX_STUB_SLEEP = $(if ($StubPings) { "$StubPings" }); CODEX_STUB_EXIT = $null
        }
        $saved = @{}
        try {
            foreach ($name in $vars.Keys) {
                $saved[$name] = [Environment]::GetEnvironmentVariable($name)
                [Environment]::SetEnvironmentVariable($name, $vars[$name])
            }
            $output = & $Pwsh -NoProfile -NonInteractive -File (Join-Path $Root 'run.ps1') -Helper $Helper `
                -Directory $Directory -TimeoutSec $TimeoutSec -HideNode:$HideNode -BystanderPings $BystanderPings 2>&1
            $code = $LASTEXITCODE
        }
        finally {
            foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        }
        $result = @{}
        foreach ($line in $output) {
            if ("$line" -match '^RESULT (\w+)=(.*)$') { $result[$Matches[1]] = $Matches[2] }
        }
        [pscustomobject]@{ ExitCode = $code; Result = $result; Text = (($output | ForEach-Object { "$_" }) -join "`n") }
    }

    function Get-PingCount([int]$Count) {
        @(Get-CimInstance Win32_Process -Filter "Name = 'PING.EXE'" | Where-Object CommandLine -Match "-n\s+$Count\s").Count
    }
}

Describe 'Start-CodexDelegate.ps1' -Skip:$NotWindows {
    BeforeEach {
        $script:root = Set-Fixture
        $script:repo = Join-Path $root 'repo'
    }
    AfterEach { Remove-Fixture $root }

    It 'runs Codex in a new worktree when no node or codex process is running' {
        $r = Invoke-Delegate -Root $root -Directory $repo -HideNode

        $r.Result['status'] | Should -Be 'ok' -Because $r.Text
        $r.Result['created_worktree'] | Should -Be 'True'
        Join-Path $root 'stdin.txt' | Should -Exist -Because 'the fake codex must be the one that ran'
        $r.Result['log'] | Should -BeLike "$(Join-Path $root 'home')*"
    }

    It 'on a timeout stops what the run started and nothing the caller started' {
        $r = Invoke-Delegate -Root $root -Directory $repo -TimeoutSec 8 -StubPings 47 -BystanderPings 53

        $r.Result['status'] | Should -Be 'timeout' -Because $r.Text
        $r.ExitCode | Should -Be 124
        Get-PingCount 47 | Should -Be 0 -Because "the run's own processes must stop"
        $r.Text | Should -Match 'BYSTANDER alive=True'
    }
}
