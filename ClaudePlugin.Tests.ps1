#Requires -Modules Pester

<#
    Behavior tests for the Claude Code plugin marketplace this repository
    hosts (issue #599): .claude-plugin/marketplace.json, plugin.json and
    hooks.json. The plugin root is the repository root, so the skills it
    ships are the folders that already live here.
#>

BeforeAll {
    $script:PluginDir = Join-Path $PSScriptRoot '.claude-plugin'
    $script:Manifest = Get-Content -Raw (Join-Path $PluginDir 'plugin.json') | ConvertFrom-Json
    $script:Marketplace = Get-Content -Raw (Join-Path $PluginDir 'marketplace.json') | ConvertFrom-Json
    $script:GlobalRules = Join-Path $PSScriptRoot 'GLOBAL-INSTRUCTIONS.md'

    function Get-HookConfig {
        $hooksFile = Join-Path $PSScriptRoot ($Manifest.hooks -replace '^\./', '')
        Get-Content -Raw $hooksFile | ConvertFrom-Json
    }

    # Claude Code replaces a hook output over this many characters with a
    # 2,000-character preview (https://code.claude.com/docs/en/hooks.md).
    $script:HookOutputCap = 10000

    # The SessionStart commands that print the global working rules, one per part.
    function Get-SessionStartCommand {
        @((Get-HookConfig).hooks.SessionStart.hooks | Where-Object type -EQ 'command' |
                Where-Object command -Match 'GLOBAL-INSTRUCTIONS').command
    }

    # Run a hook command the way Claude Code does -- under bash, or PowerShell
    # when bash is absent -- with the hook input on stdin and $HomeDir as home.
    function Invoke-HookCommand([string]$Shell, [string]$Command, [string]$StdIn, [string]$HomeDir) {
        $saved = @{ HOME = $env:HOME; USERPROFILE = $env:USERPROFILE; CLAUDE_CONFIG_DIR = $env:CLAUDE_CONFIG_DIR }
        try {
            $env:HOME = $HomeDir; $env:USERPROFILE = $HomeDir; $env:CLAUDE_CONFIG_DIR = $null
            $expanded = Expand-PluginRoot $Command
            $output = if ($Shell -match 'bash') { $StdIn | & $Shell -c $expanded } else { $StdIn | & $Shell -NoProfile -NonInteractive -Command $expanded }
            [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = (($output | ForEach-Object { "$_" }) -join "`n") }
        }
        finally { foreach ($k in $saved.Keys) { Set-Item -Path "env:$k" -Value $saved[$k] } }
    }

    function Get-HookShells {
        @((Get-HookBash), 'pwsh') | Where-Object { $_ }
    }

    # Claude Code substitutes ${CLAUDE_PLUGIN_ROOT} before it runs a hook
    # command, with forward slashes in a shell-form command on Windows.
    function Expand-PluginRoot([string]$Command) {
        $Command.Replace('${CLAUDE_PLUGIN_ROOT}', ($PSScriptRoot -replace '\\', '/'))
    }

    # The bash Claude Code runs shell-form hooks in: Git Bash on Windows --
    # never C:\Windows\System32\bash.exe, which is WSL. Located from git's
    # exec path, because `git` on PATH is often a shim (scoop, winget).
    function Get-HookBash {
        if (-not $IsWindows) { return (Get-Command bash -ErrorAction SilentlyContinue).Source }
        if ($env:CLAUDE_CODE_GIT_BASH_PATH -and (Test-Path -LiteralPath $env:CLAUDE_CODE_GIT_BASH_PATH)) { return $env:CLAUDE_CODE_GIT_BASH_PATH }
        $dir = & git --exec-path 2>$null
        foreach ($i in 1..4) {
            if (-not $dir) { break }
            $candidate = Join-Path $dir 'bin/bash.exe'
            if (Test-Path -LiteralPath $candidate) { return $candidate }
            $dir = Split-Path $dir -Parent
        }
    }

    function Get-ExpectedRules {
        (Get-Content -Raw $GlobalRules) -replace "`r`n", "`n"
    }

    # The rules a session receives from the parts, without each part's header line.
    function Join-RulesPart([string[]]$Part) {
        (@($Part | ForEach-Object { ($_ -replace '\A<!-- IntelliSDLC\.ai global rules, part \d+ of \d+\.[^\n]*-->\n', '').TrimEnd() }) -join "`n`n")
    }

    function ConvertTo-Text([object[]]$Lines) {
        (($Lines | ForEach-Object { "$_" }) -join "`n") -replace "`r`n", "`n"
    }
}

Describe 'Marketplace' {
    It 'offers this repository root as the plugin, so its skills install without being copied or moved' {
        $Marketplace.plugins.Count | Should -Be 1
        $Marketplace.plugins[0].name | Should -Be $Manifest.name
        $Marketplace.plugins[0].source | Should -Be './'
    }

    It 'installs under the id the README documents, which consuming repos commit to their settings' {
        $id = "$($Manifest.name)@$($Marketplace.name)"
        (Get-Content -Raw (Join-Path $PSScriptRoot 'README.md')) | Should -Match ([regex]::Escape("claude plugin install $id"))
        (Get-Content -Raw (Join-Path $PSScriptRoot 'README.md')) | Should -Match ([regex]::Escape("`"$id`": true"))
    }

    It 'documents the --scope project update a team-repo install needs -- update defaults to user scope' {
        $id = "$($Manifest.name)@$($Marketplace.name)"
        $readme = Get-Content -Raw (Join-Path $PSScriptRoot 'README.md')
        $readme | Should -Match ([regex]::Escape("claude plugin install $id --scope project"))
        $readme | Should -Match ([regex]::Escape("claude plugin update $id --scope project"))
    }

    It 'passes claude plugin validate' {
        $claude = Get-Command claude -ErrorAction SilentlyContinue
        if (-not $claude) {
            # CI runs this exact check in the root-tests.yml `plugin-validate`
            # job, which installs the CLI and fails red. It is kept off this
            # suite's PATH there: a real `claude` defeats Start-IssueAgent's mocks.
            Set-ItResult -Skipped -Because 'the claude CLI is not on PATH; CI validates in the plugin-validate job'
            return
        }
        $output = & $claude.Source plugin validate $PSScriptRoot 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        ($output -join "`n") | Should -Not -Match 'Validation failed'
    }
}

Describe 'Skills' {
    It 'ships each listed skill from a folder inside this repository that holds a SKILL.md' {
        $Manifest.skills | Should -Not -BeNullOrEmpty
        foreach ($skill in $Manifest.skills) {
            $skill | Should -Match '^\./'
            $full = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot $skill))
            $full.StartsWith($PSScriptRoot, [System.StringComparison]::OrdinalIgnoreCase) | Should -BeTrue -Because "$skill must stay inside the plugin root"
            Join-Path $full 'SKILL.md' | Should -Exist
        }
    }

    It 'ships /codex with the helper script its SKILL.md runs (issue #651)' {
        $Manifest.skills | Should -Contain './.claude/skills/codex'
        $skill = Join-Path $PSScriptRoot '.claude/skills/codex'
        Join-Path $skill 'SKILL.md' | Should -Exist
        Join-Path $skill 'scripts/Start-CodexDelegate.ps1' | Should -Exist
    }
}

Describe 'SessionStart hook' {
    BeforeAll {
        $script:Regenerate = 'after an edit to GLOBAL-INSTRUCTIONS.md, run .claude-plugin/Split-GlobalRules.ps1 and commit the parts'
    }

    It 'has one command per committed part, each read from the installed plugin' {
        $parts = @(Get-ChildItem -LiteralPath (Join-Path $PluginDir 'rules') -Filter 'GLOBAL-INSTRUCTIONS.part*.md' | Sort-Object Name)
        $commands = @(Get-SessionStartCommand)
        $commands.Count | Should -Be $parts.Count -Because 'hooks.json needs one SessionStart command per part'
        for ($i = 0; $i -lt $parts.Count; $i++) {
            $commands[$i] | Should -Match ([regex]::Escape("`${CLAUDE_PLUGIN_ROOT}/.claude-plugin/rules/$($parts[$i].Name)"))
        }
    }

    It 'delivers every global working rule, each output under the hook cap, under <_>' -ForEach @('bash', 'pwsh', 'powershell') {
        if ($_ -eq 'powershell' -and -not $IsWindows) { Set-ItResult -Skipped -Because 'Windows PowerShell exists only on Windows'; return }
        $shell = if ($_ -eq 'bash') { Get-HookBash } else { $_ }
        $shell | Should -Not -BeNullOrEmpty -Because 'Claude Code runs this hook in it'
        $parts = foreach ($command in Get-SessionStartCommand) {
            $expanded = Expand-PluginRoot $command
            $output = if ($_ -eq 'bash') { & $shell -c $expanded } else { & $shell -NoProfile -NonInteractive -Command $expanded }
            $LASTEXITCODE | Should -Be 0
            $text = ConvertTo-Text $output
            $text.Length | Should -BeLessThan $HookOutputCap -Because 'Claude Code cuts a longer output to a 2,000-character preview'
            $text
        }
        Join-RulesPart $parts | Should -BeExactly (Get-ExpectedRules).TrimEnd() -Because $Regenerate
    }

    It 'numbers each part and says that it applies everywhere, because a part can arrive without the introduction' {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $PluginDir 'rules') -Filter 'GLOBAL-INSTRUCTIONS.part*.md' | Sort-Object Name)
        $files.Count | Should -BeGreaterThan 0
        for ($i = 0; $i -lt $files.Count; $i++) {
            (Get-Content -LiteralPath $files[$i].FullName -TotalCount 1) |
                Should -BeExactly "<!-- IntelliSDLC.ai global rules, part $($i + 1) of $($files.Count). Every part applies in every repository and folder. -->"
        }
    }
}

Describe 'Split-GlobalRules.ps1' {
    BeforeEach {
        $script:Root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $Root '.claude-plugin/rules') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $PluginDir 'Split-GlobalRules.ps1') -Destination (Join-Path $Root '.claude-plugin')
        $script:Splitter = Join-Path $Root '.claude-plugin/Split-GlobalRules.ps1'
    }

    It 'splits only at level-2 headings outside code fences, and removes a part that is no longer needed' {
        $fence = '```'
        $rules = "# Title`n`n## One`n`n$('a' * 6000)`n`n## Two`n`n$fence`n## not a heading`n$fence`n$('b' * 6000)`n`n## Reporting`n`nThe format.`n"
        Set-Content -LiteralPath (Join-Path $Root 'GLOBAL-INSTRUCTIONS.md') -Value $rules -NoNewline
        Set-Content -LiteralPath (Join-Path $Root '.claude-plugin/rules/GLOBAL-INSTRUCTIONS.part9.md') -Value 'stale'
        & $Splitter
        $parts = @(Get-ChildItem -LiteralPath (Join-Path $Root '.claude-plugin/rules') | Sort-Object Name)
        $parts.Name | Should -Be @('GLOBAL-INSTRUCTIONS.part1.md', 'GLOBAL-INSTRUCTIONS.part2.md')
        $texts = @($parts | ForEach-Object { (Get-Content -Raw -LiteralPath $_.FullName) })
        $texts[1] | Should -Match '\A<!--[^\n]*-->\n## Two\n'
        Join-RulesPart $texts | Should -BeExactly $rules.TrimEnd()
    }

    It 'fails, and names the section, when one section alone is over the cap' {
        Set-Content -LiteralPath (Join-Path $Root 'GLOBAL-INSTRUCTIONS.md') -Value "# Title`n`n## Too long`n`n$('a' * 10000)`n" -NoNewline
        { & $Splitter } | Should -Throw '*## Too long*'
    }

    It 'writes the chat rules from the Reporting section alone (issue #714)' {
        $rules = "# Title`n`n## One`n`nNot for a chat.`n`n## Reporting`n`nThe format.`n`n## Two`n`nNot for a chat either.`n"
        Set-Content -LiteralPath (Join-Path $Root 'GLOBAL-INSTRUCTIONS.md') -Value $rules -NoNewline
        & $Splitter
        $chat = Get-Content -Raw -LiteralPath (Join-Path $Root 'CHAT-INSTRUCTIONS.md')
        $chat | Should -Match '\A# IntelliSDLC\.ai -- Rules for a Chat\n'
        $chat | Should -Match '(?s)\n## Reporting\n\nThe format\.\n\z'
        $chat | Should -Not -Match 'Not for a chat'
    }

    It 'fails when the section that a chat needs is gone (issue #714)' {
        Set-Content -LiteralPath (Join-Path $Root 'GLOBAL-INSTRUCTIONS.md') -Value "# Title`n`n## One`n`nText.`n" -NoNewline
        Set-Content -LiteralPath (Join-Path $Root '.claude-plugin/rules/GLOBAL-INSTRUCTIONS.part9.md') -Value 'earlier'
        { & $Splitter } | Should -Throw "*one '## Reporting' section*"
        Join-Path $Root '.claude-plugin/rules/GLOBAL-INSTRUCTIONS.part9.md' | Should -Exist -Because 'a failed run leaves the earlier parts alone'
    }
}

# A chat without a repository reads its rules from the web before its first
# reply. That must not slow the reply, so the file it reads holds one section.
Describe 'The short rules file for chats (issue #714)' {
    BeforeAll {
        $script:Chat = (Get-Content -Raw -LiteralPath (Join-Path $PluginDir '../CHAT-INSTRUCTIONS.md')) -replace "`r`n", "`n"
    }

    It 'holds the current Reporting section, word for word' {
        $section = [regex]::Match((Get-ExpectedRules), '(?ms)^## Reporting\n.*?(?=^## )').Value.TrimEnd()
        $section | Should -Not -BeNullOrEmpty
        $Chat.EndsWith("`n$section`n") | Should -BeTrue -Because 'after an edit to GLOBAL-INSTRUCTIONS.md, run .claude-plugin/Split-GlobalRules.ps1 and commit CHAT-INSTRUCTIONS.md'
    }

    It 'stays small, so that reading it does not slow a reply' {
        $Chat.Length | Should -BeLessThan 11000
    }

    It 'says when to read the full rules, and that a chat that hands work over does not' {
        $Chat | Should -Match '(?s)https://raw\.githubusercontent\.com/IntelliTect-Samples/IntelliSDLC\.ai/deployed/GLOBAL-INSTRUCTIONS\.md'
        $Chat | Should -Match '(?s)full rules are long, so read them only before you do one of these yourself:\s+change a repository, finish a document or an analysis, run a command or ask the\s+user to run one, choose or use one of the user''s computers, or file an issue'
        $Chat | Should -Match '(?s)says that a chat did not follow a rule: read them too, because they say\s+how to request a change'
        $Chat | Should -Match '(?s)A bold rule name\s+that is not here is in the full rules'
        $Chat | Should -Match '(?s)If you hand the work to a thread: the thread reads them,\s+and you do not'
    }
}

Describe 'Shared-settings hooks (issue #621)' {
    BeforeAll {
        $script:TestHome = Join-Path ([System.IO.Path]::GetTempPath()) ("plugin-home-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $TestHome '.claude') -Force | Out-Null
        $script:Guard = @((Get-HookConfig).hooks.PreToolUse | Where-Object { $_.hooks.command -match 'Guard-UserSettings' })
        $script:Drift = @(@((Get-HookConfig).hooks.SessionStart.hooks | Where-Object command -Match 'Show-SharedSettingsDrift').command)
    }
    AfterAll { Remove-Item -Recurse -Force $TestHome -ErrorAction SilentlyContinue }

    It 'guards every tool that can write the user settings: <_>' -ForEach @('Bash', 'PowerShell', 'Edit', 'MultiEdit', 'Write') {
        $Guard.Count | Should -Be 1
        $_ | Should -Match "^($($Guard[0].matcher))$"
    }

    It 'asks for a Write of the user settings when Claude Code runs the guard under <_>' -ForEach @('bash', 'pwsh') {
        $shell = if ($_ -eq 'bash') { Get-HookBash } else { 'pwsh' }
        $in = @{ hook_event_name = 'PreToolUse'; tool_name = 'Write'; cwd = $TestHome
            tool_input = @{ file_path = (Join-Path $TestHome '.claude/settings.json'); content = '{"permissions":{"allow":["Bash(curl *)"]}}' } } | ConvertTo-Json -Depth 5
        $r = Invoke-HookCommand $shell $Guard[0].hooks[0].command $in $TestHome
        $r.ExitCode | Should -Be 0
        $out = $r.Text | ConvertFrom-Json
        $out.hookSpecificOutput.permissionDecision | Should -Be 'ask'
        $out.hookSpecificOutput.permissionDecisionReason | Should -Match ([regex]::Escape('+ Bash(curl *)'))
    }

    It 'refuses, instead of asking, for a command that <Name> (issue #722)' -ForEach @(
        @{ Name = 'does not explain itself'; Explained = $false; Code = 'echo {} > ~/.claude/settings.json'; Decision = 'deny'; Reason = 'Missing: What' }
        @{ Name = 'shows long code'; Explained = $true; Code = "a`nb`nc`necho {} > ~/.claude/settings.json"; Decision = 'deny'; Reason = 'script file' }
        @{ Name = 'neither, which still asks'; Explained = $true; Code = 'echo {} > ~/.claude/settings.json'; Decision = 'ask'; Reason = 'cannot confirm that it only reads' }
    ) {
        $head = if ($Explained) { "# What: empties the Claude settings file.`n# Why: the test needs an empty file.`n# Changes: the settings file.`n# Risk: all settings are lost.`n# Undo: not possible.`n# Where: PC1, as PC1\me, not as admin.`n" }
        $in = @{ hook_event_name = 'PreToolUse'; tool_name = 'Bash'; cwd = $TestHome; tool_input = @{ command = "$head$Code" } } | ConvertTo-Json -Depth 5
        $out = ((Invoke-HookCommand 'pwsh' $Guard[0].hooks[0].command $in $TestHome).Text | ConvertFrom-Json).hookSpecificOutput
        $out.hookEventName | Should -Be 'PreToolUse'
        $out.permissionDecision | Should -Be $Decision
        $out.permissionDecisionReason | Should -Match $Reason
    }

    It 'prints nothing for an unrelated call under <_>' -ForEach @('bash', 'pwsh') {
        $shell = if ($_ -eq 'bash') { Get-HookBash } else { 'pwsh' }
        $in = @{ hook_event_name = 'PreToolUse'; tool_name = 'Bash'; cwd = $TestHome; tool_input = @{ command = 'git status' } } | ConvertTo-Json -Depth 5
        $r = Invoke-HookCommand $shell $Guard[0].hooks[0].command $in $TestHome
        $r.ExitCode | Should -Be 0
        $r.Text.Trim() | Should -BeNullOrEmpty
    }

    It 'runs a session-start drift check that offers the sync on a machine that has drifted, under <_>' -ForEach @('bash', 'pwsh') {
        $shell = if ($_ -eq 'bash') { Get-HookBash } else { 'pwsh' }
        $Drift.Count | Should -Be 1
        $r = Invoke-HookCommand $shell $Drift[0] '' $TestHome
        $r.ExitCode | Should -Be 0
        $r.Text | Should -Match 'Sync-SharedSettings\.ps1'
    }

    It 'keeps the global rules first, so the drift context follows them' {
        $commands = @((Get-HookConfig).hooks.SessionStart.hooks.command)
        $commands[0] | Should -Match 'GLOBAL-INSTRUCTIONS'
    }
}

Describe 'Command description hook (issue #680)' {
    BeforeAll {
        $script:Require = @((Get-HookConfig).hooks.PermissionRequest | Where-Object { $_.hooks.command -match 'Require-CommandDescription' })
        $script:Full = @(
            '# What: replaces the stored sign-in that the nightly test uses'
            '# with the new one.'
            '# Why: the old one expired, so the test fails.'
            '# Changes: one GitHub secret of this repository.'
            '# Risk: if the new sign-in is wrong, the test keeps failing.'
            '# Undo: not possible.'
            '# Where: PC1, as PC1\me, not as admin.'
        )
        $script:ReadOnly = @(
            '# What: checks that the update from last night finished.'
            '# Why: the report needs its result.'
            '# Changes: nothing, it only reads the update log.'
            '# Where: PC1, as PC1\me, not as admin.'
        )
        function Invoke-Require([string]$Command, [string]$Tool = 'PowerShell', [string]$Shell = 'pwsh') {
            $in = @{ hook_event_name = 'PermissionRequest'; tool_name = $Tool; tool_input = @{ command = $Command; description = 'Short label' } } | ConvertTo-Json -Depth 5
            Invoke-HookCommand $Shell $Require[0].hooks[0].command $in $TestDrive
        }
        function Get-Denial($Result) {
            $Result.ExitCode | Should -Be 0
            $decision = ($Result.Text | ConvertFrom-Json).hookSpecificOutput
            $decision.hookEventName | Should -Be 'PermissionRequest'
            $decision.decision.behavior | Should -Be 'deny'
            $decision.decision.message
        }
    }

    It 'runs only when Claude Code is about to ask, for each tool that runs a command: <_>' -ForEach @('Bash', 'PowerShell', 'mcp__remote-devices__SSH__run_command') {
        $Require.Count | Should -Be 1
        $_ | Should -Match "^($($Require[0].matcher))$"
    }

    It 'refuses a command without an explanation, and says what to add, under <_>' -ForEach @('bash', 'pwsh') {
        $shell = if ($_ -eq 'bash') { Get-HookBash } else { 'pwsh' }
        $message = Get-Denial (Invoke-Require 'Remove-Item C:\Temp\x' -Shell $shell)
        $message | Should -Match 'Missing: What, Why, Changes, Risk, Undo, Where\.'
        $message | Should -Match 'this check refused the command, not the user'
        $message | Should -Match '(?m)^# Undo: '
    }

    It 'lets the prompt appear, and never approves, when the explanation is complete: <Name>' -ForEach @(
        @{ Name = 'a change'; Lines = 'Full'; Mark = '#' }
        @{ Name = 'a read, without Risk and Undo'; Lines = 'ReadOnly'; Mark = '#' }
        @{ Name = 'REM comments, in a tool that can run cmd'; Lines = 'Full'; Mark = 'REM'; Tool = 'mcp__remote-devices__SSH__run_command' }
        @{ Name = 'Windows line ends'; Lines = 'Full'; Mark = '#'; End = "`r`n" }
    ) {
        $lines = (Get-Variable $Lines -Scope Script -ValueOnly) -replace '^#', $Mark
        $r = Invoke-Require (($lines + 'do-it') -join ($End ? $End : "`n")) -Tool ($Tool ? $Tool : 'PowerShell')
        $r.ExitCode | Should -Be 0
        $r.Text.Trim() | Should -BeNullOrEmpty
    }

    It 'refuses a change that leaves out <_>' -ForEach @('What', 'Why', 'Changes', 'Risk', 'Undo', 'Where') {
        $label = $_
        $lines = $Full | Where-Object { $_ -notmatch "^# ($label):" }
        Get-Denial (Invoke-Require (($lines + 'do-it') -join "`n")) | Should -Match "Missing: [^.]*\b$label\b"
    }

    It 'refuses <Name>' -ForEach @(
        @{ Name = 'a purpose too short to explain anything'; Pattern = '^# What:.*'; New = '# What: script'; Missing = 'What \(too short: use a full sentence of four words or more\)' }
        @{ Name = 'a reason too short to explain anything'; Pattern = '^# Why:.*'; New = '# Why: tests fail'; Missing = 'Why \(too short: use a full sentence of four words or more\)' }
        @{ Name = 'a change described as nothing much'; Pattern = '^# (Changes:|Risk:|Undo:).*'; New = '# Changes: nothing permanent, deletes temp files'; Missing = 'Risk, Undo' }
        @{ Name = 'REM lines in PowerShell, which would run them'; Pattern = '^#'; New = 'REM'; Missing = 'What, Why, Changes, Risk, Undo, Where' }
        @{ Name = 'a place that does not say admin or not'; Pattern = ', not as admin'; New = ''; Missing = 'Where \(say: as admin, or: not as admin\)' }
    ) {
        $lines = @($Full | Where-Object { $_ -ne '# with the new one.' }) -replace $Pattern, $New
        Get-Denial (Invoke-Require (($lines + 'do-it') -join "`n")) | Should -Match "Missing: $Missing\."
    }

    It 'refuses long code, and points to a script file: <Name> (issue #722)' -ForEach @(
        @{ Name = 'four lines'; Code = "a`nb`n`nc`nd" }
        @{ Name = 'one line over 300 characters'; Code = 'a' * 301 }
        @{ Name = 'four lines split by a lone carriage return'; Code = "a`rb`rc`rd" }
        @{ Name = 'a comment among the code'; Code = "a`n# b`nc`nd"; Tool = 'Bash' }
    ) {
        $message = Get-Denial (Invoke-Require (($Full + $Code) -join "`n") -Tool ($Tool ? $Tool : 'PowerShell'))
        $message | Should -Match 'more than three lines or 300 characters\. Write it to a script file with the file-writing tool'
        $message | Should -Match 'do not do this for code that the user or another check refused'
        $message | Should -Not -Match 'Missing:'
    }

    It 'still refuses when the input names no tool (issue #722)' {
        $r = Invoke-HookCommand 'pwsh' $Require[0].hooks[0].command '{"tool_input":{"command":"do-it"}}' $TestDrive
        Get-Denial $r | Should -Match 'Missing: What'
    }

    It 'names the missing parts and the long code together, so that one retry is enough (issue #722)' {
        $message = Get-Denial (Invoke-Require "a`nb`nc`nd")
        $message | Should -Match 'Missing: What'
        $message | Should -Match 'script file'
    }

    It 'lets short code through, and long code on a computer where Claude may not be able to write a file: <Name> (issue #722)' -ForEach @(
        @{ Name = 'three lines of 300 characters in all'; Code = "a`nb`n" + ('c' * 296); Tool = 'Bash' }
        @{ Name = 'a remote tool'; Code = "a`nb`nc`nd"; Tool = 'mcp__remote-devices__SSH__run_command' }
    ) {
        (Invoke-Require (($Full + $Code) -join "`n") -Tool $Tool).Text.Trim() | Should -BeNullOrEmpty
    }

    It 'does not count comments below the code, because a phone shows only the top' {
        Get-Denial (Invoke-Require ((@('do-it') + $Full) -join "`n")) | Should -Match 'Missing: What'
    }

    It 'stays out of the way when it cannot read its input or there is no command' {
        foreach ($in in 'not json', '{"tool_name":"PowerShell","tool_input":{}}') {
            $r = Invoke-HookCommand 'pwsh' $Require[0].hooks[0].command $in $TestDrive
            $r.ExitCode | Should -Be 0
            $r.Text.Trim() | Should -BeNullOrEmpty
        }
    }

    It 'accepts the example in the global rules, so the rule and the check agree' {
        $example = [regex]::Match((Get-Content -Raw $GlobalRules), '(?s)```powershell\r?\n(  # What:.*?)```').Groups[1].Value
        $example | Should -Not -BeNullOrEmpty
        (Invoke-Require $example).Text.Trim() | Should -BeNullOrEmpty
    }
}

Describe 'Distribution' {
    BeforeAll { . (Join-Path $PSScriptRoot 'Pull-SDLC.ai.ps1') }

    It 'stays repo-private: Pull-SDLC never ships the marketplace to a consuming project' {
        foreach ($file in Get-ChildItem -LiteralPath $PluginDir -File) {
            Test-IsUpstreamManagedPath -Path ".claude-plugin/$($file.Name)" | Should -BeFalse -Because "$($file.Name) would make every consumer a marketplace"
        }
    }
}
