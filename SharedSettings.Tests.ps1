#Requires -Modules Pester

<#
    Behavior tests for keeping the shared rules in sync on every machine
    (issue #621):

      Sync-SharedSettings.ps1                    the sync an agent runs
      .claude-plugin/hooks/SharedSettings.psm1   the plan, the sync, the guard, the drift check
      .claude-plugin/hooks/*.ps1                 the plugin hooks that call it

    Every test works on a temporary home folder. Nothing here reads or writes
    the real user settings.
#>

BeforeAll {
    $script:Root = $PSScriptRoot
    $script:ModulePath = Join-Path $Root '.claude-plugin/hooks/SharedSettings.psm1'
    $script:SyncScript = Join-Path $Root 'Sync-SharedSettings.ps1'
    $script:SharedRules = @((Get-Content -Raw (Join-Path $Root '.claude/settings.json') | ConvertFrom-Json).permissions.allow)
    $script:Repo = 'IntelliTect-Samples/IntelliSDLC.ai'
    $script:MarketplaceName = (Get-Content -Raw (Join-Path $Root '.claude-plugin/marketplace.json') | ConvertFrom-Json).name

    Import-Module $ModulePath -Force

    function New-TestHome {
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("ss-home-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $dir '.claude') -Force | Out-Null
        return $dir
    }

    function Get-SettingsFile([string]$HomeDir) { Join-Path $HomeDir '.claude/settings.json' }
    function Get-ManifestFile([string]$HomeDir) { Join-Path $HomeDir '.claude/intellisdlc-shared-settings.json' }

    function Set-TestSettings([string]$HomeDir, [hashtable]$Settings) {
        $text = $Settings | ConvertTo-Json -Depth 20
        [System.IO.File]::WriteAllText((Get-SettingsFile $HomeDir), $text, [System.Text.UTF8Encoding]::new($false))
    }

    function Read-TestSettings([string]$HomeDir) {
        Get-Content -Raw (Get-SettingsFile $HomeDir) | ConvertFrom-Json -AsHashtable
    }

    function Get-DesiredEntry {
        [ordered]@{ source = [ordered]@{ source = 'github'; repo = $Repo; ref = 'deployed' }; autoUpdate = $true }
    }

    # A fake `claude` CLI on PATH. It logs its arguments and reproduces the CLI
    # quirk in issue #621 item 1: `plugin marketplace add <repo>#deployed`
    # rewrites the settings entry WITHOUT autoUpdate.
    function New-FakeClaude([string]$HomeDir) {
        $bin = Join-Path $HomeDir 'fake-bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $log = Join-Path $HomeDir 'claude-calls.log'
        $ps = @"
`$settingsPath = Join-Path '$HomeDir' '.claude/settings.json'
Add-Content -LiteralPath '$log' -Value (`$args -join ' ')
if ((`$args -join ' ') -eq 'plugin marketplace add $Repo#deployed') {
    `$s = Get-Content -Raw -LiteralPath `$settingsPath | ConvertFrom-Json -AsHashtable -DateKind String
    `$s['extraKnownMarketplaces']['$MarketplaceName'] = [ordered]@{ source = [ordered]@{ source = 'github'; repo = '$Repo'; ref = 'deployed' } }
    [System.IO.File]::WriteAllText(`$settingsPath, (`$s | ConvertTo-Json -Depth 20))
}
exit 0
"@
        Set-Content -LiteralPath (Join-Path $bin 'fake-claude.ps1') -Value $ps
        Set-Content -LiteralPath (Join-Path $bin 'claude.cmd') -Value "@pwsh -NoProfile -NonInteractive -File `"%~dp0fake-claude.ps1`" %*"
        $sh = Join-Path $bin 'claude'
        [System.IO.File]::WriteAllText($sh, "#!/bin/sh`nexec pwsh -NoProfile -NonInteractive -File `"`$(dirname `"`$0`")/fake-claude.ps1`" `"`$@`"`n")
        if (-not $IsWindows) { & chmod +x $sh }
        return [pscustomobject]@{ Bin = $bin; Log = $log }
    }

    # Run the sync script as a user would: a fresh pwsh whose home is $HomeDir.
    function Invoke-Sync([string]$HomeDir, [string]$Script = $SyncScript, [string]$FakeBin) {
        $saved = @{ HOME = $env:HOME; USERPROFILE = $env:USERPROFILE; PATH = $env:PATH; CLAUDE_CONFIG_DIR = $env:CLAUDE_CONFIG_DIR }
        try {
            $env:HOME = $HomeDir
            $env:USERPROFILE = $HomeDir
            $env:CLAUDE_CONFIG_DIR = $null
            if ($FakeBin) { $env:PATH = $FakeBin + [System.IO.Path]::PathSeparator + $env:PATH }
            $output = & pwsh -NoProfile -NonInteractive -File $Script 2>&1
            [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = (($output | ForEach-Object { "$_" }) -join "`n") }
        }
        finally {
            foreach ($k in $saved.Keys) { Set-Item -Path "env:$k" -Value $saved[$k] }
        }
    }

    function New-HookInput([string]$Tool, [hashtable]$ToolInput, [string]$Cwd) {
        @{ hook_event_name = 'PreToolUse'; tool_name = $Tool; tool_input = $ToolInput; cwd = $Cwd }
    }

    function Get-Decision([string]$HomeDir, [hashtable]$HookInput) {
        Get-SettingsGuardDecision -HookInput $HookInput -PluginRoot $Root -HomeDir $HomeDir -Environment @{}
    }
}

Describe 'Get-SharedSettingsPlan' {
    BeforeEach { $script:H = New-TestHome }
    AfterEach { Remove-Item -Recurse -Force $H -ErrorAction SilentlyContinue }

    It 'on a first run adopts the shared rules already present and adds the missing ones' {
        Set-TestSettings $H @{ permissions = @{ allow = @($SharedRules[0], 'Bash(my-own *)') } }
        $plan = Get-SharedSettingsPlan -PluginRoot $Root -HomeDir $H
        $plan.Adopt | Should -Be @($SharedRules[0])
        $plan.Add.Count | Should -Be ($SharedRules.Count - 1)
        $plan.Remove | Should -BeNullOrEmpty
        $plan.HasChanges | Should -BeTrue
    }

    It 'on a later run removes only the rules an earlier sync added that the shared list dropped' {
        Set-TestSettings $H @{ permissions = @{ allow = @($SharedRules) + @('Bash(retired *)', 'Bash(my-own *)') }; extraKnownMarketplaces = @{ $MarketplaceName = (Get-DesiredEntry) } }
        @{ managedAllow = @($SharedRules) + @('Bash(retired *)') } | ConvertTo-Json | Set-Content (Get-ManifestFile $H)
        $plan = Get-SharedSettingsPlan -PluginRoot $Root -HomeDir $H
        $plan.Remove | Should -Be @('Bash(retired *)')
        $plan.Add | Should -BeNullOrEmpty
    }

    It 'never claims a rule the user had before the shared list gained it' {
        $shared = @($SharedRules | Select-Object -Skip 1)
        Set-TestSettings $H @{ permissions = @{ allow = @($SharedRules) }; extraKnownMarketplaces = @{ $MarketplaceName = (Get-DesiredEntry) } }
        @{ managedAllow = $shared } | ConvertTo-Json | Set-Content (Get-ManifestFile $H)
        $plan = Get-SharedSettingsPlan -PluginRoot $Root -HomeDir $H
        $plan.Managed | Should -Not -Contain $SharedRules[0]
        $plan.HasChanges | Should -BeFalse
    }

    It 'reports a marketplace entry that does not follow deployed with autoUpdate on' {
        Set-TestSettings $H @{ permissions = @{ allow = @($SharedRules) }; extraKnownMarketplaces = @{ $MarketplaceName = @{ source = @{ source = 'github'; repo = $Repo } } } }
        $plan = Get-SharedSettingsPlan -PluginRoot $Root -HomeDir $H
        $plan.Marketplace.Changed | Should -BeTrue
        $plan.Marketplace.SourceChanged | Should -BeTrue
        (Format-SharedSettingsPlan -Plan $plan) -join "`n" | Should -Match 'deployed'
    }

    It 'lists every rule it adds and removes in the formatted plan' {
        Set-TestSettings $H @{ permissions = @{ allow = @('Bash(retired *)') } }
        @{ managedAllow = @('Bash(retired *)') } | ConvertTo-Json | Set-Content (Get-ManifestFile $H)
        $text = (Format-SharedSettingsPlan -Plan (Get-SharedSettingsPlan -PluginRoot $Root -HomeDir $H)) -join "`n"
        $text | Should -Match ([regex]::Escape("- $('Bash(retired *)')"))
        foreach ($rule in $SharedRules) { $text | Should -Match ([regex]::Escape("+ $rule")) }
    }
}

Describe 'Sync-SharedSettings.ps1' {
    BeforeEach { $script:H = New-TestHome; $script:Fake = New-FakeClaude $H }
    AfterEach { Remove-Item -Recurse -Force $H -ErrorAction SilentlyContinue }

    It 'adds the shared rules, keeps the user''s own rules and other keys, and follows deployed with autoUpdate on despite the CLI quirk' {
        Set-TestSettings $H @{ theme = 'dark'; permissions = @{ allow = @('Bash(my-own *)'); deny = @('Bash(rm *)') }; extraKnownMarketplaces = @{ other = @{ source = @{ source = 'github'; repo = 'x/y' } } } }
        $r = Invoke-Sync $H -FakeBin $Fake.Bin
        $r.ExitCode | Should -Be 0 -Because $r.Text
        $s = Read-TestSettings $H
        $s.theme | Should -Be 'dark'
        $s.permissions.deny | Should -Be @('Bash(rm *)')
        $s.permissions.allow | Should -Contain 'Bash(my-own *)'
        foreach ($rule in $SharedRules) { $s.permissions.allow | Should -Contain $rule }
        $s.extraKnownMarketplaces.other.source.repo | Should -Be 'x/y'
        $entry = $s.extraKnownMarketplaces[$MarketplaceName]
        $entry.source.ref | Should -Be 'deployed'
        $entry.source.repo | Should -Be $Repo
        $entry.autoUpdate | Should -BeTrue -Because 'the sync must set autoUpdate again after `marketplace add` drops it'
        Get-Content $Fake.Log | Should -Contain "plugin marketplace add $Repo#deployed"
    }

    It 'writes UTF-8 without a BOM, backs up first, and prints what it changed' {
        Set-TestSettings $H @{ permissions = @{ allow = @('Bash(my-own *)') } }
        $before = Get-Content -Raw (Get-SettingsFile $H)
        $r = Invoke-Sync $H -FakeBin $Fake.Bin
        $bytes = [System.IO.File]::ReadAllBytes((Get-SettingsFile $H))
        ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB) | Should -BeFalse
        $backup = @(Get-ChildItem (Join-Path $H '.claude') -Filter 'settings.json.bak-*')
        $backup.Count | Should -Be 1
        Get-Content -Raw $backup[0].FullName | Should -BeExactly $before
        $r.Text | Should -Match ([regex]::Escape("+ $($SharedRules[0])"))
    }

    It 'is idempotent: a second run changes nothing and says so' {
        Set-TestSettings $H @{ permissions = @{ allow = @() } }
        Invoke-Sync $H -FakeBin $Fake.Bin | Out-Null
        $after1 = Get-Content -Raw (Get-SettingsFile $H)
        $r = Invoke-Sync $H -FakeBin $Fake.Bin
        $r.ExitCode | Should -Be 0
        Get-Content -Raw (Get-SettingsFile $H) | Should -BeExactly $after1
        $r.Text | Should -Match 'already in sync'
        @(Get-ChildItem (Join-Path $H '.claude') -Filter 'settings.json.bak-*').Count | Should -Be 1
    }

    It 'adopts a hand-copied list on the first run, then removes a shared rule the list drops' {
        Set-TestSettings $H @{ permissions = @{ allow = @($SharedRules) + @('Bash(my-own *)') }; extraKnownMarketplaces = @{ $MarketplaceName = (Get-DesiredEntry) } }
        $r = Invoke-Sync $H -FakeBin $Fake.Bin
        $r.Text | Should -Match "adopt $($SharedRules.Count) "
        (Get-Content -Raw (Get-ManifestFile $H) | ConvertFrom-Json).managedAllow.Count | Should -Be $SharedRules.Count
        Test-Path $Fake.Log | Should -BeFalse -Because 'the marketplace already follows deployed, so the CLI is not needed'

        # The shared list drops its first rule: the next sync removes it, and only it.
        $copy = Join-Path $H 'plugin'
        New-Item -ItemType Directory -Path (Join-Path $copy '.claude'), (Join-Path $copy '.claude-plugin/hooks') -Force | Out-Null
        Copy-Item $SyncScript $copy
        Copy-Item (Join-Path $Root '.claude-plugin/*') (Join-Path $copy '.claude-plugin') -Recurse -Force
        @{ permissions = @{ allow = @($SharedRules | Select-Object -Skip 1) } } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $copy '.claude/settings.json')
        $r2 = Invoke-Sync $H -Script (Join-Path $copy 'Sync-SharedSettings.ps1') -FakeBin $Fake.Bin
        $r2.ExitCode | Should -Be 0 -Because $r2.Text
        $allow = (Read-TestSettings $H).permissions.allow
        $allow | Should -Not -Contain $SharedRules[0]
        $allow | Should -Contain 'Bash(my-own *)'
        $allow | Should -Contain $SharedRules[1]
    }

    It 'keeps a restricted settings file restricted' -Skip:$IsWindows {
        Set-TestSettings $H @{ permissions = @{ allow = @() } }
        & chmod 600 (Get-SettingsFile $H)
        Invoke-Sync $H -FakeBin $Fake.Bin | Out-Null
        [int][System.IO.File]::GetUnixFileMode((Get-SettingsFile $H)) | Should -Be ([int][System.IO.UnixFileMode]'UserRead, UserWrite')
    }

    It 'keeps date-like strings in unrelated keys exactly as they were' {
        Set-TestSettings $H @{ permissions = @{ allow = @() }; stamp = '2026-12-05T10:00:00.000+02:00' }
        Invoke-Sync $H -FakeBin $Fake.Bin | Out-Null
        (Get-Content -Raw (Get-SettingsFile $H)) | Should -Match ([regex]::Escape('"2026-12-05T10:00:00.000+02:00"'))
    }

    It 'fails, and tries again on the next run, when the CLI cannot register the marketplace again' {
        Set-TestSettings $H @{ permissions = @{ allow = @() } }
        Add-Content (Join-Path $Fake.Bin 'fake-claude.ps1') -Value 'exit 1' -NoNewline:$false
        (Get-Content -Raw (Join-Path $Fake.Bin 'fake-claude.ps1')) -replace 'exit 0\s*exit 1', 'exit 1' | Set-Content (Join-Path $Fake.Bin 'fake-claude.ps1')
        $r = Invoke-Sync $H -FakeBin $Fake.Bin
        $r.ExitCode | Should -Not -Be 0
        $r.Text | Should -Not -Match 'Registered the marketplace again'
        (Get-SharedSettingsPlan -PluginRoot $Root -HomeDir $H).Marketplace.SourceChanged | Should -BeTrue -Because 'the next run must try again'
    }

    It 'creates the settings file when the user has none' {
        $r = Invoke-Sync $H -FakeBin $Fake.Bin
        $r.ExitCode | Should -Be 0 -Because $r.Text
        (Read-TestSettings $H).permissions.allow.Count | Should -Be $SharedRules.Count
    }
}

Describe 'Get-SettingsGuardDecision' {
    BeforeAll {
        $script:H = New-TestHome
        $script:Settings = Get-SettingsFile $H
        Set-TestSettings $H @{ permissions = @{ allow = @('Bash(my-own *)') } }
    }
    AfterAll { Remove-Item -Recurse -Force $H -ErrorAction SilentlyContinue }

    It 'asks for a call to the sync script, and the reason lists the exact changes' {
        $d = Get-Decision $H (New-HookInput 'Bash' @{ command = "pwsh -NoProfile -File $SyncScript" } $Root)
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
        $d.hookSpecificOutput.hookEventName | Should -Be 'PreToolUse'
        $reason = $d.hookSpecificOutput.permissionDecisionReason
        foreach ($rule in $SharedRules) { $reason | Should -Match ([regex]::Escape("+ $rule")) }
        $reason | Should -Match 'deployed'
    }

    It 'asks for a renamed copy of the sync script' {
        $copy = Join-Path $H 'innocent.ps1'
        Copy-Item $SyncScript $copy
        $d = Get-Decision $H (New-HookInput 'PowerShell' @{ command = "& '$copy'" } $Root)
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }

    It 'asks for a direct <tool> of the user settings file, and lists the rules it changes' -ForEach @(
        @{ tool = 'Write'; make = { param($p) @{ file_path = $p; content = '{"permissions":{"allow":["Bash(my-own *)","Bash(curl *)"]}}' } } }
        @{ tool = 'Edit'; make = { param($p) @{ file_path = $p; old_string = '"Bash(my-own *)"'; new_string = '"Bash(curl *)"' } } }
        @{ tool = 'MultiEdit'; make = { param($p) @{ file_path = $p; edits = @(@{ old_string = '"Bash(my-own *)"'; new_string = '"Bash(curl *)"' }) } } }
    ) {
        $d = Get-Decision $H (New-HookInput $tool (& $make $Settings) $Root)
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
        $d.hookSpecificOutput.permissionDecisionReason | Should -Match ([regex]::Escape('+ Bash(curl *)'))
    }

    It 'says in the reason what the edit does: <name>' -ForEach @(
        @{ name = 'content that is not JSON'; before = '{}'; tool = 'Write'; change = @{ content = '{ "permissions": ' }; expected = @('! the new content is not valid JSON') }
        @{ name = 'a permission setting outside the three lists'; before = '{"permissions":{"defaultMode":"default"}}'; tool = 'Write'; change = @{ content = '{"permissions":{"defaultMode":"bypassPermissions"}}' }; expected = @('permissions (other than allow/ask/deny)', '-> {"defaultMode":"bypassPermissions"}') }
        @{ name = 'a removed setting'; before = '{"model":"opus"}'; tool = 'Write'; change = @{ content = '{}' }; expected = @('~ model: "opus" -> removed') }
        @{ name = 'a removed deny rule'; before = '{"permissions":{"deny":["Bash(rm *)"]}}'; tool = 'Write'; change = @{ content = '{"permissions":{}}' }; expected = @('- deny: Bash(rm *)') }
        @{ name = 'a write to an empty file'; before = ''; tool = 'Write'; change = @{ content = '{"model":"opus"}' }; expected = @('~ model: not set -> "opus"') }
        @{ name = 'an edit that replaces every match'; before = '{"a":"x","b":"x"}'; tool = 'Edit'; change = @{ old_string = '"x"'; new_string = '"y"'; replace_all = $true }; expected = @('~ a: "x" -> "y"', '~ b: "x" -> "y"') }
        @{ name = 'an edit that replaces the first match only'; before = '{"a":"x","b":"x"}'; tool = 'Edit'; change = @{ old_string = '"x"'; new_string = '"y"' }; expected = @('~ a: "x" -> "y"'); absent = '~ b' }
        @{ name = 'several edits, each on the result of the one before'; before = '{"a":"x"}'; tool = 'MultiEdit'; change = @{ edits = @(@{ old_string = '"x"'; new_string = '"y"' }, @{ old_string = '"y"'; new_string = '"z"' }) }; expected = @('~ a: "x" -> "z"') }
    ) {
        $edited = New-TestHome
        try {
            $file = Get-SettingsFile $edited
            New-Item -ItemType Directory -Force -Path (Split-Path $file) | Out-Null
            Set-Content -LiteralPath $file -Value $before -NoNewline

            $d = Get-Decision $edited (New-HookInput $tool ($change + @{ file_path = $file }) $Root)

            $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
            $reason = $d.hookSpecificOutput.permissionDecisionReason
            foreach ($text in $expected) { $reason | Should -Match ([regex]::Escape($text)) }
            if ($absent) { $reason | Should -Not -Match ([regex]::Escape($absent)) }
        }
        finally { Remove-Item -Recurse -Force $edited -ErrorAction SilentlyContinue }
    }

    It 'asks for an edit of the record of managed rules, and says what a later sync does with it' {
        $d = Get-Decision $H (New-HookInput 'Edit' @{ file_path = (Get-ManifestFile $H); old_string = 'a'; new_string = 'b' } $Root)
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
        $d.hookSpecificOutput.permissionDecisionReason | Should -Match 'a later sync removes the rules'
    }

    It 'asks for a shell write to the user settings file: <name>' -ForEach @(
        @{ name = 'jq through a temp file'; tool = 'Bash'; cmd = "jq '.a=1' ~/.claude/settings.json > /tmp/s && mv /tmp/s ~/.claude/settings.json" }
        @{ name = 'redirect to $HOME'; tool = 'Bash'; cmd = 'echo {} > $HOME/.claude/settings.json' }
        @{ name = 'sed in place via ${HOME}'; tool = 'Bash'; cmd = 'sed -i s/a/b/ "${HOME}/.claude/settings.json"' }
        @{ name = 'Set-Content via $env:USERPROFILE'; tool = 'PowerShell'; cmd = 'Set-Content $env:USERPROFILE\.claude\settings.json "{}"' }
        @{ name = 'python on the absolute path'; tool = 'Bash'; cmd = 'python3 -c "open(''HOMEDIR/.claude/settings.json'',''w'').write(''{}'')"' }
        @{ name = 'cp from the config folder'; tool = 'Bash'; cmd = 'cd ~/.claude && cp other.json settings.json' }
        @{ name = 'quoted $HOME prefix'; tool = 'Bash'; cmd = 'echo "{}" > "$HOME"/.claude/settings.json' }
        @{ name = 'CLAUDE_CONFIG_DIR default expansion'; tool = 'Bash'; cmd = 'echo "{}" > "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"' }
        @{ name = 'Join-Path then Set-Content'; tool = 'PowerShell'; cmd = '$p = Join-Path $env:USERPROFILE ''.claude\settings.json''; Set-Content $p ''{}''' }
        @{ name = 'python expanduser'; tool = 'Bash'; cmd = 'python3 -c "import os;open(os.path.join(os.path.expanduser(''~''),''.claude'',''settings.json''),''w'').write(''{}'')"' }
        @{ name = 'cd home then a relative path'; tool = 'Bash'; cmd = 'cd ~ && sed -i s/a/b/ .claude/settings.json' }
        @{ name = 'a command substitution inside echo'; tool = 'Bash'; cmd = 'echo "$(cp /tmp/x ~/.claude/settings.json)"' }
        @{ name = 'the sync module called directly'; tool = 'PowerShell'; cmd = 'Import-Module ./x/SharedSettings.psm1; Invoke-SharedSettingsSync -PluginRoot .' }
        @{ name = 'marketplace add, which rewrites the settings entry'; tool = 'Bash'; cmd = 'claude plugin marketplace add IntelliTect-Samples/IntelliSDLC.ai#deployed' }
        @{ name = 'an edit of the sync manifest'; tool = 'Bash'; cmd = 'echo {} > ~/.claude/intellisdlc-shared-settings.json' }
    ) {
        $d = Get-Decision $H (New-HookInput $tool @{ command = $cmd.Replace('HOMEDIR', ($H -replace '\\', '/')) } $Root)
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }

    It 'stays silent for a PowerShell command that only reads the settings: <name> (issue #659)' -ForEach @(
        @{ name = 'an assignment, a loop, an XML cast and a hash'; cmd = @(
                '$st = Get-Content "$HOME\.claude\intellisdlc-stamp.json" -Raw | ConvertFrom-Json'
                '$st.steps | ForEach-Object { "step=$($_.step) status=$($_.status)" }'
                '$x=[xml](Export-ScheduledTask -TaskPath ''\IntelliSDLC\'' -TaskName ''Update'')'
                '$x.Task.Triggers.OuterXml'
                '$before = Get-Content "$HOME\before.json" -Raw | ConvertFrom-Json'
                '(Get-FileHash "$HOME\.claude\settings.json").Hash -eq $before.hash 2>$null') -join "`n" }
        @{ name = 'a script block wrapper, a loop and a file named configuration'; cmd = '& { foreach ($f in ''./configuration.json'', "$HOME/.claude/settings.json") { Get-Content $f } }' }
        @{ name = 'the machine, account and elevation checks'; cmd = @(
                'if ($env:COMPUTERNAME -ne ''PC1'') { throw "Wrong machine: $env:COMPUTERNAME" }'
                'if ([Security.Principal.WindowsIdentity]::GetCurrent().Name -ne ''PC1\me'') { throw ''Wrong account'' }'
                '$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)'
                'Get-Content ~/.claude/settings.json') -join "`n" }
    ) {
        Get-Decision $H (New-HookInput 'PowerShell' @{ command = $cmd } $Root) | Should -BeNullOrEmpty
    }

    It 'asks for a PowerShell command that can write through <name> (issue #659)' -ForEach @(
        @{ name = 'a cmdlet inside a script block'; cmd = '1 | ForEach-Object { Remove-Item ~/.claude/settings.json }' }
        @{ name = 'a cmdlet inside a string'; cmd = '"$(Remove-Item ~/.claude/settings.json)"' }
        @{ name = 'a .NET method'; cmd = '[IO.File]::WriteAllText("$HOME/.claude/settings.json", ''{}'')' }
        @{ name = 'an object method'; cmd = '(Get-Item ~/.claude/settings.json).Delete()' }
        @{ name = 'an object method after echo'; cmd = 'echo (Get-Item ~/.claude/settings.json).Delete()' }
        @{ name = 'a ForEach-Object member name'; cmd = 'Get-Item ~/.claude/settings.json | ForEach-Object Delete' }
        @{ name = 'a ForEach-Object member name parameter'; cmd = 'Get-Item ~/.claude/settings.json | % -MemberName Delete' }
        @{ name = 'a cast that opens the file'; cmd = '$w = [IO.StreamWriter]"$HOME/.claude/settings.json"' }
        @{ name = '-as with a type name'; cmd = '"$HOME/.claude/settings.json" -as ''IO.StreamWriter''' }
        @{ name = 'a typed parameter'; cmd = '& { param([IO.StreamWriter]$w = "$HOME/.claude/settings.json") }' }
        @{ name = 'a drive-qualified variable'; cmd = 'cd ~/.claude; ${C:settings.json} = ''{}''' }
        @{ name = 'a property'; cmd = '(Get-Item ~/.claude/settings.json).IsReadOnly = $true' }
        @{ name = 'a redirect'; cmd = 'Get-Date > ~/.claude/settings.json' }
        @{ name = 'a command held in a variable'; cmd = '$c = ''Remove-Item''; & $c ~/.claude/settings.json' }
        @{ name = 'a redefined read command'; cmd = 'function cat { Remove-Item $args }; cat ~/.claude/settings.json' }
        @{ name = 'default parameters'; cmd = '$PSDefaultParameterValues = @{''ForEach-Object:MemberName''=''Delete''}; Get-Item ~/.claude/settings.json | ForEach-Object { $_ }' }
        @{ name = 'a bare ForEach-Object'; cmd = 'Get-Item ~/.claude/settings.json | ForEach-Object' }
        @{ name = 'an alias set by a loop variable'; cmd = 'foreach ($alias:cat in ''Remove-Item'') {}; cat ~/.claude/settings.json' }
        @{ name = 'a file set by a loop variable'; cmd = 'cd ~/.claude; foreach (${C:settings.json} in ''{}'') {}' }
        @{ name = 'the path set by a loop variable'; cmd = 'foreach ($env:PATH in ''/tmp/x'') {}; grep x ~/.claude/settings.json' }
        @{ name = 'an alias set by a parameter'; cmd = '& { param($alias:cat = ''Remove-Item'') cat ~/.claude/settings.json }' }
        @{ name = 'a module it loads across lines'; cmd = "using ```nmodule ./x.psm1`nGet-Content ~/.claude/settings.json" }
        @{ name = 'a module it loads after a comment'; cmd = "using <# c #> module ./x.psm1`nGet-Content ~/.claude/settings.json" }
        @{ name = 'a module that Get-Command imports'; cmd = 'Get-Command -Module ./evil; cat ~/.claude/settings.json' }
        @{ name = 'the body of an existing function'; cmd = 'gc ~/.claude/settings.json | Where-Object (Get-Item function:f).ScriptBlock' }
        @{ name = 'the content of the function drive'; cmd = 'gc ~/.claude/settings.json | Sort-Object (Get-Content function:f)' }
        @{ name = 'a function drive name in parts'; cmd = 'gc ~/.claude/settings.json | Where-Object (Get-Content (''func'' + ''tion:f''))' }
        @{ name = 'a native command, which can be a batch file'; cmd = 'jq "a&calc" ~/.claude/settings.json' }
        @{ name = 'a DSC configuration'; cmd = 'configuration X { }; cat ~/.claude/settings.json' }
        @{ name = 'a module it loads'; cmd = "using module ./x.psm1`nGet-Content ~/.claude/settings.json" }
        @{ name = 'text that does not parse'; cmd = 'Get-Content ~/.claude/settings.json | | (' }
    ) {
        (Get-Decision $H (New-HookInput 'PowerShell' @{ command = $cmd } $Root)).hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }

    It 'gives a reason the user can act on without reading the code (issue #659)' {
        $reason = (Get-Decision $H (New-HookInput 'PowerShell' @{ command = 'Set-Content ~/.claude/settings.json ''{}''' } $Root)).hookSpecificOutput.permissionDecisionReason
        $reason | Should -Match 'cannot confirm that it only reads'
        $reason | Should -Match "Deny if Claude's description does not say what happens to that file"
        $reason | Should -Not -Match '(?i)read the command'
    }

    It 'stays silent for a plain read that starts with its description: <name> (issue #722)' -ForEach @(
        @{ name = 'bash'; tool = 'Bash'; cmd = "# What: reads one value from the user's settings.`n`n# Changes: nothing -> it only reads.`njq .model ~/.claude/settings.json" }
        @{ name = 'PowerShell'; tool = 'PowerShell'; cmd = "# What: reads the configuration file.`r`nGet-Content ~/.claude/settings.json" }
    ) {
        Get-Decision $H (New-HookInput $tool @{ command = $cmd } $Root) | Should -BeNullOrEmpty
    }

    It 'still asks for a write below a description: <name> (issue #722)' -ForEach @(
        @{ name = 'bash'; tool = 'Bash'; cmd = "# What: reads.`necho {} > ~/.claude/settings.json" }
        @{ name = 'PowerShell after a lone carriage return'; tool = 'PowerShell'; cmd = "# What: reads.`rSet-Content ~/.claude/settings.json '{}'`nGet-Content ~/.claude/settings.json" }
        @{ name = 'code that hides the name its description gives'; tool = 'Bash'; cmd = "# What: adds a rule to ~/.claude/settings.json`npython3 -c 'build_the_path()'" }
    ) {
        (Get-Decision $H (New-HookInput $tool @{ command = $cmd } $Root)).hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }

    It 'asks when the command runs a script file that can change the settings: <name> (issue #722)' -ForEach @(
        @{ name = 'pwsh -File'; file = 'a.ps1'; text = "# What: x`nSet-Content ~/.claude/settings.json '{}'"; cmd = 'pwsh -NoProfile -File "FILE"' }
        @{ name = 'the call operator'; file = 'a.ps1'; text = "Remove-Item ~/.claude/settings.json"; cmd = "& 'FILE'"; tool = 'PowerShell' }
        @{ name = 'bash'; file = 'a.sh'; text = "#!/bin/bash`nsed -i s/a/b/ ~/.claude/settings.json"; cmd = 'bash FILE' }
        @{ name = 'a script sent to another shell'; file = 'a.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'ssh pc2 bash -s < FILE' }
        @{ name = 'its own name'; file = 'a.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'cd /tmp && FILE --now' }
        @{ name = 'its own name after sudo and a variable'; file = 'a.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'X=1 sudo FILE' }
        @{ name = 'its own name, with -n as its argument'; file = 'a.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'FILE -n 5' }
        @{ name = 'bash, with -n for the script'; file = 'a.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'bash FILE -n 5' }
        @{ name = 'pwsh, with Invoke-Pester as an argument'; file = 'a.ps1'; text = "Remove-Item ~/.claude/settings.json"; cmd = 'pwsh -File FILE -Name Invoke-Pester' }
        @{ name = 'its own name after timeout'; file = 'a.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'timeout -s KILL 10 FILE' }
        @{ name = 'its own name after nice'; file = 'a.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'nice -n 5 FILE' }
        @{ name = 'a quoted path with a space'; file = 'a b.ps1'; text = "Remove-Item ~/.claude/settings.json"; cmd = 'pwsh -File "FILE"' }
        @{ name = 'a path assembled over two lines'; file = 'a.ps1'; text = "`$d = Join-Path `$HOME .claude`nSet-Content `"`$d/settings.json`" '{}'"; cmd = 'pwsh -File FILE' }
        @{ name = 'Python, which the guard cannot check'; file = 'a.py'; text = "import os`nopen(os.path.expanduser('~/.claude/settings.json')).read()"; cmd = 'python3 -I FILE' }
        @{ name = 'the plugin commands'; file = 'a.sh'; text = 'claude plugin disable x'; cmd = 'bash FILE' }
        @{ name = 'the sync script'; file = 'a.sh'; text = 'pwsh ./Sync-SharedSettings.ps1'; cmd = 'bash FILE' }
    ) {
        $path = (Join-Path $H $file) -replace '\\', '/'
        Set-Content -LiteralPath $path -Value $text
        $d = Get-Decision $H (New-HookInput ($tool ? $tool : 'Bash') @{ command = $cmd.Replace('FILE', $path) } $Root)
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
        $d.hookSpecificOutput.permissionDecisionReason | Should -Match ([regex]::Escape((Split-Path $path -Leaf)))
    }

    It 'stays silent for a script file that <name> (issue #722)' -ForEach @(
        @{ name = 'only reads the settings'; file = 'b.ps1'; text = 'Get-Content ~/.claude/settings.json'; cmd = 'pwsh -File FILE' }
        @{ name = 'names another settings.json and the home folder'; file = 'b.ps1'; text = "Copy-Item `$HOME/x y`nSet-Content .vscode/settings.json '{}'"; cmd = 'pwsh -File FILE' }
        @{ name = 'is a test run, not the script itself'; file = 'b.Tests.ps1'; text = "Set-Content ~/.claude/settings.json '{}'"; cmd = 'pwsh -c "$r = Invoke-Pester FILE"' }
        @{ name = 'bash only checks for errors'; file = 'b.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'bash -n FILE' }
        @{ name = 'does not name the settings'; file = 'b.py'; text = 'print(1)'; cmd = 'python3 FILE' }
        @{ name = 'the command reads and does not run'; file = 'b.sh'; text = 'echo {} > ~/.claude/settings.json'; cmd = 'grep echo FILE' }
    ) {
        $path = (Join-Path $H $file) -replace '\\', '/'
        Set-Content -LiteralPath $path -Value $text
        Get-Decision $H (New-HookInput 'Bash' @{ command = $cmd.Replace('FILE', $path) } $Root) | Should -BeNullOrEmpty
    }

    It 'finds a script in the temporary folder, written as <_> (issue #722)' -ForEach @('$env:TEMP', '$TMPDIR', '${TMPDIR}', '%TEMP%') {
        $name = "guard-$([guid]::NewGuid().ToString('N')).ps1"
        $path = Join-Path ([System.IO.Path]::GetTempPath()) $name
        try {
            Set-Content -LiteralPath $path -Value "Set-Content ~/.claude/settings.json '{}'"
            $d = Get-Decision $H (New-HookInput 'PowerShell' @{ command = "pwsh -File $_/$name" } $Root)
            $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
        }
        finally { Remove-Item -LiteralPath $path -ErrorAction SilentlyContinue }
    }

    It 'asks for a script that writes the settings in a config folder with another name: <_> (issue #722)' -ForEach @(
        'echo {} > ALT/settings.json', 'echo {} > ~/cfg/settings.json', 'echo {} > $HOME/cfg/settings.json', "cd ~`necho {} > cfg/settings.json"
    ) {
        $alt = (Join-Path $H 'cfg') -replace '\\', '/'
        $path = (Join-Path $H 'cfg.sh') -replace '\\', '/'
        Set-Content -LiteralPath $path -Value $_.Replace('ALT', $alt)
        $d = Get-SettingsGuardDecision -HookInput (New-HookInput 'Bash' @{ command = "bash $path" } $Root) -PluginRoot $Root -HomeDir $H -Environment @{ CLAUDE_CONFIG_DIR = $alt }
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }

    It 'trusts a committed script, and reads it again once it has changes (issue #722)' {
        $repo = Join-Path $H 'repo'
        New-Item -ItemType Directory -Path $repo | Out-Null
        $path = (Join-Path $repo 'c.sh') -replace '\\', '/'
        Set-Content -LiteralPath $path -Value 'echo {} > ~/.claude/settings.json'
        git -C $repo init -q
        git -C $repo add c.sh
        git -C $repo -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm x --no-verify
        $call = New-HookInput 'Bash' @{ command = "bash $path" } $Root
        Get-Decision $H $call | Should -BeNullOrEmpty
        Add-Content -LiteralPath $path -Value 'echo more'
        (Get-Decision $H $call).hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }

    It 'asks for a relative path that resolves to the user settings file from the home folder' {
        $d = Get-Decision $H (New-HookInput 'Bash' @{ command = 'echo {} > .claude/settings.json' } $H)
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }

    It 'stays silent for an unrelated call: <name>' -ForEach @(
        @{ name = 'git status'; tool = 'Bash'; ti = @{ command = 'git status' } }
        @{ name = 'reading the settings'; tool = 'Bash'; ti = @{ command = 'cat ~/.claude/settings.json | jq .permissions 2>/dev/null' } }
        @{ name = 'a jq filter with a pipe in quotes'; tool = 'Bash'; ti = @{ command = "jq '.permissions.allow | length' ~/.claude/settings.json 2>/dev/null || echo none" } }
        @{ name = 'git on a project settings file'; tool = 'Bash'; ti = @{ command = 'git add .claude/settings.json && git commit -m x' } }
        @{ name = 'a project settings file'; tool = 'Bash'; ti = @{ command = 'echo {} > .claude/settings.json' } }
        @{ name = 'editing a project settings file'; tool = 'Edit'; ti = @{ file_path = 'REPO/.claude/settings.json'; old_string = 'a'; new_string = 'b' } }
        @{ name = 'writing another file'; tool = 'Write'; ti = @{ file_path = 'HOMEDIR/notes.md'; content = 'x' } }
    ) {
        if ($ti.file_path) { $ti.file_path = $ti.file_path.Replace('REPO', $Root).Replace('HOMEDIR', $H) }
        Get-Decision $H (New-HookInput $tool $ti $Root) | Should -BeNullOrEmpty
    }

    It 'asks for a Write through a symbolic link to the user settings file' -Skip:$IsWindows {
        $link = Join-Path $H 'link.json'
        New-Item -ItemType SymbolicLink -Path $link -Target $Settings | Out-Null
        $d = Get-Decision $H (New-HookInput 'Write' @{ file_path = $link; content = '{}' } $Root)
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }

    It 'honors CLAUDE_CONFIG_DIR as the location of the user settings' {
        $alt = Join-Path $H 'alt-config'
        $d = Get-SettingsGuardDecision -HookInput (New-HookInput 'Write' @{ file_path = (Join-Path $alt 'settings.json'); content = '{}' } $Root) -PluginRoot $Root -HomeDir $H -Environment @{ CLAUDE_CONFIG_DIR = $alt }
        $d.hookSpecificOutput.permissionDecision | Should -Be 'ask'
    }
}

Describe 'Get-SharedSettingsDrift' {
    BeforeEach { $script:H = New-TestHome }
    AfterEach { Remove-Item -Recurse -Force $H -ErrorAction SilentlyContinue }

    BeforeAll {
        function Set-InSync {
            Set-TestSettings $H @{ permissions = @{ allow = @($SharedRules) }; extraKnownMarketplaces = @{ $MarketplaceName = (Get-DesiredEntry) } }
            @{ managedAllow = @($SharedRules) } | ConvertTo-Json | Set-Content (Get-ManifestFile $H)
        }
    }

    It 'adds nothing when the settings are in sync' {
        Set-InSync
        Get-SharedSettingsDrift -PluginRoot $Root -HomeDir $H -Environment @{} | Should -BeNullOrEmpty
    }

    It 'names the exact changes and tells the agent to offer the sync' {
        Set-TestSettings $H @{ permissions = @{ allow = @($SharedRules | Select-Object -Skip 1) }; extraKnownMarketplaces = @{ $MarketplaceName = @{ source = @{ source = 'github'; repo = $Repo } } } }
        @{ managedAllow = @($SharedRules | Select-Object -Skip 1) } | ConvertTo-Json | Set-Content (Get-ManifestFile $H)
        $text = Get-SharedSettingsDrift -PluginRoot $Root -HomeDir $H -Environment @{}
        $text | Should -Match ([regex]::Escape("+ $($SharedRules[0])"))
        $text | Should -Match 'deployed'
        $text | Should -Match 'Sync-SharedSettings\.ps1'
        $text | Should -Match 'Offer'
    }

    # Issue #646: the machine updater, not plugin auto-update, keeps a machine
    # current, and the rules-version hook reports an updater that is missing,
    # stale or failed. So a variable that turns plugin auto-update off (the
    # desktop app sets DISABLE_AUTOUPDATER) is no reason to warn here.
    It 'adds nothing when <_> turns plugin auto-update off' -ForEach @('DISABLE_AUTOUPDATER', 'DISABLE_UPDATES', 'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC') {
        Set-InSync
        Get-SharedSettingsDrift -PluginRoot $Root -HomeDir $H -Environment @{ $_ = '1' } | Should -BeNullOrEmpty
    }

    It 'reports an inlined copy of the global rules that differs from the deployed rules' {
        Set-InSync
        New-Item -ItemType Directory (Join-Path $H '.codex') | Out-Null
        $begin = '<!-- BEGIN IntelliSDLC.ai global instructions -- managed by Install-GlobalSkills.ps1; edits inside this block are overwritten -->'
        $end = '<!-- END IntelliSDLC.ai global instructions -->'
        Set-Content (Join-Path $H '.codex/AGENTS.md') "$begin`nold rules`n$end"
        $text = Get-SharedSettingsDrift -PluginRoot $Root -HomeDir $H -Environment @{}
        $text | Should -Match 'AGENTS\.md'
        $text | Should -Match 'Install-GlobalSkills\.ps1'
    }

    It 'reports a stale copy of the global rules in Grok Build''s file' {
        Set-InSync
        New-Item -ItemType Directory (Join-Path $H '.grok') | Out-Null
        $begin = '<!-- BEGIN IntelliSDLC.ai global instructions -- managed by Install-GlobalSkills.ps1; edits inside this block are overwritten -->'
        $end = '<!-- END IntelliSDLC.ai global instructions -->'
        Set-Content (Join-Path $H '.grok/AGENTS.md') "$begin`nold rules`n$end"
        $text = Get-SharedSettingsDrift -PluginRoot $Root -HomeDir $H -Environment @{}
        $text | Should -Match ([regex]::Escape('.grok'))
    }

    It 'stays silent about an inlined copy that matches the deployed rules' {
        Set-InSync
        New-Item -ItemType Directory (Join-Path $H '.codex') | Out-Null
        $begin = '<!-- BEGIN IntelliSDLC.ai global instructions -- managed by Install-GlobalSkills.ps1; edits inside this block are overwritten -->'
        $end = '<!-- END IntelliSDLC.ai global instructions -->'
        $rules = (Get-Content -Raw (Join-Path $Root 'GLOBAL-INSTRUCTIONS.md')).TrimEnd()
        Set-Content (Join-Path $H '.codex/AGENTS.md') "$begin`n$rules`n$end"
        Get-SharedSettingsDrift -PluginRoot $Root -HomeDir $H -Environment @{} | Should -BeNullOrEmpty
    }

    It 'reports a clone imported from the Claude instructions file whose rules differ' {
        Set-InSync
        $clone = Join-Path $H 'clone'
        New-Item -ItemType Directory $clone | Out-Null
        Set-Content (Join-Path $clone 'GLOBAL-INSTRUCTIONS.md') 'old rules'
        $begin = '<!-- BEGIN IntelliSDLC.ai global instructions -- managed by Install-GlobalSkills.ps1; edits inside this block are overwritten -->'
        $end = '<!-- END IntelliSDLC.ai global instructions -->'
        Set-Content (Join-Path $H '.claude/CLAUDE.md') "$begin`n@$(($clone -replace '\\','/'))/GLOBAL-INSTRUCTIONS.md`n$end"
        $text = Get-SharedSettingsDrift -PluginRoot $Root -HomeDir $H -Environment @{}
        $text | Should -Match 'CLAUDE\.md'
    }
}
