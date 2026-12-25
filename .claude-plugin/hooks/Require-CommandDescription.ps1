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
    param([string]$Command)
    $parts = @{}
    $label = $null
    foreach ($line in $Command -split '\r?\n') {
        if ($line -match '^\s*$') { continue }
        if ($line -notmatch '^\s*(?:#+|@?REM\b|::)\s*(?<text>.*)$') { break }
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
    if ("$($Part.Changes)" -notmatch '^nothing\b') { $required += 'Risk', 'Undo' }
    $required += 'Where'
    foreach ($name in $required) {
        # One word, such as "What: script", explains nothing.
        $minimum = if ($name -in 'What', 'Why') { 4 } else { 1 }
        if (@("$($Part[$name])" -split '\s+' -ne '').Count -lt $minimum) { $name }
    }
    if ($Part.Where -and $Part.Where -notmatch '\badmin\b') { 'Where (as admin or not)' }
}

try {
    # Read stdin as UTF-8: [Console]::In uses the OEM code page for redirected input on Windows.
    $reader = [System.IO.StreamReader]::new([Console]::OpenStandardInput(), [System.Text.UTF8Encoding]::new($false))
    $command = ($reader.ReadToEnd() | ConvertFrom-Json -AsHashtable).tool_input.command
    if (-not $command) { exit 0 }
    $missing = @(Get-MissingPart (Get-DescriptionPart $command))
    if ($missing.Count -eq 0) { exit 0 }

    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $message = @"
IntelliSDLC.ai: the user was not asked yet, and has not refused this command. The approval prompt shows only the code, and the user does not read code. Missing: $($missing -join ', ').
Send the same command again, starting with the full explanation in plain words, as comment lines above the code (# in PowerShell and bash, REM in cmd):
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
