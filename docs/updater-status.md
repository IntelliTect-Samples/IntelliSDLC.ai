# Updater status files

A machine can have several background updaters, such as this repository's
machine updater and the ScoopBucket task that updates PowerShell modules. Each
one writes a small status file after every run. Claude Code's session-start
check (`Show-RulesVersion.ps1`) reads the files, and names each updater that
failed or stopped running. This page is the contract. Updaters share the
format, not code, and IntelliSDLC.ai depends on none of them (issue #660).

## Location

One file per updater, for the user the updater runs as:

| System | Path |
|---|---|
| Windows | `%LOCALAPPDATA%\MachineUpdaters\<updater>.json` |
| macOS, Linux | `~/.local/share/MachineUpdaters/<updater>.json`, or under `LOCALAPPDATA` when that is set |

`<updater>` is a short lowercase name that never changes. `intellisdlc` is
this repository's updater. `psmodules` is reserved for ScoopBucket's module
updater.

## Format

UTF-8 JSON, one object:

```json
{
  "schema": 1,
  "name": "PowerShell modules",
  "result": "kept",
  "lastAttempt": "2026-12-23T16:00:04Z",
  "lastSuccess": "2026-12-22T16:00:09Z",
  "staleAfterHours": 48,
  "version": "",
  "message": "Could not reach feed 'IntelliTect-dev'; kept TripIt 1.0.42.",
  "log": "C:\\Users\\me\\AppData\\Local\\Example\\update.log"
}
```

Write the field names and the `result` values exactly as shown: the check is
case-sensitive about names. Write each time as ISO 8601 in UTC with a trailing
`Z`, such as `2026-12-23T16:00:04Z`. In .NET, format it with the invariant
culture, because some cultures write `16.00.04` or another calendar's year.

| Field | Required | Meaning |
|---|---|---|
| `schema` | yes | `1` |
| `name` | no | The name a person sees, up to 60 characters. Default: the file name |
| `result` | yes | `ok`, `kept` or `failed`; see below |
| `lastAttempt` | yes | When this run ended, in UTC |
| `lastSuccess` | when known | When a run last ended `ok`, in UTC; `null` if never |
| `staleAfterHours` | no | How long a gap between runs is normal. Default: 48, for a daily task |
| `version` | no | What is installed now, when one value describes it |
| `message` | no | What went wrong, in one sentence, with no secrets: see below |
| `log` | no | Full path of the log |

The check puts `message` on one line, cuts it at 300 characters and marks it as
data, because it can hold text from a remote server.

A run's `result`:

- `ok`: everything is current. Set `lastSuccess` to `lastAttempt`.
- `kept`: a source could not be reached, so the run kept the installed
  version. Copy `lastSuccess` from the previous file.
- `failed`: anything else went wrong, even if part of the run worked. Copy
  `lastSuccess` from the previous file.

When one run covers several items, use the worst result: `failed`, then
`kept`, then `ok`.

## Rules for a writer

1. Write the file at the end of every run, including a failed one. A run
   that leaves no trace looks the same as a task that never started.
2. Write a temporary file in the same folder, without the `.json` extension,
   then rename it over the old one. A reader then never sees half a file.
3. Never fail the update because the status file could not be written. The
   update matters more than the report.
4. Delete the file when the updater is uninstalled or turned off for good.
   Otherwise the check reports it as stale. If the user turns off the task
   itself, no code runs then, so delete the file at the next install or
   update. Until then the report tells the user to delete it.

## What the check reports

It reports one line per updater, for at most ten updaters. The line gives the
first of these that is true:

1. The file is not a JSON object, or a required field is missing or unknown.
2. `lastAttempt` is older than `staleAfterHours`.
3. `result` is `failed`.
4. `result` is `kept`, and `lastSuccess` is missing or older than
   `staleAfterHours`. A short outage therefore stays silent.

A computer that was off or asleep looks stale until its missed run starts. So
the check waits an hour after it first sees an old `lastAttempt` or
`lastSuccess`, and reports it only if nothing has changed by then.

It reports nothing when every updater is healthy. It skips `intellisdlc.json`,
because the rules-version line already covers that updater. It cannot see an
updater that was never installed.

## Installing the IntelliSDLC.ai updater from another installer

This is the supported unattended install. It never prompts, and running it
again is safe:

```powershell
$clone = Join-Path ([IO.Path]::GetTempPath()) "intellisdlc-$([guid]::NewGuid().ToString('N'))"
try {
    git clone --quiet --depth 1 --branch deployed https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git $clone
    if ($LASTEXITCODE -ne 0) { throw "git clone exited $LASTEXITCODE" }
    pwsh -NoProfile -NonInteractive -File (Join-Path $clone 'Update-IntelliSDLC.ps1')
    if ($LASTEXITCODE -ne 0) { throw "Update-IntelliSDLC.ps1 exited $LASTEXITCODE; see intellisdlc-update.log in ~/.claude" }
}
finally { Remove-Item -LiteralPath $clone -Recurse -Force -ErrorAction SilentlyContinue }
```

- Run it as the signed-in user, **not elevated and not as SYSTEM**. The clone,
  the settings and the scheduled task belong to that user.
- Install git, PowerShell 7.5 or later and Claude Code first. Without Claude
  Code some steps fail and the script exits 1, although the scheduled task is
  registered and later runs try again.
- To check an install on Windows, look for the scheduled task
  `\IntelliSDLC\Update` and for
  `%LOCALAPPDATA%\IntelliSDLC.ai\Update-IntelliSDLC.ps1`. The updater then keeps
  itself current, so the installer does not have to run it again.
