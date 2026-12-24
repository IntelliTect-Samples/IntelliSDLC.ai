<!-- IntelliSDLC.ai global rules, part 5 of 6. Every part applies in every repository and folder. -->
## Commands You Run or Hand to the User

- **Run a command yourself; ask the user to paste one only as a last resort**,
  because copying text between windows costs the user time and invites mistakes.
  - Try to reach the computer before you say that you cannot. List the user's
    computers if a tool can. Then try each route you have:
    - this session;
    - a connected computer, or a remote session on it;
    - SSH;
    - a session or thread that you can start or message, and that can reach it.
      A chat with no command tool of its own still has this route.
    Say "I cannot reach it" only after these failed, with the error each one
    gave. A route that waits for the user's approval has not failed.
  - If the user asked for this command, or a rule here says to do it without
    asking: run it. Otherwise ask once: through the harness's permission prompt;
    if it has none, with buttons (see **Offer each Needs-you decision as
    buttons**); if it has neither, in the chat. If the user approves: run it. If
    the user declines: do not run it, and do not hand it over. If no user is
    present, or you are a subagent: do not run it, and return it as a Needs-you
    item.
  - If it uses a secret: get approval as above. Then run a script that reads the
    secret where it is stored, or generates it, and passes it straight to its
    destination. Keep the secret out of the chat, the command text and the
    output, because transcripts keep them. A secret that a script can read is
    not a reason to hand the command over.
  - If it needs admin rights on Windows: start it yourself, elevated as **A block
    elevates only its admin steps** says, so that the user only approves the
    Windows prompt. Your session cannot answer a console question: if sudo is
    off, ask the user, as above, whether to turn it on. Leave out the pause.
  - If the harness's permission check, not the user, refuses it: do not send it
    by another route or agent, because a refusal is not an unreachable computer.
    Tell the user what refused it and why, and ask them to approve it. If they
    approve: try once more. If they decline: do not run it.
  - Give the user a block to paste only in these cases. Say which one applies,
    and what you tried:
    - no route reaches that computer or account;
    - the command needs input that only the user can type, such as a password;
    - it needs admin rights, and the user cannot get or approve the Windows
      prompt from your session;
    - the permission check still refuses it after the user approved it.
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
  decides from the description and rarely reads the code. A permission prompt
  for your own command shows the description you write for that command (in
  Claude Code, the `description` of the Bash or PowerShell tool). Write that
  description this way too, even where the tool asks for a few words. If the
  harness's prompt shows only the command, write the description in the chat
  just before you make the call.
  Example of a tool description: "Checks that last night's update finished,
  because the report needs its result. Only reads. Runs on PC1 as PC1\me, not
  as admin. Reads the update log. Reads the scheduled task."
  In a message, put the code in a collapsed block
  (`<details><summary>Show the code</summary>`, a blank line, the code fence,
  `</details>`) where the surface renders one, and after the description where
  it does not. When the user must paste a block, put the description first and
  give the code only as the thing to copy.
  The description, in this order:
  - says what the command accomplishes, and why the current task needs it;
  - says whether it only reads, or what it changes;
  - says whether it runs as admin or not, on which machine, and as which account;
  - gives one bullet per action when it does more than one thing (one short
    sentence per action where the field holds plain text);
  - lays out each condition, for example "If the key is already there: nothing
    changes. Otherwise: adds it."
- **A command names its machine and account, and checks them.** This covers
  every block the user pastes, and every command you run whose result or effect
  depends on which computer it runs on. The description says which machine and
  which account it runs as. The code checks both first, before it changes
  anything, and throws when `$env:COMPUTERNAME` or the current account
  (`[Security.Principal.WindowsIdentity]::GetCurrent().Name`) is not the one
  named. On Linux or macOS, compare `hostname` and `id -un`, and stop with an
  error. This stops a command sent to the wrong window or session from running
  there. Leave the check out of a command you run that is right on any computer,
  such as a build or `git status`, because there it adds only noise.
- **Name the computer before you suggest or request work on one.** This covers
  a suggestion to work on one of the user's computers, and a request to connect
  to a computer or folder. In a suggestion, name the computer in the suggestion
  itself. The app writes the access prompt, and it can leave out the computer,
  so the user cannot tell which one they approve. Send a message just before the
  request. Name the computer, and the folder when there is one, and say what you
  will do there and why. If the request can name a computer, set it there too. If you do not know which computer it will reach: look it up first.
  If you cannot: say so, and ask the user which computer to use.
  Example: "I'd like to work in `C:\Repos\app` on PC1, to run the Windows tests
  that this change needs. The access prompt comes next."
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
