#Requires -Version 7.3
<#
    PermissionRequest hook (issue #680): Claude Code runs it only when it is
    about to ask the user to approve a command. A phone app shows only the
    code in that prompt, and the user decides without reading code. So this
    hook refuses a command that does not start with its full explanation, as
    comments, and tells Claude which parts to add. Claude then sends the
    command again, and the user sees one prompt that explains itself.

    It checks that the parts are there, not that they are true.
    It never approves a command. If the check itself fails, it prints nothing,
    and the prompt appears as it would without this hook.
#>
$ErrorActionPreference = 'Stop'

function Get-DescriptionPart {
    # The labelled parts in the comment lines above the first line of code. A
    # comment line without a label continues the part before it.
    param([string]$Command, [string]$Tool)
    # REM is a comment only in cmd, which the Bash and PowerShell tools never run.
    $mark = if ($Tool -in 'Bash', 'PowerShell', 'Monitor') { '#+' } else { '(?:#+|@?REM\b|::)' }
    $parts = @{}
    $label = $null
    foreach ($line in $Command -split '\r?\n') {
        if ($line -match '^\s*$') { continue }
        if ($line -notmatch "^\s*$mark\s*(?<text>.*)$") { break }
        $text = $Matches.text.Trim()
        if ($text -match '^(?<label>What|Why|Changes|Risk|Undo|Where)\s*:\s*(?<rest>.*)$') {
            $label = $Matches.label
            $parts[$label] = $Matches.rest.Trim()
        }
        elseif ($label) { $parts[$label] = "$($parts[$label]) $text".Trim() }
    }
    return $parts
}

function Get-MissingPart {
    param([hashtable]$Part)
    $required = @('What', 'Why', 'Changes')
    if ("$($Part.Changes)" -notmatch '^nothing(\s*,\s*(it\s+)?only reads\b.*)?\.?$') { $required += 'Risk', 'Undo' }
    $required += 'Where'
    foreach ($name in $required) {
        $words = @("$($Part[$name])" -split '\s+' -ne '').Count
        if ($words -eq 0) { $name }
        # A label such as "What: run script" explains nothing.
        elseif ($name -in 'What', 'Why' -and $words -lt 4) { "$name (too short: use a full sentence of four words or more)" }
    }
    if ($Part.Where -and $Part.Where -notmatch '\b(admin(istrator)?|elevated)\b') { 'Where (say: as admin, or: not as admin)' }
}

try {
    # Read stdin as UTF-8: [Console]::In uses the OEM code page for redirected input on Windows.
    $reader = [System.IO.StreamReader]::new([Console]::OpenStandardInput(), [System.Text.UTF8Encoding]::new($false))
    $hookInput = $reader.ReadToEnd() | ConvertFrom-Json -AsHashtable
    $command = $hookInput.tool_input.command
    if (-not $command) { exit 0 }
    $missing = @(Get-MissingPart (Get-DescriptionPart -Command $command -Tool "$($hookInput.tool_name)"))
    if ($missing.Count -eq 0) { exit 0 }

    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $message = @"
IntelliSDLC.ai: this check refused the command, not the user. The approval prompt shows only the code, and the user does not read code. Missing: $($missing -join ', ').
Send the same command again, starting with the full explanation in plain words, as comment lines above the first line of code (REM in place of # in cmd):
# What: what it does, naming the real things it touches.
# Why: why the current task needs it.
# Changes: what it changes, or: nothing, it only reads.
# Risk: what can go wrong. (Leave out when it changes nothing.)
# Undo: how to undo it, or that it cannot be undone. (Leave out when it changes nothing.)
# Where: the computer, the account, and whether it runs as admin.
"@ -replace '\r\n', "`n"
    @{ hookSpecificOutput = @{ hookEventName = 'PermissionRequest'; decision = @{ behavior = 'deny'; message = $message } } } |
        ConvertTo-Json -Depth 5 -Compress
}
catch { Write-Verbose "The description check failed: $($_.Exception.Message)" }
exit 0
