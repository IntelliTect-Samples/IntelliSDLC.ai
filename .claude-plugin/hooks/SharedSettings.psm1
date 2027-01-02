#Requires -Version 7.3

<#
    Keep the shared rules in sync on every machine (issue #621).

    The plugin ships this module with two hooks and the sync script:

      Sync-SharedSettings.ps1      Invoke-SharedSettingsSync: adds the shared
                                   allow rules to the user settings, removes
                                   the ones an earlier sync added that the
                                   shared list dropped, and makes the
                                   marketplace follow the `deployed` branch
                                   with autoUpdate on.
      Guard-UserSettings.ps1       PreToolUse: Get-SettingsGuardDecision
                                   returns "ask" for any call that writes the
                                   user settings, with the changes in the reason.
      Show-SharedSettingsDrift.ps1 SessionStart: Get-SharedSettingsDrift tells
                                   the agent what the sync would change.

    The shared allow rules are this repository's own .claude/settings.json
    `permissions.allow`. The sync records the rules it manages in a manifest
    next to the user settings, so it never touches the user's own rules.
#>

Set-StrictMode -Version Latest

# Marks the sync script, so the guard also recognizes a renamed copy of it.
$script:SyncMarker = 'intellisdlc-shared-settings-sync'
$script:ManifestName = 'intellisdlc-shared-settings.json'
$script:DeployBranch = 'deployed'
$script:BlockBegin = '<!-- BEGIN IntelliSDLC.ai global instructions -- managed by Install-GlobalSkills.ps1; edits inside this block are overwritten -->'
$script:BlockEnd = '<!-- END IntelliSDLC.ai global instructions -->'
# Claude Code commands that change the plugin or marketplace entries in the user settings.
$script:PluginCommand = '(?i)\bclaude(\.exe|\.cmd)?\s+plugins?\s+(marketplace\s+(add|remove|rm)|install|i|uninstall|remove|enable|disable)\b'
$script:EnvNames = @('HOME', 'USERPROFILE', 'CLAUDE_CONFIG_DIR')

# Bash commands that only read. A call that names the user settings is allowed
# through silently only when every command in it is one of these and nothing
# is redirected into a file.
$script:ReadOnlyCommands = @(
    'cat', 'head', 'tail', 'less', 'more', 'grep', 'egrep', 'rg', 'jq', 'wc', 'diff', 'stat', 'ls', 'test',
    'file', 'cd', 'pushd', 'popd', 'echo', 'printf', 'sort', 'uniq',
    'type', 'gc', 'get-content', 'select-string', 'sls', 'test-path', 'get-item', 'get-childitem',
    'convertfrom-json', 'convertto-json', 'select-object', 'where-object', 'format-list', 'out-string',
    'write-output', 'set-location', 'push-location', 'pop-location', 'measure-object'
)

# What a PowerShell command may use and still count as reading only (issue #659).
# Anything not listed makes the guard ask, so a new cmdlet, type or method is
# asked about until someone adds it here.
$script:ReadOnlyPowerShellCommands = @(
    'get-content', 'gc', 'cat', 'type', 'select-string', 'sls', 'test-path', 'resolve-path',
    'get-item', 'gi', 'get-itemproperty', 'gp', 'get-itempropertyvalue', 'gpv', 'get-childitem', 'gci', 'dir', 'ls',
    'get-filehash', 'get-date', 'get-location', 'pwd', 'get-member', 'get-process', 'get-service',
    'get-scheduledtask', 'get-scheduledtaskinfo', 'export-scheduledtask',
    'convertfrom-json', 'convertto-json', 'join-path', 'split-path', 'compare-object',
    'select-object', 'select', 'where-object', 'where', '?', 'foreach-object', 'foreach', '%',
    'sort-object', 'group-object', 'measure-object', 'format-list', 'fl', 'format-table', 'ft',
    'out-string', 'out-null', 'out-host', 'write-output', 'write-host', 'write-warning', 'write-verbose', 'write-error', 'echo',
    'set-location', 'cd', 'push-location', 'pushd', 'pop-location', 'popd'
)
$script:ReadOnlyTypes = @(
    'xml', 'string', 'int', 'long', 'double', 'bool', 'datetime', 'array', 'hashtable', 'ordered', 'pscustomobject', 'void',
    'environment', 'security.principal.windowsidentity', 'security.principal.windowsprincipal',
    'security.principal.windowsbuiltinrole'
)
$script:ReadOnlyMethods = @(
    'getcurrent', 'isinrole', 'tostring', 'trim', 'trimstart', 'trimend', 'substring', 'split',
    'contains', 'startswith', 'endswith', 'indexof', 'tolower', 'toupper', 'tolowerinvariant', 'toupperinvariant'
)

function Get-CurrentEnvironment {
    <# The environment variables this module reads, from the current process. #>
    $result = @{}
    foreach ($name in $script:EnvNames) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ($value) { $result[$name] = $value }
    }
    return $result
}

function Get-UserHome {
    <# The home folder as Claude Code resolves it: USERPROFILE on Windows, HOME elsewhere. #>
    param([hashtable]$Environment = (Get-CurrentEnvironment))
    $candidate = if ($IsWindows) { $Environment['USERPROFILE'] } else { $Environment['HOME'] }
    if (-not $candidate) { $candidate = $HOME }
    return $candidate
}

function Get-ClaudeConfigDir {
    <# Claude Code's user configuration folder: CLAUDE_CONFIG_DIR, or ~/.claude. #>
    param(
        [Parameter(Mandatory)][string]$HomeDir,
        [hashtable]$Environment = (Get-CurrentEnvironment)
    )
    if ($Environment['CLAUDE_CONFIG_DIR']) { return [System.IO.Path]::GetFullPath($Environment['CLAUDE_CONFIG_DIR']) }
    return [System.IO.Path]::GetFullPath((Join-Path $HomeDir '.claude'))
}

function ConvertFrom-JsonText {
    <#
        JSON text as an ordered hashtable, with date-like strings kept as
        strings (-DateKind String, PowerShell 7.5+), so a round trip leaves
        values it does not own exactly as they were. -ForWrite refuses an
        older PowerShell, which would rewrite such strings.
    #>
    param([Parameter(Mandatory)][string]$Text, [switch]$ForWrite)
    if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) {
        return ($Text | ConvertFrom-Json -AsHashtable -DateKind String -ErrorAction Stop)
    }
    if ($ForWrite) { throw 'The shared-settings sync needs PowerShell 7.5 or later, so it can keep date-like values in your settings unchanged.' }
    return ($Text | ConvertFrom-Json -AsHashtable -ErrorAction Stop)
}

function Read-JsonFile {
    <# A JSON file as an ordered hashtable; an empty one when the file is missing or blank. Invalid JSON throws. #>
    param([Parameter(Mandatory)][string]$Path, [switch]$ForWrite)
    if (-not (Test-Path -LiteralPath $Path)) { return [ordered]@{} }
    $text = Get-Content -LiteralPath $Path -Raw
    if ([string]::IsNullOrWhiteSpace($text)) { return [ordered]@{} }
    $value = ConvertFrom-JsonText -Text $text -ForWrite:$ForWrite
    if ($value -isnot [System.Collections.IDictionary]) { throw "'$Path' does not hold a JSON object." }
    return $value
}

function ConvertTo-JsonText {
    param([Parameter(Mandatory)]$Value)
    return (($Value | ConvertTo-Json -Depth 100) -replace "`r`n", "`n") + "`n"
}

function Write-Utf8NoBom {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $encoding = [System.Text.UTF8Encoding]::new($false)
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType) { [System.IO.File]::WriteAllText($Path, $Text, $encoding); return }
    # Write a temp file and move it into place, so an interrupted write cannot truncate the settings.
    $temp = "$Path.tmp-$PID"
    [System.IO.File]::WriteAllText($temp, $Text, $encoding)
    if (-not $IsWindows) {
        # Keep the file's permissions (settings can hold tokens); a new file is private to the user.
        $mode = if ($item) { [System.IO.File]::GetUnixFileMode($Path) } else { [System.IO.UnixFileMode]'UserRead, UserWrite' }
        [System.IO.File]::SetUnixFileMode($temp, $mode)
    }
    [System.IO.File]::Move($temp, $Path, $true)
}

function Get-SharedSource {
    <# What the plugin at $PluginRoot shares: its allow rules, its marketplace name and its GitHub repository. #>
    param([Parameter(Mandatory)][string]$PluginRoot)
    $shared = Read-JsonFile (Join-Path $PluginRoot '.claude/settings.json')
    $rules = @()
    if ($shared['permissions'] -is [System.Collections.IDictionary] -and $shared['permissions']['allow']) {
        $rules = @($shared['permissions']['allow'] | Select-Object -Unique)
    }
    $marketplace = Read-JsonFile (Join-Path $PluginRoot '.claude-plugin/marketplace.json')
    $plugin = Read-JsonFile (Join-Path $PluginRoot '.claude-plugin/plugin.json')
    $repo = ([string]$plugin['repository']) -replace '^https://github\.com/', '' -replace '\.git$', '' -replace '/$', ''
    [pscustomobject]@{ Rules = $rules; MarketplaceName = [string]$marketplace['name']; Repo = $repo }
}

function Get-AllowList {
    param([System.Collections.IDictionary]$Settings)
    if ($Settings['permissions'] -is [System.Collections.IDictionary] -and $Settings['permissions']['allow']) {
        return @($Settings['permissions']['allow'])
    }
    return @()
}

function Get-MarketplaceState {
    <# How the user's marketplace entry differs from: follow `deployed` on $Repo with autoUpdate on. #>
    param([System.Collections.IDictionary]$Settings, [string]$Name, [string]$Repo)
    $entry = $null
    if ($Settings['extraKnownMarketplaces'] -is [System.Collections.IDictionary]) { $entry = $Settings['extraKnownMarketplaces'][$Name] }
    $source = if ($entry -is [System.Collections.IDictionary]) { $entry['source'] }
    $sourceOk = $source -is [System.Collections.IDictionary] -and
        $source['source'] -eq 'github' -and $source['repo'] -eq $Repo -and $source['ref'] -eq $script:DeployBranch
    $autoOk = $entry -is [System.Collections.IDictionary] -and $entry['autoUpdate'] -eq $true
    [pscustomobject]@{
        Name          = $Name
        Repo          = $Repo
        Current       = $entry
        SourceChanged = -not $sourceOk
        Changed       = -not ($sourceOk -and $autoOk)
    }
}

function Get-SharedSettingsPlan {
    <#
        What a sync would change in the user settings, without changing anything.

        First run (no manifest): shared rules already present are adopted --
        recorded as managed -- and the missing ones are added. Later runs add
        the missing shared rules and remove the managed rules the shared list
        no longer has. A rule the sync did not add is the user's own and is
        never removed.
    #>
    param(
        [Parameter(Mandatory)][string]$PluginRoot,
        [string]$HomeDir,
        [hashtable]$Environment = (Get-CurrentEnvironment)
    )
    if (-not $HomeDir) { $HomeDir = Get-UserHome -Environment $Environment }
    $configDir = Get-ClaudeConfigDir -HomeDir $HomeDir -Environment $Environment
    $settingsPath = Join-Path $configDir 'settings.json'
    $manifestPath = Join-Path $configDir $script:ManifestName
    $source = Get-SharedSource -PluginRoot $PluginRoot
    $settings = Read-JsonFile $settingsPath
    $current = @(Get-AllowList $settings)
    $shared = @($source.Rules)

    $manifestExists = Test-Path -LiteralPath $manifestPath
    $previous = @()
    $registrationPending = $false
    if ($manifestExists) {
        $manifest = Read-JsonFile $manifestPath
        if ($manifest['managedAllow']) { $previous = @($manifest['managedAllow']) }
        $registrationPending = $manifest['marketplaceRegistered'] -eq $false
    }

    $add = @($shared | Where-Object { $_ -cnotin $current })
    if ($manifestExists) {
        $adopt = @()
        $remove = @($previous | Where-Object { $_ -cnotin $shared -and $_ -cin $current })
        $managed = @($shared | Where-Object { $_ -cin $previous -or $_ -cin $add })
    }
    else {
        $adopt = @($shared | Where-Object { $_ -cin $current })
        $remove = @()
        $managed = $shared
    }
    $manifestChanged = -not $manifestExists -or (($previous -join "`n") -cne ($managed -join "`n"))
    $marketplace = Get-MarketplaceState -Settings $settings -Name $source.MarketplaceName -Repo $source.Repo
    if ($registrationPending) {
        # An earlier sync wrote the entry but could not register the marketplace again with the CLI: try again.
        $marketplace.SourceChanged = $true
        $marketplace.Changed = $true
    }

    [pscustomobject]@{
        SettingsPath    = $settingsPath
        ManifestPath    = $manifestPath
        Add             = $add
        Remove          = $remove
        Adopt           = $adopt
        Managed         = $managed
        Marketplace     = $marketplace
        SettingsChanged = ($add.Count -gt 0 -or $remove.Count -gt 0 -or $marketplace.Changed)
        HasChanges      = ($add.Count -gt 0 -or $remove.Count -gt 0 -or $marketplace.Changed -or $manifestChanged)
    }
}

function Format-SharedSettingsPlan {
    <# The plan as lines a person reads: one line per rule added or removed, and the marketplace change. #>
    param([Parameter(Mandatory)]$Plan)
    if (-not $Plan.HasChanges) { return @("Shared settings are already in sync: $($Plan.SettingsPath)") }
    $lines = @("Changes to $($Plan.SettingsPath):")
    foreach ($rule in $Plan.Add) { $lines += "  + $rule" }
    foreach ($rule in $Plan.Remove) { $lines += "  - $rule" }
    if ($Plan.Adopt.Count -gt 0) {
        $lines += "  = adopt $($Plan.Adopt.Count) rules already present as shared rules (a later sync removes them if the shared list drops them)"
    }
    $m = $Plan.Marketplace
    if ($m.Changed) {
        $now = if ($null -eq $m.Current) { 'not set' } else { ($m.Current | ConvertTo-Json -Depth 10 -Compress) }
        $lines += "  ~ marketplace $($m.Name): follow the '$script:DeployBranch' branch of $($m.Repo) with autoUpdate on (now: $now)"
    }
    if ($Plan.Add.Count -eq 0 -and $Plan.Remove.Count -eq 0 -and $Plan.Adopt.Count -eq 0 -and -not $m.Changed) {
        $lines += "  = update the record of managed rules in $($Plan.ManifestPath)"
    }
    return $lines
}

function Set-MarketplaceEntry {
    <# Point the entry at `deployed` with autoUpdate on, keeping any other keys it has. #>
    param([System.Collections.IDictionary]$Settings, $Marketplace)
    if ($Settings['extraKnownMarketplaces'] -isnot [System.Collections.IDictionary]) { $Settings['extraKnownMarketplaces'] = [ordered]@{} }
    $entry = $Settings['extraKnownMarketplaces'][$Marketplace.Name]
    if ($entry -isnot [System.Collections.IDictionary]) { $entry = [ordered]@{} }
    $entry['source'] = [ordered]@{ source = 'github'; repo = $Marketplace.Repo; ref = $script:DeployBranch }
    $entry['autoUpdate'] = $true
    $Settings['extraKnownMarketplaces'][$Marketplace.Name] = $entry
}

function Invoke-SharedSettingsSync {
    <#
        Apply the plan: back up, write the user settings (UTF-8, no BOM), make
        the marketplace follow `deployed`, record the managed rules, and print
        what changed. Writes nothing when everything is in sync.

        The Claude Code CLI quirk (issue #621 item 1): once the entry has a
        `ref`, the marketplace must be registered again with
        `claude plugin marketplace add <repo>#deployed`, which rewrites the
        entry WITHOUT autoUpdate. So the entry is set, the CLI runs, and the
        entry is set again.
    #>
    param(
        [Parameter(Mandatory)][string]$PluginRoot,
        [string]$HomeDir,
        [hashtable]$Environment = (Get-CurrentEnvironment)
    )
    $plan = Get-SharedSettingsPlan -PluginRoot $PluginRoot -HomeDir $HomeDir -Environment $Environment
    Format-SharedSettingsPlan -Plan $plan | Write-Output
    if (-not $plan.HasChanges) { return }
    $failure = $null

    if ($plan.SettingsChanged) {
        $settings = Read-JsonFile $plan.SettingsPath -ForWrite
        if (Test-Path -LiteralPath $plan.SettingsPath) {
            $backup = "$($plan.SettingsPath).bak-$((Get-Date).ToString('yyyyMMdd-HHmmss'))"
            Copy-Item -LiteralPath $plan.SettingsPath -Destination $backup
            Write-Output "Backup: $backup"
        }
        if ($settings['permissions'] -isnot [System.Collections.IDictionary]) { $settings['permissions'] = [ordered]@{} }
        $allow = @(Get-AllowList $settings | Where-Object { $_ -cnotin $plan.Remove }) + @($plan.Add)
        $settings['permissions']['allow'] = [object[]]$allow
        if ($plan.Marketplace.Changed) { Set-MarketplaceEntry -Settings $settings -Marketplace $plan.Marketplace }
        Write-Utf8NoBom -Path $plan.SettingsPath -Text (ConvertTo-JsonText $settings)

        if ($plan.Marketplace.SourceChanged) {
            $target = "$($plan.Marketplace.Repo)#$script:DeployBranch"
            $claude = Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $claude) {
                $failure = "The claude CLI is not on PATH, so the marketplace was not registered again (claude plugin marketplace add $target)."
            }
            else {
                $output = & $claude.Source plugin marketplace add $target 2>&1
                if ($LASTEXITCODE -ne 0) {
                    $failure = "claude plugin marketplace add $target exited $LASTEXITCODE`: $($output -join ' ')"
                }
                # The CLI rewrites the entry without autoUpdate, whether or not it succeeded: set it again.
                $after = Read-JsonFile $plan.SettingsPath -ForWrite
                $state = Get-MarketplaceState -Settings $after -Name $plan.Marketplace.Name -Repo $plan.Marketplace.Repo
                if ($state.Changed) {
                    Set-MarketplaceEntry -Settings $after -Marketplace $plan.Marketplace
                    Write-Utf8NoBom -Path $plan.SettingsPath -Text (ConvertTo-JsonText $after)
                }
                if (-not $failure) { Write-Output "Registered the marketplace again: claude plugin marketplace add $target" }
            }
        }
    }

    $manifest = [ordered]@{
        managedAllow = [object[]]$plan.Managed
        source       = "$($plan.Marketplace.Repo)#$script:DeployBranch"
        updated      = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    }
    if ($failure) { $manifest['marketplaceRegistered'] = $false }
    Write-Utf8NoBom -Path $plan.ManifestPath -Text (ConvertTo-JsonText $manifest)
    if ($failure) { throw "$failure The allow rules were synced. Run the sync again to retry the marketplace." }
    Write-Output 'Done. New permission rules apply to new sessions; the marketplace change applies at the next launch or /reload-plugins.'
}

# ---------------------------------------------------------------------------
# The PreToolUse guard
# ---------------------------------------------------------------------------

function Resolve-FinalPath {
    <# The full path, through any symbolic link. #>
    param([string]$Path)
    $full = [System.IO.Path]::GetFullPath($Path)
    try {
        $target = [System.IO.File]::ResolveLinkTarget($full, $true)
        if ($target) { return $target.FullName }
    }
    catch { }
    return $full
}

function Test-SamePath {
    param([string]$A, [string]$B)
    if (-not $A -or -not $B) { return $false }
    $na = ((Resolve-FinalPath $A) -replace '\\', '/').TrimEnd('/')
    $nb = ((Resolve-FinalPath $B) -replace '\\', '/').TrimEnd('/')
    return [string]::Equals($na, $nb, [System.StringComparison]::OrdinalIgnoreCase)
}

function Resolve-CommandPath {
    <# Expand the home and config-folder spellings a shell understands, then resolve against $Cwd. #>
    param([string]$Token, [string]$HomeDir, [string]$ConfigDir, [string]$Cwd)
    $t = $Token.Trim()
    $configVars = '\$\{CLAUDE_CONFIG_DIR\}|\$CLAUDE_CONFIG_DIR|\$env:CLAUDE_CONFIG_DIR|%CLAUDE_CONFIG_DIR%'
    $homeVars = '\$\{HOME\}|\$HOME|\$env:HOME|\$env:USERPROFILE|%USERPROFILE%|~'
    if ($t -match "^(?i:$configVars)") { $t = $ConfigDir + $t.Substring($Matches[0].Length) }
    elseif ($t -match "^(?i:$homeVars)(?=$|[\\/])") { $t = $HomeDir + $t.Substring($Matches[0].Length) }
    elseif ($t -match '^(?i:\$\{?(env:)?(TEMP|TMP|TMPDIR)\}?|%(TEMP|TMP)%)(?=$|[\\/])') {
        $t = [System.IO.Path]::GetTempPath().TrimEnd('/', '\') + $t.Substring($Matches[0].Length)
    }
    $t = $t -replace '\\', '/'
    # Git Bash spells C:\Users as /c/Users.
    if ($IsWindows -and $t -match '^/([a-zA-Z])(/|$)') { $t = "$($Matches[1]):/" + $t.Substring(3) }
    if (-not [System.IO.Path]::IsPathRooted($t)) {
        if (-not $Cwd) { return $null }
        $t = Join-Path $Cwd $t
    }
    try { return [System.IO.Path]::GetFullPath($t) } catch { return $null }
}

function Get-PathTokens {
    <# Every word in a command that ends with $Suffix -- a path as the shell sees it, quotes removed. #>
    param([string]$Command, [string]$SuffixPattern)
    [regex]::Matches($Command, "[^\s'`"``;|&<>()=,]*$SuffixPattern(?=$|[\s'`"``;|&<>()=,])", 'IgnoreCase') | ForEach-Object Value
}

function Test-ReadOnlyCommand {
    <# True when every command in $Command only reads and nothing is redirected into a file. #>
    param([string]$Command)
    # A command substitution can run anything, even inside echo.
    if ($Command -match '\$\(|`') { return $false }
    # Quoted text is data (a jq filter, a pattern), not pipes or redirects.
    $c = $Command -replace "'[^']*'", "''" -replace '"[^"]*"', '""'
    $c = $c -replace '\d?>\s*/dev/null', '' -replace '\d?>\s*\$null', '' -replace '\*>\s*\$null', '' -replace '\d?>&\d', ''
    if ($c -match '>') { return $false }
    foreach ($segment in ($c -split '\|\||&&|[|;\n]')) {
        $words = @($segment.Trim() -split '\s+' | Where-Object { $_ })
        if ($words.Count -eq 0) { continue }
        $name = ($words[0] -replace '^[&.]$', '').ToLowerInvariant()
        if (-not $name -and $words.Count -gt 1) { $name = $words[1].ToLowerInvariant() }
        if ($name -notin $script:ReadOnlyCommands) { return $false }
    }
    return $true
}

function Test-ReadOnlyPowerShellCommand {
    <#
        True when a PowerShell command only reads. Parses the command, so an
        assignment, a loop or `throw` does not hide a read (issue #659), and
        returns $false for everything it does not recognize.
    #>
    param([string]$Command)
    # Parsing `configuration` loads the DSC module, so never parse it. A path
    # such as ./configuration.json is one token, and not the keyword.
    if ($Command -match '(?i)(?<![\w./\\-])configuration(?![\w./\\-])') { return $false }
    # The function: drive hands out script blocks from outside the command, and
    # many cmdlets run one they are given. Joined text catches 'func' + 'tion:f'.
    if (($Command -replace '[`''"+()\s]', '') -match '(?i)function:') { return $false }
    # Default parameters can turn a listed command into another one.
    if ($Command -match '(?i)PSDefaultParameterValues') { return $false }
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Command, [ref]$null, [ref]$errors)
    if ($errors) { return $false }
    foreach ($node in $ast.FindAll({ $true }, $true)) {
        $safe = switch ($node.GetType().Name) {
            'CommandAst' { Test-ReadOnlyCommandAst -Node $node; break }
            'FileRedirectionAst' { $node.Location.Extent.Text -eq '$null'; break }
            # A cast can construct an object, and [IO.StreamWriter]'path' truncates a file.
            { $_ -in 'TypeConstraintAst', 'TypeExpressionAst' } {
                ($node.TypeName.FullName -replace '^System\.', '') -in $script:ReadOnlyTypes; break
            }
            'InvokeMemberExpressionAst' {
                $node.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                $node.Member.Value -in $script:ReadOnlyMethods; break
            }
            # ${C:\file}, $alias:cat and $function:cat reach files and commands.
            'VariableExpressionAst' { -not $node.VariablePath.IsDriveQualified -or $node.VariablePath.DriveName -eq 'env'; break }
            'ForEachStatementAst' { Test-PlainVariable -Node $node.Variable; break }
            'ParameterAst' { Test-PlainVariable -Node $node.Name; break }
            # A script block read from an existing function cannot be checked.
            'MemberExpressionAst' { $node.Member.Extent.Text -notmatch 'ScriptBlock'; break }
            'AssignmentStatementAst' { Test-PlainVariable -Node $node.Left; break }
            'UnaryExpressionAst' { $node.TokenKind -notmatch 'PlusPlus|MinusMinus' -or (Test-PlainVariable -Node $node.Child); break }
            # `-as` casts too, and takes the type as text.
            'BinaryExpressionAst' { $node.Operator -ne 'As'; break }
            { $_ -in 'TypeDefinitionAst', 'AttributeAst', 'DynamicKeywordStatementAst', 'UsingStatementAst', 'ConfigurationDefinitionAst' } { $false; break }
            default { $true }
        }
        if (-not $safe) { return $false }
    }
    return $true
}

function Test-PlainVariable {
    <# True for $x and [type]$x. A property, or a drive-qualified name such as ${C:\file}, can write outside the session. #>
    param($Node)
    if ($Node -is [System.Management.Automation.Language.ConvertExpressionAst]) { $Node = $Node.Child }
    $Node -is [System.Management.Automation.Language.VariableExpressionAst] -and -not $Node.VariablePath.IsDriveQualified
}

function Test-ReadOnlyCommandAst {
    param([System.Management.Automation.Language.CommandAst]$Node)
    # `& { ... }` runs a script block whose content is checked with the rest.
    if ($Node.CommandElements[0] -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) { return $true }
    $name = $Node.GetCommandName()
    if (-not $name -or $name -notin $script:ReadOnlyPowerShellCommands) { return $false }
    if ($name -in 'foreach-object', 'foreach', '%') {
        # `ForEach-Object Delete` calls the method; only script blocks can be checked.
        if ($Node.CommandElements.Count -lt 2) { return $false }
        foreach ($element in ($Node.CommandElements | Select-Object -Skip 1)) {
            $value = $element
            if ($element -is [System.Management.Automation.Language.CommandParameterAst]) {
                if ($element.ParameterName -notin 'Process', 'Begin', 'End') { return $false }
                if (-not $element.Argument) { continue }
                $value = $element.Argument
            }
            if ($value -isnot [System.Management.Automation.Language.ScriptBlockExpressionAst]) { return $false }
        }
    }
    return $true
}

function Test-ReadOnlyText {
    <# True when the text, in the language of $Tool, only reads. Any other language cannot be checked. #>
    param([string]$Text, [string]$Tool)
    switch ($Tool) {
        'PowerShell' { return Test-ReadOnlyPowerShellCommand -Command $Text }
        'Bash' { return Test-ReadOnlyCommand -Command $Text }
        default { return $false }
    }
}

function Remove-LeadingComment {
    <#
        The command without the comment lines above its first line of code. They
        hold the description for the user (issue #680) and never run, so they
        must not make a plain read look like something else (issue #722).
    #>
    param([string]$Command, [string]$Tool)
    # PowerShell also ends a line at a lone carriage return; bash does not.
    $text = if ($Tool -eq 'PowerShell') { '[^\r\n]*(?:\r\n|\r|\n)' } else { '[^\n]*\n' }
    return $Command -replace "\A(?:[ \t]*#$text|[ \t\r]*\n)+", ''
}

function Get-RunScriptFile {
    <#
        The script files that a command runs, by name or through an
        interpreter, as full paths. It knows the common forms only: not a path
        in a variable, a script without a suffix, or a script that runs another.
    #>
    param([string]$Command, [string]$Cwd, [string]$HomeDir, [string]$ConfigDir)
    $suffix = '\.(?:ps1|sh|bash|zsh|py|js|mjs|cjs|ts|rb|pl|cmd|bat)'
    $interpreter = '(?i)(?:^|[\s/\\''"])(?:pwsh|powershell|bash|sh|zsh|python[\d.]*|py|node|bun|deno|ruby|perl|cmd|source|uv|npx|tsx)(?:\.exe)?[''"]?(?=\s)'
    # What can stand before a script that runs by its own name.
    $prefix = '^(?:[\s&.(]+(?=[\s''"$%~\w/\\])|(?:sudo|nohup|time|exec|env|then|do|else|[!{]|(?:timeout|nice)(?:\s+-\S+)*(?:\s+[A-Z]*\d\S*|\s+[A-Z]+(?=\s+\d))*)\s+|\w+=\S*\s+)+'
    foreach ($segment in ($Command -split '\|\||&&|[|;\n]')) {
        # A test run or a syntax check does not do what the script does.
        # Both count only as the command itself, not as an argument or a file name.
        if ($segment -match '(?i)(?:^\s*|\s-(?:c|Command)\s+["'']?\s*)(?:\$\w+\s*=\s*)?Invoke-Pester\b|^\s*(?:[\w./]*/)?(?:bash|sh|zsh)\s+-n\s') { continue }
        $start = ($segment -replace $prefix, '').TrimStart('"', "'")
        $quoted = [regex]::Matches($segment, "`"([^`"]*$suffix)`"|'([^']*$suffix)'", 'IgnoreCase') | ForEach-Object { $_.Groups[1].Value + $_.Groups[2].Value }
        foreach ($token in (@($quoted) + @(Get-PathTokens -Command $segment -SuffixPattern $suffix) | Where-Object { $_ } | Select-Object -Unique)) {
            if ($segment -notmatch $interpreter -and -not $start.TrimStart('.', '/', '\').StartsWith($token.TrimStart('.', '/', '\'))) { continue }
            $path = Resolve-CommandPath -Token $token -HomeDir $HomeDir -ConfigDir $ConfigDir -Cwd $Cwd
            if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) { $path }
        }
    }
}

function Get-ScriptText {
    <# The first megabyte of a script file, so that a large file cannot stall the prompt. #>
    param([string]$Path)
    $reader = [System.IO.StreamReader]::new($Path)
    try {
        $buffer = [char[]]::new(1MB)
        return [string]::new($buffer, 0, $reader.ReadBlock($buffer, 0, $buffer.Length))
    }
    finally { $reader.Dispose() }
}

function Test-CommittedFile {
    <#
        True when git tracks the file and it has no changes. A project's own
        script is then not asked about on every run. This does not prove a
        review: a commit on a branch counts too.
    #>
    param([string]$Path)
    if (-not (Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) { return $false }
    $dir = Split-Path -Parent $Path
    # The repository's own configuration must not make git start a program here.
    $git = '-C', $dir, '-c', 'core.fsmonitor=false'
    & git @git ls-files --error-unmatch -- $Path *> $null
    if ($LASTEXITCODE -ne 0) { return $false }
    & git @git diff --quiet --no-ext-diff --no-textconv HEAD -- $Path *> $null
    return $LASTEXITCODE -eq 0
}

function Test-RunsSyncScript {
    <# The command names the sync script, or runs a script file that carries its marker (a renamed copy). #>
    param([string]$Command, [string]$Cwd, [string]$HomeDir, [string]$ConfigDir)
    if ($Command -match '(?i)Sync-SharedSettings|SharedSettingsSync|SharedSettings\.psm1|' + [regex]::Escape($script:SyncMarker)) { return $true }
    foreach ($token in (Get-PathTokens -Command $Command -SuffixPattern '\.ps1' | Select-Object -Unique)) {
        $path = Resolve-CommandPath -Token $token -HomeDir $HomeDir -ConfigDir $ConfigDir -Cwd $Cwd
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            $text = try { Get-ScriptText $path } catch { $null }
            if ($text -and $text.Contains($script:SyncMarker)) { return $true }
        }
    }
    return $false
}

function Test-NamesUserSettings {
    <# The command names the user settings file: by any path to it, or as settings.json beside a path to the config folder. #>
    param([string]$Command, [string]$Cwd, [string]$HomeDir, [string]$ConfigDir, [string[]]$GuardedPath, [switch]$InScript)
    $names = 'settings\.json|' + [regex]::Escape($script:ManifestName)
    foreach ($token in (Get-PathTokens -Command $Command -SuffixPattern "($names)")) {
        $resolved = Resolve-CommandPath -Token $token -HomeDir $HomeDir -ConfigDir $ConfigDir -Cwd $Cwd
        foreach ($path in $GuardedPath) { if (Test-SamePath $resolved $path) { return $true } }
    }
    if ($Command -notmatch "(?i)$names") { return $false }
    # A script can name another settings.json, and the home folder elsewhere. So
    # the guesses below need a script to mention the config folder too.
    if ($InScript -and $Command -notmatch ('(?i)\.claude|CLAUDE_CONFIG_DIR|' + [regex]::Escape((Split-Path -Leaf $ConfigDir)))) { return $false }
    # The file name appears, but not as a path that resolves here -- built from
    # parts, quoted in pieces, or relative to a folder the command moves to.
    # When the command also reaches for the home or config folder, treat it as
    # naming the user settings.
    $homeHints = '~|\$\{?HOME\b|\$env:(HOME|USERPROFILE)|%USERPROFILE%|\bUSERPROFILE\b|expanduser|Path\.home|homedir\(|GetFolderPath|CLAUDE_CONFIG_DIR'
    if ($Command -match "(?i)$homeHints") { return $true }
    foreach ($token in @(Get-PathTokens -Command $Command -SuffixPattern '\.claude[\\/]?')) {
        if (Test-SamePath (Resolve-CommandPath -Token $token -HomeDir $HomeDir -ConfigDir $ConfigDir -Cwd $Cwd) $ConfigDir) { return $true }
    }
    if ($HomeDir -and $Command.Replace('\', '/').ToLowerInvariant().Contains(($HomeDir -replace '\\', '/').ToLowerInvariant())) { return $true }
    return $false
}

function Compare-SettingsText {
    <# The rule-level differences between two versions of a settings file, as lines. #>
    param([AllowEmptyString()][string]$Before, [AllowEmptyString()][string]$After)
    try {
        $old = if ([string]::IsNullOrWhiteSpace($Before)) { [ordered]@{} } else { $Before | ConvertFrom-Json -AsHashtable -ErrorAction Stop }
        $new = if ([string]::IsNullOrWhiteSpace($After)) { [ordered]@{} } else { $After | ConvertFrom-Json -AsHashtable -ErrorAction Stop }
    }
    catch { return @('  ! the new content is not valid JSON') }
    $lines = @()
    foreach ($list in 'allow', 'ask', 'deny') {
        $label = if ($list -eq 'allow') { '' } else { "$list`: " }
        $a = @(); $b = @()
        if ($old['permissions'] -is [System.Collections.IDictionary] -and $old['permissions'][$list]) { $a = @($old['permissions'][$list]) }
        if ($new['permissions'] -is [System.Collections.IDictionary] -and $new['permissions'][$list]) { $b = @($new['permissions'][$list]) }
        foreach ($r in $b) { if ($r -cnotin $a) { $lines += "  + $label$r" } }
        foreach ($r in $a) { if ($r -cnotin $b) { $lines += "  - $label$r" } }
    }
    $keys = @($old.Keys) + @($new.Keys) | Select-Object -Unique
    foreach ($key in $keys) {
        $oj = if ($old.Contains($key)) { $old[$key] | ConvertTo-Json -Depth 100 -Compress } else { $null }
        $nj = if ($new.Contains($key)) { $new[$key] | ConvertTo-Json -Depth 100 -Compress } else { $null }
        if ($key -eq 'permissions') {
            $op = [ordered]@{}; $np = [ordered]@{}
            if ($old[$key] -is [System.Collections.IDictionary]) { foreach ($k in $old[$key].Keys) { if ($k -notin 'allow', 'ask', 'deny') { $op[$k] = $old[$key][$k] } } }
            if ($new[$key] -is [System.Collections.IDictionary]) { foreach ($k in $new[$key].Keys) { if ($k -notin 'allow', 'ask', 'deny') { $np[$k] = $new[$key][$k] } } }
            $oj = $op | ConvertTo-Json -Depth 100 -Compress; $nj = $np | ConvertTo-Json -Depth 100 -Compress
            if ($oj -cne $nj) { $lines += "  ~ permissions (other than allow/ask/deny): $oj -> $nj" }
            continue
        }
        if ($oj -cne $nj) {
            $from = if ($null -eq $oj) { 'not set' } else { $oj }
            $to = if ($null -eq $nj) { 'removed' } else { $nj }
            $lines += "  ~ $key`: $from -> $to"
        }
    }
    if ($lines.Count -eq 0) { $lines = @('  = no change to the settings') }
    return $lines
}

function Get-EditedText {
    <# The settings file text after an Edit, MultiEdit or Write call. #>
    param([string]$Tool, [System.Collections.IDictionary]$ToolInput, [AllowEmptyString()][string]$Before)
    switch ($Tool) {
        'Write' { return [string]$ToolInput['content'] }
        'Edit' { $edits = @(@{ old_string = $ToolInput['old_string']; new_string = $ToolInput['new_string']; replace_all = $ToolInput['replace_all'] }) }
        'MultiEdit' { $edits = @($ToolInput['edits']) }
        default { return $null }
    }
    $text = $Before
    foreach ($e in $edits) {
        $old = [string]$e['old_string']; $new = [string]$e['new_string']
        if (-not $old) { continue }
        if ($e['replace_all']) { $text = $text.Replace($old, $new) }
        else {
            $i = $text.IndexOf($old, [System.StringComparison]::Ordinal)
            if ($i -ge 0) { $text = $text.Substring(0, $i) + $new + $text.Substring($i + $old.Length) }
        }
    }
    return $text
}

function New-AskDecision {
    param([string[]]$Lines)
    @{
        hookSpecificOutput = @{
            hookEventName            = 'PreToolUse'
            permissionDecision       = 'ask'
            permissionDecisionReason = ($Lines -join "`n")
        }
    }
}

function Get-SettingsGuardDecision {
    <#
        PreToolUse: "ask" for any call that writes the user settings file, so
        the owner approves it in the permission prompt -- in auto mode too,
        where an "ask" goes to the prompt and not to the classifier. The
        reason lists the changes. $null for every other call.
    #>
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$HookInput,
        [Parameter(Mandatory)][string]$PluginRoot,
        [string]$HomeDir,
        [hashtable]$Environment = (Get-CurrentEnvironment)
    )
    if (-not $HomeDir) { $HomeDir = Get-UserHome -Environment $Environment }
    $configDir = Get-ClaudeConfigDir -HomeDir $HomeDir -Environment $Environment
    $settingsPath = Join-Path $configDir 'settings.json'
    $manifestPath = Join-Path $configDir $script:ManifestName
    $tool = [string]$HookInput['tool_name']
    $toolInput = $HookInput['tool_input']
    if ($toolInput -isnot [System.Collections.IDictionary]) { return $null }
    $cwd = [string]$HookInput['cwd']
    $header = 'IntelliSDLC.ai: this call changes your user settings. Approve only if you expect these changes.'

    if ($tool -in 'Edit', 'MultiEdit', 'Write', 'NotebookEdit') {
        $target = Resolve-CommandPath -Token ([string]$toolInput['file_path']) -HomeDir $HomeDir -ConfigDir $configDir -Cwd $cwd
        if (Test-SamePath $target $manifestPath) {
            return New-AskDecision @($header, "$tool of $manifestPath, the sync's record of the rules it manages: a later sync removes the rules it lists that the shared list drops.")
        }
        if (-not (Test-SamePath $target $settingsPath)) { return $null }
        $before = if (Test-Path -LiteralPath $settingsPath) { Get-Content -LiteralPath $settingsPath -Raw } else { '' }
        $after = Get-EditedText -Tool $tool -ToolInput $toolInput -Before $before
        $diff = if ($null -eq $after) { @('  ? the change could not be computed') } else { Compare-SettingsText -Before $before -After $after }
        return New-AskDecision (@($header, "$tool of $settingsPath`:") + $diff)
    }

    if ($tool -in 'Bash', 'PowerShell') {
        $whole = [string]$toolInput['command']
        $command = Remove-LeadingComment -Command $whole -Tool $tool
        $where = @{ Cwd = $cwd; HomeDir = $HomeDir; ConfigDir = $configDir }
        $guarded = @($settingsPath, $manifestPath)
        if (Test-RunsSyncScript -Command $command @where) {
            $plan = Get-SharedSettingsPlan -PluginRoot $PluginRoot -HomeDir $HomeDir -Environment $Environment
            return New-AskDecision (@($header, 'The shared-settings sync will make these changes:') + (Format-SharedSettingsPlan -Plan $plan))
        }
        if ($command -match $script:PluginCommand) {
            return New-AskDecision @($header, "This command changes the plugin or marketplace entries in $settingsPath.")
        }
        # The description counts here: it can name the file when the code hides the name.
        if ((Test-NamesUserSettings -Command $whole -GuardedPath $guarded @where) -and -not (Test-ReadOnlyText -Text $command -Tool $tool)) {
            return New-AskDecision @("IntelliSDLC.ai: this command names your Claude settings file ($settingsPath, or the sync's record beside it), and this check cannot confirm that it only reads the file. Deny if Claude's description does not say what happens to that file.")
        }
        # A command that runs a script file shows only the file's name, so read the file (issue #722).
        foreach ($file in @(Get-RunScriptFile -Command $command @where | Select-Object -Unique)) {
            $language = switch -Regex ($file) { '\.ps1$' { 'PowerShell'; break } '\.(sh|bash|zsh)$' { 'Bash'; break } default { 'Other' } }
            $text = Remove-LeadingComment -Command (Get-ScriptText $file) -Tool $language
            $touches = (Test-RunsSyncScript -Command $text @where) -or $text -match $script:PluginCommand -or
                ((Test-NamesUserSettings -InScript -Command $text -GuardedPath $guarded @where) -and -not (Test-ReadOnlyText -Text $text -Tool $language))
            if ($touches -and -not (Test-CommittedFile $file)) {
                return New-AskDecision @("IntelliSDLC.ai: this command runs the script $file. The script names your Claude settings or the tools that change them ($settingsPath), and this check cannot confirm that it only reads them. Deny if Claude's description does not say what happens to those settings.")
            }
        }
    }
    return $null
}

# ---------------------------------------------------------------------------
# The SessionStart drift check
# ---------------------------------------------------------------------------

function Get-ManagedBlockBody {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $text = (Get-Content -LiteralPath $Path -Raw) -replace "`r`n", "`n"
    $start = $text.IndexOf($script:BlockBegin)
    if ($start -lt 0) { return $null }
    $end = $text.IndexOf($script:BlockEnd, $start)
    if ($end -lt 0) { return $null }
    $from = $start + $script:BlockBegin.Length
    return $text.Substring($from, $end - $from).Trim()
}

function Get-InstalledCopyDrift {
    <# Lines for each Install-GlobalSkills.ps1 copy of the global rules that differs from the plugin's. #>
    param([string]$PluginRoot, [string]$HomeDir, [string]$ConfigDir)
    $rules = ((Get-Content -LiteralPath (Join-Path $PluginRoot 'GLOBAL-INSTRUCTIONS.md') -Raw) -replace "`r`n", "`n").Trim()
    $fix = 'Update that clone to the deployed branch and rerun Install-GlobalSkills.ps1 from it.'
    $lines = @()
    $claudeFile = Join-Path $ConfigDir 'CLAUDE.md'
    $body = Get-ManagedBlockBody $claudeFile
    if ($body -and $body -match '^@(.+)$') {
        $imported = $Matches[1].Trim()
        $copy = if (Test-Path -LiteralPath $imported) { ((Get-Content -LiteralPath $imported -Raw) -replace "`r`n", "`n").Trim() }
        if ($copy -cne $rules) { $lines += "- $claudeFile imports $imported, whose rules differ from the deployed rules. $fix" }
    }
    foreach ($file in '.copilot/copilot-instructions.md', '.codex/AGENTS.md', '.gemini/GEMINI.md', '.grok/AGENTS.md') {
        $path = Join-Path $HomeDir $file
        $body = Get-ManagedBlockBody $path
        if ($null -ne $body -and $body -cne $rules) { $lines += "- $path holds an inlined copy of the global rules that differs from the deployed rules. $fix" }
    }
    return $lines
}

function Get-SharedSettingsDrift {
    <#
        SessionStart: context for the agent when this machine has drifted from
        the shared settings -- the exact changes the sync would make, and an
        instruction to offer it. Also reports Install-GlobalSkills.ps1 copies
        of the rules that differ. Returns $null when there is nothing to
        report. Plugin auto-update is not checked: the machine updater keeps
        the machine current, and the rules-version hook reports an updater
        that is missing, stale or failed (issue #646).
    #>
    param(
        [Parameter(Mandatory)][string]$PluginRoot,
        [string]$HomeDir,
        [hashtable]$Environment = (Get-CurrentEnvironment)
    )
    if (-not $HomeDir) { $HomeDir = Get-UserHome -Environment $Environment }
    $configDir = Get-ClaudeConfigDir -HomeDir $HomeDir -Environment $Environment
    $plan = Get-SharedSettingsPlan -PluginRoot $PluginRoot -HomeDir $HomeDir -Environment $Environment
    $sections = @()

    if ($plan.HasChanges) {
        $script = (Join-Path $PluginRoot 'Sync-SharedSettings.ps1') -replace '\\', '/'
        $sections += (@('The user settings differ from the IntelliSDLC.ai shared settings.') + (Format-SharedSettingsPlan -Plan $plan) + @(
                "Offer the user to run the sync now, naming these changes. If they agree, run: pwsh -NoProfile -File `"$script`"",
                'A hook then asks the user to approve it in a permission prompt. Do not change the user settings any other way.'
            )) -join "`n"
    }

    $copies = @(Get-InstalledCopyDrift -PluginRoot $PluginRoot -HomeDir $HomeDir -ConfigDir $configDir)
    if ($copies.Count -gt 0) {
        $sections += (@('Copies of the global rules that Install-GlobalSkills.ps1 put on this machine differ from the deployed rules. Tell the user:') + $copies) -join "`n"
    }

    if ($sections.Count -eq 0) { return $null }
    return "IntelliSDLC.ai shared-settings check`n`n" + ($sections -join "`n`n")
}

Export-ModuleMember -Function Get-UserHome, Get-ClaudeConfigDir, Get-SharedSettingsPlan, Format-SharedSettingsPlan,
    Invoke-SharedSettingsSync, Get-SettingsGuardDecision, Get-SharedSettingsDrift, Compare-SettingsText
