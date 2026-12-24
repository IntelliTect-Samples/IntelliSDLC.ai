<!-- IntelliSDLC.ai global rules, part 6 of 6. Every part applies in every repository and folder. -->
## Shell and Tooling

- **PowerShell** is the default shell; fall back to bash when it is unavailable.
- **`gh` bodies always go through `--body-file`**, never inline `--body`: inline
  bodies lose newlines and, on Windows, garble Unicode. Build the whole body from
  scratch -- never read a PR body back with `--jq` and re-interpolate it. Write the
  file as UTF-8 without a BOM, and prefer ASCII (`--`, `->`) over em dashes and
  arrows.
- Prefer the `git` CLI for git operations.
