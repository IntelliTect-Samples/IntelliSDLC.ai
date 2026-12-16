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
        git -C $repo -c core.autocrlf=false add -A
        git -C $repo -c user.email=t@e -c user.name=t -c commit.gpgsign=false commit -q -m init

        # The fake Codex: records its arguments and stdin, then optionally
        # waits (through ping, a child process) and exits with a chosen code.
        Set-Content -LiteralPath (Join-Path $root 'bin/codex.cmd') -Value @'
@echo off
>"%CODEX_STUB_DIR%\args.txt" echo %*
findstr "^" >"%CODEX_STUB_DIR%\stdin.txt"
if defined CODEX_STUB_TAG ping -n 90 -w %CODEX_STUB_TAG% 127.0.0.1 >nul
if defined CODEX_STUB_EXIT exit /b %CODEX_STUB_EXIT%
exit /b 0
'@
        Set-Content -LiteralPath (Join-Path $root 'run.ps1') -Value @'
param([string]$Helper, [string]$Directory, [int]$TimeoutSec, [switch]$HideNode, [int]$BystanderPings, [switch]$OemConsole)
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
# The console is shared with the test run, so put its code page back.
$encoding = [Console]::OutputEncoding
try {
    if ($OemConsole) { [Console]::OutputEncoding = [Text.Encoding]::GetEncoding(437) }
    & $Helper -Prompt 'do nothing' -Directory $Directory -TimeoutSec $TimeoutSec
    $code = $LASTEXITCODE
}
finally { [Console]::OutputEncoding = $encoding }
if ($bystander) {
    $later = @(CimCmdlets\Get-CimInstance Win32_Process -Filter "ParentProcessId = $($bystander.Id) AND Name = 'PING.EXE'")
    "BYSTANDER alive=$(-not $bystander.HasExited) children=$($later.Count)"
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
            [int]$StubTag,
            [switch]$OemConsole
        )
        $git = Split-Path (Get-Command git -CommandType Application | Select-Object -First 1).Source
        $path = @((Join-Path $Root 'bin'), $git, $PSHOME, (Join-Path $env:SystemRoot 'System32')) -join ';'
        $vars = @{
            PATH = $path; HOME = (Join-Path $Root 'home'); USERPROFILE = (Join-Path $Root 'home')
            CODEX_STUB_DIR = $Root; CODEX_STUB_TAG = $(if ($StubTag) { "$StubTag" }); CODEX_STUB_EXIT = $null
        }
        $saved = @{}
        try {
            foreach ($name in $vars.Keys) {
                $saved[$name] = [Environment]::GetEnvironmentVariable($name)
                [Environment]::SetEnvironmentVariable($name, $vars[$name])
            }
            $output = & $Pwsh -NoProfile -NonInteractive -File (Join-Path $Root 'run.ps1') -Helper $Helper `
                -Directory $Directory -TimeoutSec $TimeoutSec -HideNode:$HideNode -BystanderPings $BystanderPings -OemConsole:$OemConsole 2>&1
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

    # The fake Codex tags its ping with a -w value of its own, so a second test
    # run at the same time is not counted.
    function Get-PingCount([int]$Tag) {
        @(Get-CimInstance Win32_Process -Filter "Name = 'PING.EXE'" | Where-Object CommandLine -Match "-w\s+$Tag\s").Count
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
        $tag = Get-Random -Minimum 10000 -Maximum 60000
        $r = Invoke-Delegate -Root $root -Directory $repo -TimeoutSec 8 -StubTag $tag -BystanderPings 120

        $r.Result['status'] | Should -Be 'timeout' -Because $r.Text
        $r.ExitCode | Should -Be 124
        Get-PingCount $tag | Should -Be 0 -Because "the run's own processes must stop"
        $r.Text | Should -Match 'BYSTANDER alive=True children=1'
    }

    It 'starts at the worktree root, and says so, when the named subfolder is not committed' {
        $new = Join-Path $repo 'newdir'
        New-Item -ItemType Directory -Path $new | Out-Null
        Set-Content -LiteralPath (Join-Path $new 'draft.txt') -Value 'x'

        $r = Invoke-Delegate -Root $root -Directory $new

        $r.Result['status'] | Should -Be 'ok' -Because $r.Text
        $r.Result['workdir'] | Should -Be $r.Result['worktree_root']
        $r.Result['workdir'] | Should -Exist
        $r.Result['note'] | Should -Match 'newdir.*not committed'
        Get-Content -Raw (Join-Path $root 'stdin.txt') | Should -Match "'newdir' is not committed"
    }

    It 'keeps a committed folder with a non-ASCII name in scope on an OEM console' {
        $name = "caf$([char]0xE9)"
        $folder = Join-Path $repo $name
        New-Item -ItemType Directory -Path $folder | Out-Null
        Set-Content -LiteralPath (Join-Path $folder 'file.txt') -Value 'x'
        git -C $repo -c core.autocrlf=false add -A
        git -C $repo -c user.email=t@e -c user.name=t -c commit.gpgsign=false commit -q -m folder

        $r = Invoke-Delegate -Root $root -Directory $folder -OemConsole

        $r.Result['status'] | Should -Be 'ok' -Because $r.Text
        $r.Result.ContainsKey('note') | Should -BeFalse -Because $r.Text
        # Compared by length: the name itself is re-encoded on the way back here.
        $r.Result['workdir'].Length | Should -BeGreaterThan $r.Result['worktree_root'].Length
    }

    It 'keeps the subfolder inside the worktree when the repository is reached through a junction' {
        New-Item -ItemType Junction -Path (Join-Path $root 'link') -Target $repo | Out-Null

        $r = Invoke-Delegate -Root $root -Directory (Join-Path $root 'link/sub')

        $r.Result['status'] | Should -Be 'ok' -Because $r.Text
        $r.Result['workdir'] | Should -Be (Join-Path $r.Result['worktree_root'] 'sub')
        $r.Result['workdir'] | Should -Exist
    }

    It 'reports an existing worktree as one it did not create, on the branch already there' {
        $mine = Join-Path $root 'mine'
        git -C $repo worktree add -q $mine -b feat/mine 2>$null

        $r = Invoke-Delegate -Root $root -Directory $mine

        $r.Result['created_worktree'] | Should -Be 'False' -Because $r.Text
        $r.Result.ContainsKey('worktree_root') | Should -BeFalse
        $r.Result['branch'] | Should -Be 'feat/mine'
    }
}

Describe 'the /codex instructions' {
    BeforeAll {
        $script:Body = Get-Content -Raw (Join-Path $SkillDir 'SKILL.md')

        function Get-Section([string]$Heading) {
            [regex]::Match($Body, "(?ms)^#{2,3} $Heading.*?(?=^#{2,3} |\z)").Value
        }
    }

    It 'removes a worktree or branch only when this run made it' {
        $section = Get-Section 'Cleaning up'

        $section | Should -Match 'created_worktree=True'
        $section | Should -Match 'made the worktree in step 2'
        $section | Should -Match 'remove\s+nothing'
        $section.IndexOf('created_worktree=True') | Should -BeLessThan $section.IndexOf('worktree remove --force')
    }

    It 'does not let the report offer to delete a branch that was there before' {
        $section = Get-Section '5\. Report'

        $section | Should -Match 'created_worktree=False'
        $section | Should -Match 'Do\s+not\s+offer\s+to\s+delete'
    }

    It 'says what to do when the run did not succeed' {
        $section = Get-Section '4\. Review'

        foreach ($status in 'error', 'timeout', 'nonzero-exit') { $section | Should -Match "``$status``" }
        $section | Should -Match 'do\s+not\s+report\s+the\s+work\s+as\s+done'
    }

    It 'tells the user about a note line' {
        (Get-Section '3\. Launch') | Should -Match 'a\s+`note`\s+line\.\s+Tell\s+the\s+user'
    }

    It 'sends a failed run that left a worktree to Cleaning up' {
        (Get-Section '4\. Review') | Should -Match '`worktree_root`,\s+follow\s+Cleaning\s+up'
    }

    It 'reports findings, not changes, after a read-only run' {
        (Get-Section '5\. Report') | Should -Match 'After\s+a\s+`-ReadOnly`\s+run,\s+report\s+what\s+Codex\s+found'
    }

    It 'says it is Windows only, and what to do elsewhere' {
        $Body | Should -Match 'On\s+macOS\s+or\s+Linux'
        $Body | Should -Match 'Windows\s+only'
    }

    It 'says up front when Codex edits the checkout in place' {
        $intro = [regex]::Match($Body, '(?ms)^# Delegate.*?(?=^## )').Value

        $intro | Should -Match 'in\s+place'
    }
}
