# Deploy by itself after green CI

This folder makes a project deploy by itself after CI passes on `main`. It has
two halves. No agent and no person takes part in a deployment.

1. **CI marks the commit.** The last job of a green run on `main` writes the
   commit's id on the branch `ci-green-main`.
2. **The server deploys it.** A systemd timer on the server looks at that branch
   every 5 minutes. When it names a new commit, the server checks that commit out
   and runs the project's own deploy script.

The server fetches, so CI needs no key to the server and the server opens no
port. The server's key can only read one repository.

## Set up a project

1. Write the deploy script (below), and commit it.
2. Add this job to the project's `ci.yml`, after its summary job `ci-green`:

   ```yaml
   mark-green:
     needs: ci-green
     if: github.event_name == 'push' && github.ref == 'refs/heads/main'
     runs-on: ubuntu-latest
     permissions:
       contents: write
     steps:
       - uses: IntelliTect-Samples/IntelliSDLC.ai/.github/actions/auto-deploy@deployed
   ```

3. Run the installer once on the server, as the account that runs the project:

   ```powershell
   ./Install-AutoDeploy.ps1 -Name app -Url git@github.com:me/app.git -Script deploy/auto-deploy.sh
   ```

4. Add the key that it prints to the repository, as a deploy key **without**
   write access.

The server needs Linux with systemd, git, ssh and PowerShell 7.4 or later. The CI
runner needs PowerShell 7.4 or later and `gh`. The server runs an installed copy
of the job. Run the installer again to update that copy.

## The deploy script

The script runs in a clean checkout of the commit, with its public
submodules. It gets one argument: the commit that this job deployed last, or an
empty text when it has deployed none. It can compare the two and skip the work when nothing it
deploys has changed.

| Exit code | Meaning | What the job does |
|---|---|---|
| 0 | The commit is live and healthy, or nothing had to change. | Waits for the next commit. |
| 75 | Not now, and nothing changed. Example: the service is busy. | Tries again with the newest green commit, after a pause that grows from 5 to 30 minutes. |
| Any other | It failed, and the earlier version runs again. | Tells the owner, and does not run this commit again. |

So the script must:

- check the health of the new version, and restore the earlier one when that
  check fails;
- start from any state, because a restart of the server can cut off a run, and
  the job then runs the same commit again;
- end within an hour: the job stops it then, and runs the same commit again later;
- leave no process of its own running: start a service through systemd or Docker;
- print the reason as its last line, because the notice to the owner quotes it.
  Never print a secret.

## What the job makes sure of

- A commit deploys only when CI marked it **and** it is on `main`.
- A late CI run for an older commit does not go back to that commit. To undo a
  change, revert it on `main`.
- A commit that failed does not run again. The next commit on `main` does.
- One project's trouble does not stop the others.

Anyone who can push to the repository can also write the mark. If that is more
people than may deploy, protect the branch `ci-green-main`.

## Notices

The job writes to the journal: `journalctl --user -u auto-deploy`. It also sends
a [Pushover](https://pushover.net) message when a deployment failed, and when a
commit has waited for 3 hours. For that, put `PUSHOVER_APP_TOKEN=` and
`PUSHOVER_USER_KEY=` in `~/auto-deploy/pushover.env`.
