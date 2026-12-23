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

| Field | Required | Meaning |
|---|---|---|
| `schema` | yes | `1` |
| `name` | no | The name a person sees. Default: the file name |
| `result` | yes | `ok`, `kept` or `failed`; see below |
| `lastAttempt` | yes | When this run ended, in UTC |
| `lastSuccess` | when known | When a run last ended `ok`, in UTC; `null` if never |
| `staleAfterHours` | no | How long a gap between runs is normal. Default: 48, for a daily task |
| `version` | no | What is installed now, when one value describes it |
| `message` | no | What went wrong, in one sentence, with no secrets: a session shows it |
| `log` | no | Full path of the log |

A run's `result`:

- `ok`: everything is current. Set `lastSuccess` to `lastAttempt`.
- `kept`: a source could not be reached, so the run kept the installed
  version. Copy `lastSuccess` from the previous file.
- `failed`: anything else went wrong, even if part of the run worked. Copy
  `lastSuccess` from the previous file.

## Rules for a writer

1. Write the file at the end of every run, including a failed one.
2. Write a temporary file in the same folder, without the `.json` extension,
   then rename it over the old one. A reader then never sees half a file.
3. Never fail the update because the status file could not be written.
4. Delete the file when the updater is uninstalled or turned off for good.
   Otherwise the check reports it as stale.

## What the check reports

It reports one line per updater, for the first of these that is true:

1. The file is not a JSON object, or a required field is missing or unknown.
2. `lastAttempt` is older than `staleAfterHours`.
3. `result` is `failed`.
4. `result` is `kept`, and `lastSuccess` is missing or older than
   `staleAfterHours`. A short outage therefore stays silent.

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
  Code the plugin step fails and the script exits 1, although the scheduled
  task is registered and later runs try again.
- To check an install on Windows, look for the scheduled task
  `\IntelliSDLC\Update` and for
  `%LOCALAPPDATA%\IntelliSDLC.ai\Update-IntelliSDLC.ps1`. The updater then keeps
  itself current, so the installer does not have to run it again.
