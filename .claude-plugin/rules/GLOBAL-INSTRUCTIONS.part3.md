<!-- IntelliSDLC.ai global rules, part 3 of 3. Every part applies in every repository and folder. -->
## Commands the User Runs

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
- **Describe a command; do not show it.** When you need the user's permission
  to run something, or ask whether to run it, describe it in words. The user
  does not read the code by default. A permission prompt for your own command
  shows the description you write for that command (in Claude Code, the Bash
  tool's `description`), so write that description this way too, as far as
  that field allows. Put the code in a collapsed block
  (`<details><summary>Show the code</summary>`, a blank line, the code fence,
  `</details>`) where the surface renders one, and after the description where
  it does not. When the user must paste a block, put the description first and
  give the code only as the thing to copy. The description:
  - says whether it runs as admin or not, on which machine, and as which account;
  - gives one bullet per action when it does more than one thing;
  - lays out each condition, for example "If the key is already there: nothing
    changes. Otherwise: adds it."
- **A command names its machine and account, and checks them.** Every command
  handed to the user says which machine and which account it runs as. A block
  meant for one computer checks both before it changes anything, and throws when
  `$env:COMPUTERNAME` or the current account
  (`[Security.Principal.WindowsIdentity]::GetCurrent().Name`) is not the one
  named. This stops a block pasted into the wrong window from running there.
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
