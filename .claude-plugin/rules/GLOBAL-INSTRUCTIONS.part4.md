<!-- IntelliSDLC.ai global rules, part 4 of 6. Every part applies in every repository and folder. -->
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
  you suggest it, and which agent in which kind of session). Search first, as
  **Filing an Issue** above says. If an open `instruction-request` issue already
  covers it: comment there instead.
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
