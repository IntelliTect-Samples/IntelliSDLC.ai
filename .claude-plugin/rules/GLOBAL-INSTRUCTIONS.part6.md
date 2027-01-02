<!-- IntelliSDLC.ai global rules, part 6 of 6. Every part applies in every repository and folder. -->
## Keeping Code Out of a Permission Prompt

An app can show the user the whole command, and the user does not read code.
Every prompt also costs attention, and a user who sees many stops reading them.
These rules cover a command that you run, not a block that the user pastes.

- **Cause fewer prompts.** If a step only reads: put it in a command of its own,
  made of plain read commands, so that the harness can run it without asking. In
  Claude Code, this matters most for the user settings file. The plugin asks
  about a command that names it, unless every part is a plain read, such as `jq`
  or `Get-Content`.
- **Show at most three lines of code.** The limit is three lines and 300
  characters, below the comments. If a command may need the user's approval, and
  its code is longer: write the code to a script file, then run that file.
  - Write the file with your file-writing tool, in a place where that tool does
    not ask: the session's scratch folder, or a folder in the working directory
    that git ignores. Otherwise use a temporary folder.
  - Put the whole description above the command, and again at the top of the
    script. It covers everything that the script does, because a file name tells
    the user nothing. Put the computer and account check in the script.
  - If you change the script: update both descriptions before you run it again.
  - If the command runs on another computer: copy the script there first, or
    send the file through SSH. If the tool for that computer allows neither:
    keep the code as short as you can.
  - In Claude Code, the plugin refuses longer code. That is not the user's
    refusal: move the code to a script file and send the command again.
- **A script file is not a way past a refusal.** If the user, or any check other
  than this length check, refused the code: do not run it from a script file
  either.

## Building a Command Block

- **Commands to run go in one block.** When the user has to run more than one
  command, give all of them in a single code block they copy once and paste once
  -- never one block per command, even where the harness defaults to that. Make
  it stop at the first failure: wrap it in `& { ... }` with
  `$ErrorActionPreference = 'Stop'` as its first line (scoped, so nothing leaks
  into the session), check `$LASTEXITCODE` after each native command and `throw`
  when it is not 0, and never `exit` from it, which closes the user's window
  (`set -e` in bash). If the user may not want every command, make it ask before
  each one: a `Read-Host` confirmation per command, or `Set-PSDebug -Step` with
  `Set-PSDebug -Off` in a `finally` (step mode also prompts inside every script
  and function the block calls). If some steps need elevation, it is still one
  block, pasted into a normal (non-elevated) window: it elevates those steps
  itself, as **A block elevates only its admin steps** below says.
- **A block elevates only its admin steps.** The user runs every block in a
  normal (non-elevated) PowerShell window. A block with admin steps handles
  elevation itself:
  - If the window is already elevated (`IsInRole` of
    `[Security.Principal.WindowsBuiltInRole]::Administrator` is true, as in an
    SSH session as an admin account, which is always elevated): it runs in
    place.
  - Otherwise, when Windows sudo is on in inline mode (registry
    `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Sudo`, `Enabled` is
    `3`): it runs each admin step through it, in the same window
    (`& "$env:SystemRoot\System32\sudo.exe" pwsh -NoProfile -EncodedCommand
    <base64>`, the Base64 of the UTF-16LE text), and throws when `$LASTEXITCODE` is not 0. The full path skips
    any other `sudo` on the path. The encoded payload sets
    `$ErrorActionPreference = 'Stop'` and checks its own native exit codes, so
    a failure reaches that exit code. The user's only action is to approve the
    Windows prompt.
  - If `sudo.exe` exists but is off or not in inline mode: it asks with
    `Read-Host` to turn sudo on in inline mode. On yes, it runs
    `Start-Process "$env:SystemRoot\System32\sudo.exe" -Verb RunAs -Wait -PassThru -ArgumentList 'config --enable normal'`
    elevated, with one approval prompt, inside a `try`/`catch` (a cancelled
    prompt throws), re-reads `Enabled`, and continues.
  - If sudo is missing (no `sudo.exe`, as before Windows 11 24H2), it goes
    straight to the separate admin window. So does a declined offer, or a
    sudo that did not turn on: it runs the admin steps in a separate admin
    window (`Start-Process pwsh -Verb RunAs -Wait -PassThru`, commands passed
    with `-EncodedCommand`). That process pauses on a `Read-Host` (not
    `-NoExit`) so the user can read it, then exits with its status. The block
    throws if that `ExitCode` is not 0.
  - Every admin step first checks that it is elevated, with the same `IsInRole`
    test, and throws when it is not. This check goes inside the code that runs
    elevated, in every branch here, so an admin step pasted or started without
    elevation stops before it changes anything.
  - Only the admin steps run elevated, never the whole block, so files the
    user normally owns stay theirs. A file created elevated under
    `C:\ProgramData` becomes read-only to the user. This can mean more than one
    approval prompt. Group adjacent admin steps into one elevated call to keep
    the prompts few. Admin steps must not depend on the user's profile or
    `HKCU`: for a standard user, the approval prompt runs them as another
    account.
  - The description says which steps run as admin.

## Shell and Tooling

- **PowerShell** is the default shell; fall back to bash when it is unavailable.
- **`gh` bodies always go through `--body-file`**, never inline `--body`: inline
  bodies lose newlines and, on Windows, garble Unicode. Build the whole body from
  scratch -- never read a PR body back with `--jq` and re-interpolate it. Write the
  file as UTF-8 without a BOM, and prefer ASCII (`--`, `->`) over em dashes and
  arrows.
- Prefer the `git` CLI for git operations.
