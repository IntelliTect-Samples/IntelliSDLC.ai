#Requires -Version 7.3
<#
    PermissionRequest hook (issue #680): Claude Code runs it only when it is
    about to ask the user to approve a command. A phone app shows only the
    code in that prompt, and the user decides without reading code. So this
    hook refuses a command that does not start with its full explanation, as
    comments, and tells Claude which parts to add. Claude then sends the
    command again, and the user sees one prompt that explains itself.

    It also refuses long code (issue #722), because no app can hide the code in
    the prompt: Claude moves it to a script file and runs that. Only for the
    tools that run on this computer, where Claude can always write a file.

    It checks that the parts are there, not that they are true.
    It never approves a command. If the check itself fails, it prints nothing,
    and the prompt appears as it would without this hook.
#>
$ErrorActionPreference = 'Stop'

try {
    # Read stdin as UTF-8: [Console]::In uses the OEM code page for redirected input on Windows.
    $reader = [System.IO.StreamReader]::new([Console]::OpenStandardInput(), [System.Text.UTF8Encoding]::new($false))
    $hookInput = $reader.ReadToEnd() | ConvertFrom-Json -AsHashtable
    $command = $hookInput.tool_input.command
    if (-not $command) { exit 0 }
    Import-Module (Join-Path $PSScriptRoot 'CommandDescription.psm1') -Force
    $message = Get-CommandRefusal -Command $command -Tool "$($hookInput.tool_name)"
    if (-not $message) { exit 0 }

    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    @{ hookSpecificOutput = @{ hookEventName = 'PermissionRequest'; decision = @{ behavior = 'deny'; message = $message } } } |
        ConvertTo-Json -Depth 5 -Compress
}
catch { Write-Verbose "The description check failed: $($_.Exception.Message)" }
exit 0
