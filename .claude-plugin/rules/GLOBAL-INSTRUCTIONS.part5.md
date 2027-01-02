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
    asking: run it. If no user is present, or you are a subagent: do not run it,
    and return it as a Needs-you item. Otherwise ask once: through the harness's
    permission prompt; if it has none, with buttons (see **Offer each Needs-you
    decision as buttons**); if it has neither, in the chat. If the user
    approves: run it. If the user declines: do not run it, and do not hand it
    over.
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
    approve: try once more. If they decline: do not run it. If it refuses a
    merge: first follow **Record the review in the PR**.
  - Give the user a block to paste only in these cases. Say which one applies,
    and what you tried:
    - no route reaches that computer or account;
    - the command needs input that only the user can type, such as a password;
    - it needs admin rights, and the user cannot get or approve the Windows
      prompt from your session;
    - the permission check still refuses it after the user approved it.
- **Describe a command; do not show it.** When you need the user's permission
  to run something, or ask whether to run it, describe it in words. The user
  decides from the description and rarely reads the code. This covers every way
  to ask: a permission prompt, a "Run it" button, a request for access to a
  computer, and a block to paste. Write it so that a reader who never opens
  the code knows what will happen. Name the real things it touches, not the
  commands it calls: "Replaces the stored sign-in that the nightly test uses",
  not "Runs a script to update a value". A permission prompt for your own
  command shows the description you write for that command (in Claude Code, the
  `description` of the Bash or PowerShell tool). Write that description this way
  too, even where the tool asks for a few words.
  Some apps, such as a phone app, show only the code in that prompt, and the
  prompt can cover your messages. So if you will run a command that may need the
  user's approval: also start its code with the whole description, as comments.
  The user decides from this text alone, so a short label is not enough. Leave
  the comments out of a command that runs without asking, because they can stop
  an allow rule from matching.
  Give every part in the list at the end of this bullet, each with its label.
  Leave out `Risk` and `Undo` only when it changes nothing. In Claude Code, the
  plugin refuses a command that would ask the user without these parts. That is
  not the user's refusal: add the parts and send it again. Keep the lines short,
  because a phone shows only the top. Check that the comments match the code,
  because the user approves what they say. Give each comment its own line above
  the code, outside any quoted or encoded part, and use no quote marks in it, so
  that it cannot change what runs. Use the comment mark of the shell that runs
  the text: `#` in PowerShell and bash, `REM` in cmd. If the call holds no code,
  so it cannot carry comments: send the whole description in a message just
  before it. Example:
  ```powershell
  # What: replaces the stored sign-in that the nightly test uses
  # with the new one from C:\Tests\sign-in.json.
  # Why: the old one expired, so the test fails every night.
  # Changes: one GitHub secret of this repository.
  # Risk: if the new sign-in is wrong, the test keeps failing.
  # Undo: not possible, because GitHub never shows the old one.
  # Where: PC1, as PC1\me, not as admin.
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  if ($env:COMPUTERNAME -ne 'PC1' -or $me -ne 'PC1\me') { throw "Wrong place: $env:COMPUTERNAME, $me" }
  Get-Content C:\Tests\sign-in.json -Raw | gh secret set NIGHTLY_SIGN_IN
  if ($LASTEXITCODE -ne 0) { throw "gh failed ($LASTEXITCODE)" }
  ```
  With buttons, put the description in the question. If the question or access
  request cannot show the whole description: send the whole description in a
  message just before it. That message also names the computer. The question then
  says in a few words what will run and where.
  Example of a tool description: "Checks that last night's update finished,
  because the report needs its result. Only reads. Runs on PC1 as PC1\me, not
  as admin. Reads the update log. Reads the scheduled task."
  In a message, put the code in a collapsed block
  (`<details><summary>Show the code</summary>`, a blank line, the code fence,
  `</details>`) where the surface renders one, and after the description where
  it does not. When the user must paste a block, put the description first and
  give the code only as the thing to copy.
  The description, in this order, with the label of each part in a comment:
  - says what the command accomplishes, and why the current task needs it
    (`What:`, `Why:`);
  - says whether it only reads (`Changes: nothing, it only reads`). If it changes
    something: says what it changes, what can go wrong, and whether it can be
    undone (`Changes:`, `Risk:`, `Undo:`);
  - says whether it runs as admin or not, on which machine, and as which account
    (`Where:`);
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
  so the user cannot tell which one they approve.
  - Choose the computer first. If the user named one: use it. Otherwise, if the
    user's personal rules or the repository's instructions give an order: try
    the computers in that order. If there is no order: choose the one that fits
    the work, and say why.
  - Send a message just before the request. Name the computer, and the folder
    when there is one, and say what you will do there and why. If you skipped a
    computer that comes earlier in the order: name it, and say why.
  - If the request can name a computer, set it there too.
  - If a tool can rename the thread: before the request, put the computer's name
    at the start of the thread's title, such as "PC2: Fix the export button".
    The prompt can show that title and leave out the computer. Restore the title
    after the user answers.
  - If you do not know which computer it will reach: look it up first. If you
    cannot: say so, and ask the user which computer to use.
  - Example: "I'd like to work in `C:\Repos\app` on PC2, to run the Windows
    tests that this change needs. PC1 comes first in your order, but it runs
    Linux. The access prompt comes next."
