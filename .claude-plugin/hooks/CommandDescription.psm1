#Requires -Version 7.3
<#
    Checks that a command which is about to ask the user explains itself and
    shows little code (issues #680 and #722). Two hooks use it:
    Require-CommandDescription.ps1, for a prompt of the harness, and
    Guard-UserSettings.ps1, for a prompt that the guard itself causes.
#>
Set-StrictMode -Version Latest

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

function Test-LongCode {
    # More than three lines or 300 characters, from the first line of code on.
    param([string]$Command)
    $lines = @($Command -split '\r\n|\r|\n' | Where-Object { $_.Trim() })
    $first = 0
    while ($first -lt $lines.Count -and $lines[$first] -match '^\s*#') { $first++ }
    $code = @($lines | Select-Object -Skip $first)
    return $code.Count -gt 3 -or ($code -join "`n").Length -gt 300
}

function Get-MissingPart {
    param([hashtable]$Part)
    $required = @('What', 'Why', 'Changes')
    if ("$($Part['Changes'])" -notmatch '^nothing(\s*,\s*(it\s+)?only reads\b.*)?\.?$') { $required += 'Risk', 'Undo' }
    $required += 'Where'
    foreach ($name in $required) {
        $words = @("$($Part[$name])" -split '\s+' -ne '').Count
        if ($words -eq 0) { $name }
        # A label such as "What: run script" explains nothing.
        elseif ($name -in 'What', 'Why' -and $words -lt 4) { "$name (too short: use a full sentence of four words or more)" }
    }
    if ($Part['Where'] -and $Part['Where'] -notmatch '\b(admin(istrator)?|elevated)\b') { 'Where (say: as admin, or: not as admin)' }
}

function Get-CommandRefusal {
    <# The message that refuses the command and tells Claude what to send instead, or nothing when the command is fine. #>
    param([Parameter(Mandatory)][string]$Command, [AllowEmptyString()][string]$Tool)
    $missing = @(Get-MissingPart (Get-DescriptionPart -Command $Command -Tool $Tool))
    $long = $Tool -in 'Bash', 'PowerShell' -and (Test-LongCode $Command)
    if ($missing.Count -eq 0 -and -not $long) { return }
    $missingText = if ($missing) { " Missing: $($missing -join ', ')." }
    $longText = if ($long) {
        "`nThe code is too long for a prompt: more than three lines or 300 characters. Write it to a script file with the file-writing tool, and send a command that only runs that file. The explanation must cover everything the script does. This length check is the only refusal that a script file answers: do not do this for code that the user or another check refused."
    }

    return @"
IntelliSDLC.ai: this check refused the command, not the user. The approval prompt shows only the code, and the user does not read code.$missingText$longText
Send the command again, starting with the full explanation in plain words, as comment lines above the first line of code (REM in place of # in cmd):
# What: what it does, naming the real things it touches.
# Why: why the current task needs it.
# Changes: what it changes, or: nothing, it only reads.
# Risk: what can go wrong. (Leave out when it changes nothing.)
# Undo: how to undo it, or that it cannot be undone. (Leave out when it changes nothing.)
# Where: the computer, the account, and whether it runs as admin.
"@ -replace '\r\n', "`n"
}

Export-ModuleMember -Function Get-CommandRefusal
