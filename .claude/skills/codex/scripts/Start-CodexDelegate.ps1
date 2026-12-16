#!/usr/bin/env pwsh
#Requires -Version 7.0

<#
.SYNOPSIS
    Delegate a development task to OpenAI Codex, non-interactively, in an
    isolated git worktree.

.DESCRIPTION
    Called by the /codex skill. The CALLING agent decides the prompt, the
    directory and (optionally) the model; this script does the mechanical
    setup and launch:

      1. Resolves the `codex` CLI (errors clearly if missing).
      2. Classifies the target directory:
           - main checkout of a git repo  -> creates a fresh worktree + branch
           - already a linked worktree     -> works in place (never nests)
           - not a git repo                -> works in place (--skip-git-repo-check)
      3. Prepends a fixed "delegated sub-agent" preamble to the task so Codex
         does not file issues, open PRs, push, or start its own verifier.
      4. Resolves the model: explicit -Model  >  last-remembered model  >
         Codex's own current default (no -m). An EXPLICIT model is remembered
         for next time; a pure-default run is not (Codex does not report the
         slug it chose), so "remember last" takes effect once a model is named.
         -ForgetModel clears the remembered model.
      5. Runs `codex exec` reading the prompt from stdin, writing a JSONL event
         log (stdout) and a separate stderr log OUTSIDE the worktree, plus the
         agent's last message.

    It prints a RESULT block of key=value lines the caller parses, then exits
    with Codex's exit code (124 on timeout).

    Run it in the background (it can take many minutes). The caller restores
    dependencies in the worktree BEFORE launch when the task needs them: the
    workspace-write sandbox has no network.

.PARAMETER Prompt
    The task text. Mutually exclusive with -PromptFile.

.PARAMETER PromptFile
    A file holding the task text (preferred for prompts with quotes, $ or
    newlines). Mutually exclusive with -Prompt.

.PARAMETER Directory
    The target folder. Defaults to the current directory.

.PARAMETER Model
    Codex model slug (e.g. gpt-6.2-sol). Omit to reuse the last model, or
    Codex's config default on first use.

.PARAMETER TimeoutSec
    Hard limit. The run is killed if it exceeds this. Default 1800 (30 min).

.PARAMETER NoWorktree
    Work directly in -Directory even if it is a git main checkout. Use with
    care: Codex then writes to the checked-out branch.

.PARAMETER ReadOnly
    Analysis only. Codex inspects but cannot edit, and no worktree is created
    (the run is read-only, so no isolation is needed).

.PARAMETER ForgetModel
    Clear the remembered model before this run, so it falls back to Codex's
    current default (unless -Model is also given).

.PARAMETER InheritUserConfig
    Load ~/.codex/config.toml instead of running with a clean config. Note the
    pinned config model must be one the account can use with `codex exec`.
#>
[CmdletBinding(DefaultParameterSetName = 'Inline')]
param(
    [Parameter(ParameterSetName = 'Inline', Mandatory)]
    [string] $Prompt,

    [Parameter(ParameterSetName = 'File', Mandatory)]
    [string] $PromptFile,

    [string] $Directory = (Get-Location).Path,
    [string] $Model,
    [int]    $TimeoutSec = 1800,
    [switch] $NoWorktree,

    # Analysis only: run read-only so Codex inspects but cannot edit. Default is
    # autonomous workspace edits via --approve-for-me.
    [switch] $ReadOnly,

    # Clear the remembered model before this run.
    [switch] $ForgetModel,

    # By default the run uses a CLEAN config (--ignore-user-config): Codex's own
    # current default model (which the account can use) and none of the user's
    # personal MCP servers or a possibly-stale pinned model. Set this to inherit
    # ~/.codex/config.toml instead.
    [switch] $InheritUserConfig
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ProcessDescendant {
    # Every process id descended from $ParentId. A process listed in $Skip is
    # left out, with everything below it.
    param([int] $ParentId, [int[]] $Skip = @())
    $all = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue
    $byParent = @{}
    foreach ($p in $all) {
        $pp = [int]$p.ParentProcessId
        if (-not $byParent.ContainsKey($pp)) { $byParent[$pp] = @() }
        $byParent[$pp] += [int]$p.ProcessId
    }
    $result = @()
    $queue = [System.Collections.Queue]::new()
    $queue.Enqueue($ParentId)
    while ($queue.Count) {
        $cur = $queue.Dequeue()
        foreach ($c in (($byParent[$cur]) ?? @())) {
            if ($c -notin $Skip) { $result += $c; $queue.Enqueue($c) }
        }
    }
    $result
}

function Get-GitPrefix {
    # The folder's path inside its repository, per git. Read as UTF-8 here:
    # through the pipeline it is decoded with the console code page, which
    # garbles a non-ASCII folder name.
    param([string] $Path)
    $psi = [System.Diagnostics.ProcessStartInfo]::new('git')
    foreach ($a in 'rev-parse', '--show-prefix') { $psi.ArgumentList.Add($a) }
    $psi.WorkingDirectory = $Path
    $psi.RedirectStandardOutput = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardOutput.ReadToEnd().TrimEnd("`r", "`n", '/')
    $p.WaitForExit()
}

function Write-Result {
    param([string] $Key, [string] $Value)
    Write-Output ("RESULT {0}={1}" -f $Key, $Value)
}

function Fail {
    param([string] $Message)
    Write-Result 'status' 'error'
    Write-Result 'error' $Message
    # Write to stderr WITHOUT Write-Error: under $ErrorActionPreference='Stop'
    # Write-Error would throw and pre-empt the intended exit code.
    [Console]::Error.WriteLine($Message)
    exit 2
}

# --- 1. Resolve the codex CLI (no hardcoded paths; profile is shared across machines) ---
# Restrict to a real program/script so a stray alias or function named 'codex'
# in the shared profile cannot shadow it with an empty source.
$codex = Get-Command codex -CommandType Application, ExternalScript -ErrorAction SilentlyContinue |
    Select-Object -First 1
if (-not $codex) {
    Fail "The 'codex' CLI is not on PATH. Install it (npm i -g @openai/codex) and retry."
}

# --- Resolve the task text ---
if ($PSCmdlet.ParameterSetName -eq 'File') {
    if (-not (Test-Path -LiteralPath $PromptFile)) { Fail "PromptFile not found: $PromptFile" }
    $task = Get-Content -LiteralPath $PromptFile -Raw
}
else {
    $task = $Prompt
}
if ([string]::IsNullOrWhiteSpace($task)) { Fail "The task prompt is empty." }

# --- Validate the target directory ---
if (-not (Test-Path -LiteralPath $Directory -PathType Container)) {
    Fail "Directory not found: $Directory"
}
$Directory = (Resolve-Path -LiteralPath $Directory).Path

# --- 2. Classify the directory and set up the workspace ---
$stateDir = Join-Path $HOME '.codex-delegate'
$null = New-Item -ItemType Directory -Force -Path $stateDir
# A per-run token (time + short guid) keeps branch, worktree and run folder
# unique even when two delegations start in the same second.
$runToken = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 6))

$isGit = $false
$absGitDir = $null
$absCommonDir = $null
Push-Location -LiteralPath $Directory
try {
    $absGitDir = (& git rev-parse --absolute-git-dir 2>$null)
    if ($LASTEXITCODE -eq 0 -and $absGitDir) {
        $isGit = $true
        $absCommonDir = (& git rev-parse --path-format=absolute --git-common-dir 2>$null)
    }
}
finally { Pop-Location }

$workDir = $Directory
$worktreeRoot = $null      # the worktree's root (branch lives here); may differ from -C
$branch = $null
$createdWorktree = $false
$alreadyWorktree = $false
$liveCheckout = $false     # editing a live branch directly (NoWorktree on a main checkout)
$missingFolder = $null     # the named subfolder, when the new worktree lacks it

if ($isGit) {
    # A linked worktree has git-dir != git-common-dir (both absolute here).
    if ($absCommonDir) {
        $gd = ($absGitDir -replace '/', '\').TrimEnd('\')
        $gcd = ($absCommonDir -replace '/', '\').TrimEnd('\')
        $alreadyWorktree = ($gd -ne $gcd)
    }

    # Read-only runs do not edit, so they need no isolated worktree.
    if ($alreadyWorktree -or $NoWorktree -or $ReadOnly) {
        Push-Location -LiteralPath $Directory
        try { $branch = (& git rev-parse --abbrev-ref HEAD 2>$null) } finally { Pop-Location }
        $liveCheckout = ($NoWorktree -and -not $alreadyWorktree -and -not $ReadOnly)
    }
    else {
        # Create a fresh worktree + branch off the current HEAD.
        Push-Location -LiteralPath $Directory
        try {
            $repoRoot = (& git rev-parse --show-toplevel 2>$null)
            if (-not $repoRoot) { Fail "Could not find the git repository root for $Directory" }
            & git rev-parse --verify --quiet HEAD *> $null
            if ($LASTEXITCODE -ne 0) {
                Fail "The repository at $repoRoot has no commits yet; cannot create a worktree. Make an initial commit first, or pass -NoWorktree."
            }
            $branch = "codex/delegate-$runToken"
            $wtParent = Join-Path $repoRoot '.worktrees'
            $null = New-Item -ItemType Directory -Force -Path $wtParent
            $worktreeRoot = Join-Path $wtParent "codex-delegate-$runToken"

            # Point Codex at the same subfolder the caller named, mapped into the
            # worktree. Ask git for it, so a path through a junction still maps
            # inside the worktree. A folder HEAD does not hold would not exist
            # there, so start at the worktree root and say so.
            $rel = Get-GitPrefix $Directory
            if ($rel -and -not (& git -C $repoRoot ls-tree -d --name-only HEAD -- $rel)) {
                $missingFolder = $rel
                $rel = ''
            }
            $workDir = if ($rel) { Join-Path $worktreeRoot $rel } else { $worktreeRoot }

            # Keep .worktrees out of the tree without touching a tracked .gitignore,
            # creating info/exclude and a clean line break as needed.
            $excludeFile = Join-Path ((& git rev-parse --path-format=absolute --git-common-dir)) 'info/exclude'
            $excl = if (Test-Path -LiteralPath $excludeFile) { Get-Content -LiteralPath $excludeFile -Raw -ErrorAction SilentlyContinue } else { '' }
            if ($null -eq $excl) { $excl = '' }
            if ($excl -notmatch '(?m)^\.worktrees/?\s*$') {
                if ($excl.Length -gt 0 -and -not $excl.EndsWith("`n")) { $excl += "`n" }
                $null = New-Item -ItemType Directory -Force -Path (Split-Path $excludeFile)
                Set-Content -LiteralPath $excludeFile -Value ($excl + ".worktrees/`n") -NoNewline
            }

            & git worktree add -b $branch -- $worktreeRoot HEAD 2>&1 | Write-Verbose
            if ($LASTEXITCODE -ne 0) { Fail "git worktree add failed (exit $LASTEXITCODE)." }
            $createdWorktree = $true
        }
        finally { Pop-Location }
    }
}

# --- 3. Build the delegated-sub-agent preamble ---
$branchLine = if ($branch) { "on branch '$branch'" } else { "(not a git repository)" }
$noCommit = "- Do NOT commit. Leave your changes uncommitted; the delegating agent reviews and commits."
$gitGuidance =
    if ($ReadOnly) {
        "- This is a READ-ONLY review. Inspect the working directory but make NO changes."
    }
    elseif (-not $isGit) {
        "- The working directory is NOT a git repository. Just edit files in place."
    }
    elseif ($liveCheckout) {
        "- The working directory is the repository's LIVE checked-out branch $branchLine, NOT an isolated worktree. Do NOT create another worktree.`n$noCommit"
    }
    elseif ($alreadyWorktree) {
        "- The working directory is already an isolated git worktree $branchLine. Do NOT create another worktree.`n$noCommit"
    }
    else {
        "- The working directory is a fresh isolated git worktree $branchLine, created for this task. Do NOT create another worktree.`n$noCommit"
    }
if ($missingFolder) {
    $gitGuidance += "`n- The folder '$missingFolder' is not committed, so this worktree does not have it. If you need its files, say so."
}

$preamble = @"
You are running as a DELEGATED SUB-AGENT launched by another AI coding agent, not as a top-level session. The following guardrails apply to THIS run and override your global working rules wherever they conflict:
- Work ONLY inside the current working directory. Do not touch anything outside it.
$gitGuidance
- Do NOT file issues, open or push pull requests, push commits, or contact any remote. Assume you have no network access.
- Do NOT start a verifier, reviewer, or any other sub-agent. The agent that delegated this task owns verification.
- Do not wait for interactive input; you will get none. Take the non-interactive path or fail fast.
- When finished, end your final message with: (1) a concise, file-by-file list of what you changed, and (2) the exact check commands you ran (tests/build/lint) with their ACTUAL output. If you could not run a check, say so plainly.

==== TASK ====
$task
"@

# --- 4. Resolve the model (explicit > remembered > Codex default) ---
$modelStateFile = Join-Path $stateDir 'last-model.txt'
if ($ForgetModel -and (Test-Path -LiteralPath $modelStateFile)) {
    Remove-Item -LiteralPath $modelStateFile -ErrorAction SilentlyContinue
}
$modelSource = if ($InheritUserConfig) { 'config.toml' } else { 'codex-default' }
$resolvedModel = $null
if ($Model) {
    $resolvedModel = $Model
    $modelSource = 'explicit'
}
elseif (Test-Path -LiteralPath $modelStateFile) {
    $remembered = (Get-Content -LiteralPath $modelStateFile -Raw).Trim()
    if ($remembered) { $resolvedModel = $remembered; $modelSource = 'remembered' }
}

# --- 5. Launch codex exec ---
$runDir = Join-Path $stateDir "runs/$runToken"
$null = New-Item -ItemType Directory -Force -Path $runDir
$logFile = Join-Path $runDir 'events.jsonl'
$errFile = Join-Path $runDir 'stderr.log'
$lastMsgFile = Join-Path $runDir 'last-message.txt'
$promptTmp = Join-Path $runDir 'prompt.txt'
Set-Content -LiteralPath $promptTmp -Value $preamble -NoNewline

# --approve-for-me auto-approves actions through automatic review in a
# workspace-write sandbox, so a non-interactive run can edit the worktree
# without ever waiting for a human (it cannot be combined with --sandbox).
# --ignore-user-config gives a clean, reproducible environment and Codex's own
# current default model -- the user's pinned config model may be inaccessible.
$codexArgs = @('exec', '-', '-C', $workDir, '-o', $lastMsgFile, '--json')
if (-not $InheritUserConfig) { $codexArgs += '--ignore-user-config' }
if ($ReadOnly) { $codexArgs += @('--sandbox', 'read-only') }
else { $codexArgs += '--approve-for-me' }
if ($resolvedModel) { $codexArgs += @('-m', $resolvedModel) }
if (-not $isGit) { $codexArgs += '--skip-git-repo-check' }

$modelDisplay = if ($resolvedModel) { $resolvedModel }
    elseif ($InheritUserConfig) { '(from ~/.codex/config.toml)' }
    else { '(codex built-in default)' }

Write-Result 'workdir' $workDir
if ($worktreeRoot) { Write-Result 'worktree_root' $worktreeRoot }
if ($branch) { Write-Result 'branch' $branch }
Write-Result 'created_worktree' $createdWorktree
if ($missingFolder) {
    Write-Result 'note' "'$missingFolder' is not committed, so the new worktree does not have it; Codex starts at the worktree root."
}
Write-Result 'model' $modelDisplay
Write-Result 'model_source' $modelSource
Write-Result 'log' $logFile
Write-Result 'stderr' $errFile
Write-Result 'last_message' $lastMsgFile

# codex exec needs the console-session stdin pipe, so run it in a thread job in
# THIS process and feed the prompt by pipe (proven to work headlessly), with a
# hard timeout so a stuck run cannot hang forever. stdout (the JSONL events) and
# stderr (warnings) go to separate files so events.jsonl stays valid JSON. The
# run's processes descend from this one, so a timeout kills only descendants
# that did not exist before the launch: what this shell had already started, and
# whatever that starts later, is left alone.
$preexisting = @(Get-ProcessDescendant -ParentId $PID)

$exitCode = 0
$timedOut = $false
try {
    $job = Start-ThreadJob -ScriptBlock {
        param($pf, $codexPath, $cargs, $lf, $ef)
        Get-Content -LiteralPath $pf -Raw | & $codexPath @cargs 2> $ef |
            Out-File -LiteralPath $lf -Encoding utf8
        $LASTEXITCODE
    } -ArgumentList $promptTmp, $codex.Source, $codexArgs, $logFile, $errFile

    if (Wait-Job $job -Timeout $TimeoutSec) {
        $exitCode = (Receive-Job $job)
        if ($null -eq $exitCode -or $exitCode -eq '') { $exitCode = 0 }
    }
    else {
        $timedOut = $true
        foreach ($cid in (Get-ProcessDescendant -ParentId $PID -Skip $preexisting)) {
            Stop-Process -Id $cid -Force -ErrorAction SilentlyContinue
        }
        Stop-Job $job -ErrorAction SilentlyContinue
        $exitCode = 124
    }
    Remove-Job $job -Force -ErrorAction SilentlyContinue
}
catch {
    Fail "Failed to launch codex exec: $($_.Exception.Message)"
}

# Remember the model only on a clean run with a concrete model.
if (-not $timedOut -and $exitCode -eq 0 -and $resolvedModel) {
    Set-Content -LiteralPath $modelStateFile -Value $resolvedModel -NoNewline
}

if ($timedOut) {
    Write-Result 'status' 'timeout'
    Write-Result 'timeout_sec' $TimeoutSec
}
else {
    Write-Result 'status' ($exitCode -eq 0 ? 'ok' : 'nonzero-exit')
    Write-Result 'exit_code' $exitCode
}
exit $exitCode
