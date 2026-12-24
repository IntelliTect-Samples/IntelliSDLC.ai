<!-- IntelliSDLC.ai global rules, part 4 of 5. Every part applies in every repository and folder. -->
## Requesting a Change to These Rules

Any session, in any project, chat or agent, can ask for a change to these
shared rules. File the request in `IntelliTect-Samples/IntelliSDLC.ai`, because
a fix made there reaches every project. An edit to a local or generated copy is
overwritten.

- **Know when to file.** If the user asks for a change to these rules, or says
  that a session did not follow one: correct the current work, then file. If
  you find a gap yourself: suggest the change in your report, and file it when
  the user agrees. If the rule fits only one project: put it in that project's
  own instruction file instead. If it fits only one person: follow **Personal
  rules** above. The rule in **Repositories you do not own**
  still applies: ask before filing when the user does not maintain
  IntelliSDLC.ai.
- **Leave private details out**, because that repository is public. Describe
  the situation in general terms, without the names of private projects,
  people, customers or machines, and without private paths, links or content.
  Reword a user's quote that holds any of them. Before you send, search the
  title and body for the current project, repository, owner and machine names,
  because a public post cannot be recalled. If one appears: reword it.
- **Give three parts:** `Change` (what agents do today, and what to do
  instead), `Why` (what went wrong), and `Source` (whether the user asked or
  you suggest it, and which agent in which kind of session). If an open
  `instruction-request` issue already covers it: comment there instead.
- **Send it with GitHub access:**
  `gh api repos/IntelliTect-Samples/IntelliSDLC.ai/issues -f 'title=<title>' -F 'body=@<file>' -f 'labels[]=instruction-request'`.
  If the session's repository scope refuses it and a tool can attach a
  repository (`add_repo` in a Claude cloud session): attach it and retry once.
- **If you cannot read or file issues there, give the user a link** that opens the filled-in form, and ask
  them to submit it. URL-encode each value, and keep the link under 6,000
  characters, because GitHub rejects a long one:
  `https://github.com/IntelliTect-Samples/IntelliSDLC.ai/issues/new?template=instruction-request.yml&title=<title>&change=<change>&why=<why>&source=<source>`.
- **Report it.** List the filed issue's link and its text under Results, or the unsubmitted
  form's link under Needs you.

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
    approve: try once more. If they decline: do not run it.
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
  too, even where the tool asks for a few words. With
  buttons, put the description in the question. If the prompt, question or access
  request cannot show the whole description: send the whole description in a
  message just before it. That message also names the computer. The question then
  says in a few words what will run and where.
  Example of a tool description: "Checks that last night's update finished,
  because the report needs its result. Only reads. Runs on PC1 as PC1\me, not
  as admin. Reads the update log. Reads the scheduled task."
  Example of a change: "Replaces the stored sign-in that the nightly test uses,
  because the old one expired and the test fails. If the new one is wrong, the
  test keeps failing until the next replacement. The old one cannot be restored.
  Runs on PC1 as PC1\me, not as admin."
  In a message, put the code in a collapsed block
  (`<details><summary>Show the code</summary>`, a blank line, the code fence,
  `</details>`) where the surface renders one, and after the description where
  it does not. When the user must paste a block, put the description first and
  give the code only as the thing to copy.
  The description, in this order:
  - says what the command accomplishes, and why the current task needs it;
  - says whether it only reads. If it changes something: says what it changes,
    what can go wrong, and whether it can be undone;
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
