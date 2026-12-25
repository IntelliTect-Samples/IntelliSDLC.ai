#Requires -Modules Pester

<#
    Behavior tests for Cleanup-Worktree.ps1's two safety gates:
    the capture guard (issue #371) and the safe-location check (issue #383).

    These exercise the functions directly rather than running the whole
    script, because its side effects are repo-wide (checkout, pull, branch
    deletion) and cannot be safely driven from a test.

    Every case here corresponds to a way a gate could be wrong in a manner
    that destroys data or blocks work forever -- not to a line of code.
#>

BeforeAll {
    $script:ScriptPath = Join-Path $PSScriptRoot 'Cleanup-Worktree.ps1'

    # Issue #383: the script returns early when dot-sourced, so its functions
    # load without the body running. This replaces the #371 loader, which cut
    # the file at the "Resolve context" banner and re-parsed the front half --
    # a text hack that would have silently loaded nothing had that banner
    # moved, and the tests would have failed obscurely rather than usefully.
    . $script:ScriptPath

    function New-TestWorktree {
        <# A real git repo, so `git status --ignored` behaves as in production. #>
        param([string[]]$IgnorePatterns = @('.har-captures/'))

        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("cwguard-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        Push-Location $dir
        try {
            & git init --quiet 2>$null
            & git config user.email 'test@example.com'
            & git config user.name 'Test'
            Set-Content -Path (Join-Path $dir '.gitignore') -Value $IgnorePatterns
            & git add -A 2>$null
            & git -c commit.gpgsign=false commit --quiet -m 'init' 2>$null
        }
        finally { Pop-Location }
        return $dir
    }

    function New-Capture {
        param([string]$WorktreePath, [string]$Relative, [int]$Bytes = 1024, [string]$Text)
        $full = Join-Path $WorktreePath $Relative
        New-Item -ItemType Directory -Path (Split-Path $full -Parent) -Force | Out-Null
        # -Text gives a capture its own content; without it every capture is the
        # same run of zero bytes, which cannot tell a copy from an original.
        if ($PSBoundParameters.ContainsKey('Text')) { [System.IO.File]::WriteAllText($full, $Text) }
        else { [System.IO.File]::WriteAllBytes($full, (New-Object byte[] $Bytes)) }
        return $full
    }

    function Add-TrackedCapture {
        <# A capture file the repository TRACKS: written, added and committed. #>
        param([string]$WorktreePath, [string]$Relative, [string]$Text)
        $full = New-Capture -WorktreePath $WorktreePath -Relative $Relative -Text $Text
        & git -C $WorktreePath add -A 2>$null
        & git -C $WorktreePath -c commit.gpgsign=false commit --quiet -m 'add tracked capture' 2>$null
        return $full
    }

    function Copy-ToBuildOutput {
        <# What a build does with a file marked "copy to output": a byte copy. #>
        param([string]$Source, [string]$WorktreePath, [string]$Relative)
        $full = Join-Path $WorktreePath $Relative
        New-Item -ItemType Directory -Path (Split-Path $full -Parent) -Force | Out-Null
        Copy-Item -LiteralPath $Source -Destination $full
        return $full
    }
}

Describe 'Get-WorktreeCaptureArtifact' {

    It 'finds a raw capture inside a gitignored store' {
        $wt = New-TestWorktree
        try {
            New-Capture -WorktreePath $wt -Relative '.har-captures/run-1/raw.har' | Out-Null
            $found = @(Get-WorktreeCaptureArtifact -WorktreePath $wt)
            $found.Count | Should -Be 1
            $found[0].Name | Should -Be 'raw.har'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'finds session.json, not only .har files' {
        # run-capture.sh counts sessions by session.json; a store can hold one
        # before its raw.har has been written.
        $wt = New-TestWorktree
        try {
            New-Capture -WorktreePath $wt -Relative '.har-captures/run-1/session.json' | Out-Null
            @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'finds a capture ignored as a FILE, not only one inside an ignored directory' {
        # `git status --ignored` reports a whole DIRECTORY when the ignore rule
        # names one (`.har-captures/`) and an individual FILE when the rule
        # names the file. Those are two branches in Get-WorktreeCaptureArtifact,
        # and only the directory branch was covered: the file branch checked the
        # .har extension alone, so a lone ignored session.json -- the artifact
        # that says what a capture was FOR -- was invisible to the guard.
        $wt = New-TestWorktree -IgnorePatterns @('session.json', '*.har')
        try {
            New-Capture -WorktreePath $wt -Relative 'session.json' | Out-Null
            @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count |
                Should -Be 1 -Because 'an ignored session.json is a capture artifact wherever it sits'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'returns nothing for a worktree with no captures' {
        $wt = New-TestWorktree
        try {
            @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 0
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'ignores a TRACKED .har file, because git already protects it' {
        $wt = New-TestWorktree
        try {
            $f = New-Capture -WorktreePath $wt -Relative 'docs/reference.har'
            Push-Location $wt
            & git add -A 2>$null
            & git -c commit.gpgsign=false commit --quiet -m 'add reference' 2>$null
            Pop-Location
            @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 0
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'treats a linked capture store as empty, so linked worktrees stay removable' {
        # The regression that matters most: following the link would refuse
        # every linked worktree forever AND risk deleting the shared store.
        $wt = New-TestWorktree
        $shared = Join-Path ([System.IO.Path]::GetTempPath()) ("cwshared-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $shared | Out-Null
        [System.IO.File]::WriteAllBytes((Join-Path $shared 'raw.har'), (New-Object byte[] 4096))
        try {
            $link = Join-Path $wt '.har-captures'
            cmd /c mklink /J "`"$link`"" "`"$shared`"" | Out-Null
            (Get-Item $link -Force).Attributes -band [System.IO.FileAttributes]::ReparsePoint |
                Should -Not -Be 0 -Because 'the test must actually create a reparse point'

            @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 0
            Test-Path (Join-Path $shared 'raw.har') | Should -BeTrue -Because 'the shared store must be untouched'
        }
        finally {
            cmd /c rmdir "`"$(Join-Path $wt '.har-captures')`"" 2>$null
            Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item $shared -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'counts every capture in a folder that git cannot read' {
        $wt = New-TestWorktree
        try {
            New-Capture -WorktreePath $wt -Relative '.har-captures/run-1/raw.har' | Out-Null
            Remove-Item (Join-Path $wt '.git') -Recurse -Force
            Set-Content (Join-Path $wt '.git') 'gitdir: /no/such/folder'
            & git -C $wt status 2>$null
            $LASTEXITCODE | Should -Not -Be 0 -Because 'git must fail for this case to exist'

            @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'returns nothing for a path that does not exist' {
        @(Get-WorktreeCaptureArtifact -WorktreePath (Join-Path ([System.IO.Path]::GetTempPath()) 'cwguard-absent')).Count |
            Should -Be 0
    }

    Context 'copies of tracked capture files (issue #611)' {
        # A project can keep trimmed, scrubbed capture files IN git and have a
        # build copy them into its output folder. Build output is gitignored,
        # so every build leaves ignored *.har files behind, each one a byte
        # copy of a file git already holds. Counting them refused every
        # worktree that had ever been built. The cases below come in pairs:
        # a copy that must be let through, and the near miss that must not.

        It 'does not count build-output copies that are byte-identical to tracked capture files' {
            $wt = New-TestWorktree -IgnorePatterns @('bin/', 'obj/')
            try {
                $refs = 'tests/Sample.Tests/References'
                $sources = @(
                    Add-TrackedCapture -WorktreePath $wt -Relative "$refs/login.har" -Text '{"log":{"entries":["login"]}}'
                    Add-TrackedCapture -WorktreePath $wt -Relative "$refs/search.har" -Text '{"log":{"entries":["search","more"]}}'
                    Add-TrackedCapture -WorktreePath $wt -Relative "$refs/session.json" -Text '{"site":"example"}'
                )
                foreach ($configuration in 'Debug', 'Release') {
                    foreach ($source in $sources) {
                        $relative = "tests/Sample.Tests/bin/$configuration/References/$(Split-Path $source -Leaf)"
                        Copy-ToBuildOutput -Source $source -WorktreePath $wt -Relative $relative | Out-Null
                    }
                }

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count |
                    Should -Be 0 -Because 'git already holds every byte of these six files'
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds an ignored capture whose content no tracked file has' {
            # The same LENGTH as the tracked file on purpose: a size match is
            # not a content match, and only identical content is safe to lose.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}' | Out-Null
                New-Capture -WorktreePath $wt -Relative 'bin/Debug/raw.har' -Text '{"entries":["bbbb"]}' | Out-Null

                $found = @(Get-WorktreeCaptureArtifact -WorktreePath $wt)
                $found.Count | Should -Be 1
                $found[0].Name | Should -Be 'raw.har'
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds a copy whose content has since changed' {
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                $copy = Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har'
                [System.IO.File]::WriteAllText($copy, '{"entries":["aaab"]}')   # one byte differs

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count |
                    Should -Be 1 -Because 'an edited copy is the only place its bytes exist'
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'reports only the real capture when it sits among copies' {
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Release/sample.har' | Out-Null
                New-Capture -WorktreePath $wt -Relative 'bin/Debug/raw.har' -Text '{"entries":["a real capture"]}' | Out-Null

                $found = @(Get-WorktreeCaptureArtifact -WorktreePath $wt)
                $found.Count | Should -Be 1
                $found[0].Name | Should -Be 'raw.har'
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds a capture whose name differs from a copy only by case' {
            # Where file names are case-sensitive, `raw.har` and `Raw.har` are
            # two files. Proving one of them a copy says nothing about the other.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                $bin = Join-Path $wt 'bin'
                New-Item -ItemType Directory -Path $bin | Out-Null
                if ($IsWindows) { & fsutil.exe file setCaseSensitiveInfo $bin enable *> $null }
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/raw.har' | Out-Null
                New-Capture -WorktreePath $wt -Relative 'bin/Raw.har' -Text '{"entries":["REAL"]}' | Out-Null
                if (@(Get-ChildItem -LiteralPath $bin -File).Count -ne 2) {
                    Set-ItResult -Skipped -Because 'this file system cannot hold two names that differ only by case'
                    return
                }

                $found = @(Get-WorktreeCaptureArtifact -WorktreePath $wt)
                $found.Count | Should -Be 1
                $found[0].Name | Should -BeExactly 'Raw.har'
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'recognises a copy when the tracked path has spaces and non-ASCII characters, whatever the console encoding' {
            # git quotes or escapes such a path in most of its output, and
            # PowerShell decodes what a native command prints with the CONSOLE's
            # encoding. On a console set to code page 437 -- usual where the
            # script runs unattended -- a UTF-8 path read that way arrives
            # garbled, and the tracked file is never found.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            $console = [Console]::OutputEncoding
            try {
                $folder = 'ref files/caf' + [char]0xE9
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative "$folder/sample one.har" -Text '{"entries":["aaaa"]}'
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative "bin/$folder/sample one.har" | Out-Null

                foreach ($codePage in 437, 65001) {
                    [Console]::OutputEncoding = [System.Text.Encoding]::GetEncoding($codePage)
                    @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count |
                        Should -Be 0 -Because "the console encoding is code page $codePage"
                }
            }
            finally {
                [Console]::OutputEncoding = $console
                Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        It 'recognises a copy in a checkout that converts line endings' {
            # `text eol=crlf` stores LF in the blob and keeps CRLF in the working
            # tree, so the build's byte copy does not hash to the blob git holds.
            # Comparing a copy's raw bytes with blob ids alone would go on
            # refusing every built worktree in such a checkout.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                Set-Content -Path (Join-Path $wt '.gitattributes') -Value '*.har text eol=crlf'
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text "{`r`n  `"entries`": []`r`n}`r`n"
                # Preconditions, so the test cannot pass vacuously.
                $blob = & git -C $wt rev-parse 'HEAD:refs/sample.har'
                & git -C $wt hash-object --no-filters -- 'refs/sample.har' |
                    Should -Not -Be $blob -Because 'the working file must differ from the stored blob for this case to exist'
                & git -C $wt status --porcelain |
                    Should -BeNullOrEmpty -Because 'git must still report the working file as unmodified'
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 0
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds a capture that differs from a tracked one only in its line endings' {
            # The near miss of the case above. Run through git's own line-ending
            # conversion, this file and the tracked one come out identical --
            # but they are not the same bytes, so one of them exists nowhere else.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                Set-Content -Path (Join-Path $wt '.gitattributes') -Value '*.har text eol=crlf'
                Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text "{`r`n  `"entries`": []`r`n}`r`n" | Out-Null
                New-Capture -WorktreePath $wt -Relative 'bin/Debug/sample.har' -Text "{`r`n  `"entries`": []`n}`r`n" | Out-Null
                # Precondition: git itself would call the two the same content.
                & git -C $wt hash-object -- 'bin/Debug/sample.har' |
                    Should -Be (& git -C $wt rev-parse 'HEAD:refs/sample.har')

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds a copy of a tracked capture whose change is not committed' {
            # The copy matches the working file, but git does not hold that
            # content: it exists in the working tree and its copies only.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                [System.IO.File]::WriteAllText($tracked, '{"entries":["edit"]}')
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds a copy of a capture that is staged but not committed' {
            # Removing a worktree removes its index too. A blob only the index
            # refers to is left unreachable, for garbage collection to delete.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                $tracked = New-Capture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                & git -C $wt add -A 2>$null
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds a copy when what git holds is not what the tracked file contains' {
            # A clean filter that scrubs on commit. git reports the tracked file
            # unmodified, yet HEAD holds the scrubbed text: the unscrubbed bytes
            # exist in the working file and its copies only, and no checkout
            # gives them back.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                Set-Content -Path (Join-Path $wt '.gitattributes') -Value '*.har filter=scrub'
                & git -C $wt config filter.scrub.clean 'sed s/SECRET//g'
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text 'dataSECRETdata'
                # Preconditions, so the test cannot pass vacuously.
                & git -C $wt cat-file -p 'HEAD:refs/sample.har' |
                    Should -Be 'datadata' -Because 'the filter must have scrubbed what was committed'
                & git -C $wt status --porcelain |
                    Should -BeNullOrEmpty -Because 'git must still report the working file as unmodified'
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds a copy of a tracked file whose line endings a checkout would rewrite' {
            # Mixed line endings under `text eol=crlf`. git stores LF throughout
            # and reports the file unmodified, but a checkout would write CRLF
            # throughout: the mixed bytes cannot be had back from git.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                Set-Content -Path (Join-Path $wt '.gitattributes') -Value '*.har text eol=crlf'
                & git -C $wt config core.safecrlf false
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text "a`r`nb`nc`r`n"
                & git -C $wt status --porcelain |
                    Should -BeNullOrEmpty -Because 'git must still report the working file as unmodified'
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'counts a copy when git cannot produce the bytes a checkout would write' {
            # Fail safe again. A smudge filter that fails -- a store that is
            # offline, a tool that is missing -- means git cannot show what it
            # would check out, so nothing is proved.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                Set-Content -Path (Join-Path $wt '.gitattributes') -Value '*.har filter=broken'
                & git -C $wt config filter.broken.clean cat
                & git -C $wt config filter.broken.smudge 'exit 1'
                & git -C $wt config filter.broken.required true
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                # Preconditions, so the test cannot pass vacuously.
                & git -C $wt cat-file --filters 'HEAD:refs/sample.har' 2>$null | Out-Null
                $LASTEXITCODE | Should -Not -Be 0 -Because 'the smudge filter must fail for this case to exist'
                & git -C $wt status --porcelain |
                    Should -BeNullOrEmpty -Because 'git must still report the working file as unmodified'
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still finds a copy whose tracked original is no longer on disk' {
            # The exemption rests on a tracked file that is there to compare
            # with. Without it nothing shows whose bytes the copy holds.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null
                Remove-Item -LiteralPath $tracked

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'lets a copy through when its original is committed but no longer in the index' {
            # `git rm --cached` leaves the file on disk and HEAD as it was. HEAD,
            # not the index, is what outlives the worktree, and HEAD can still
            # reproduce these bytes. The staged removal itself is the consent
            # gate's business, not this guard's.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            try {
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null
                & git -C $wt rm --cached --quiet -- 'refs/sample.har' 2>$null
                (& git -C $wt status --porcelain) -join ' ' |
                    Should -Match 'D  refs/sample\.har' -Because 'the removal must be staged for this case to exist'

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 0
            }
            finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
        }

        # The two cases below make a file unreadable by holding it open
        # exclusively, which only Windows enforces against other processes.

        It 'believes nothing git said in a run that failed, rather than assuming the rest is safe' -Skip:(-not $IsWindows) {
            # Fail safe: a file leaves the list on proof only. git cannot hash a
            # file another process holds exclusively, so it stops at the second
            # original -- and the answer it had already given for the first is
            # not believed either: a git run that failed has proved nothing.
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            $lock = $null
            try {
                $first = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/a.har' -Text '{"entries":["aaaa"]}'
                $second = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/b.har' -Text '{"entries":["bbbbbb"]}'
                Copy-ToBuildOutput -Source $first -WorktreePath $wt -Relative 'bin/Debug/a.har' | Out-Null
                Copy-ToBuildOutput -Source $second -WorktreePath $wt -Relative 'bin/Debug/b.har' | Out-Null
                $lock = [System.IO.File]::Open($second, 'Open', 'Read', 'None')

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 2
            }
            finally {
                if ($lock) { $lock.Dispose() }
                Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        It 'counts a copy that cannot itself be read' -Skip:(-not $IsWindows) {
            $wt = New-TestWorktree -IgnorePatterns @('bin/')
            $lock = $null
            try {
                $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
                $copy = Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har'
                $lock = [System.IO.File]::Open($copy, 'Open', 'Read', 'None')

                @(Get-WorktreeCaptureArtifact -WorktreePath $wt).Count | Should -Be 1
            }
            finally {
                if ($lock) { $lock.Dispose() }
                Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

Describe 'Assert-WorktreeCaptureSafe' {

    It 'throws when the worktree holds raw captures' {
        $wt = New-TestWorktree
        try {
            New-Capture -WorktreePath $wt -Relative '.har-captures/run-1/raw.har' -Bytes 2048 | Out-Null
            { Assert-WorktreeCaptureSafe -WorktreePath $wt } | Should -Throw
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'names the count and the remedy so the operator can act on the refusal' {
        $wt = New-TestWorktree
        try {
            New-Capture -WorktreePath $wt -Relative '.har-captures/run-1/raw.har' | Out-Null
            New-Capture -WorktreePath $wt -Relative '.har-captures/run-2/raw.har' | Out-Null
            $err = { Assert-WorktreeCaptureSafe -WorktreePath $wt } | Should -Throw -PassThru
            $text = $err.Exception.Message
            $text | Should -Match '2 raw capture file'
            $text | Should -Match 'shared capture store'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'does not throw when there is nothing to lose' {
        $wt = New-TestWorktree
        try {
            { Assert-WorktreeCaptureSafe -WorktreePath $wt } | Should -Not -Throw
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'warns instead of throwing under -DryRun, so the check can audit safely' {
        $wt = New-TestWorktree
        try {
            New-Capture -WorktreePath $wt -Relative '.har-captures/run-1/raw.har' | Out-Null
            { Assert-WorktreeCaptureSafe -WorktreePath $wt -DryRun -WarningAction SilentlyContinue } |
                Should -Not -Throw
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'scales the size unit, so a small capture does not report "0 MB"' {
        # A refusal that says "0 MB" reads like a rounding bug and invites the
        # operator to dismiss it.
        $wt = New-TestWorktree
        try {
            New-Capture -WorktreePath $wt -Relative '.har-captures/run-1/raw.har' -Bytes 2048 | Out-Null
            $err = { Assert-WorktreeCaptureSafe -WorktreePath $wt } | Should -Throw -PassThru
            $err.Exception.Message | Should -Not -Match '0 MB'
            $err.Exception.Message | Should -Match '2 KB'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'does not refuse a worktree whose only captures are copies of tracked files' {
        # Issue #611: build output holding copies of tracked capture files is
        # not a reason to keep a worktree.
        $wt = New-TestWorktree -IgnorePatterns @('bin/')
        try {
            $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
            Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null
            Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Release/sample.har' | Out-Null

            { Assert-WorktreeCaptureSafe -WorktreePath $wt } | Should -Not -Throw
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'refuses for the real capture alone when copies sit beside it' {
        # The count is what the operator has to go and move; copies of tracked
        # files in it would send them looking for captures that are not there.
        $wt = New-TestWorktree -IgnorePatterns @('bin/')
        try {
            $tracked = Add-TrackedCapture -WorktreePath $wt -Relative 'refs/sample.har' -Text '{"entries":["aaaa"]}'
            Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Debug/sample.har' | Out-Null
            Copy-ToBuildOutput -Source $tracked -WorktreePath $wt -Relative 'bin/Release/sample.har' | Out-Null
            New-Capture -WorktreePath $wt -Relative 'bin/Debug/raw.har' -Text '{"entries":["a real capture"]}' | Out-Null

            $err = { Assert-WorktreeCaptureSafe -WorktreePath $wt } | Should -Throw -PassThru
            $err.Exception.Message | Should -Match 'holds 1 raw capture file'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Cleanup-Worktree.ps1 wiring' {

    It 'guards every worktree-removal site' {
        # A guard that covers only the targeted path would still let -Sweep
        # destroy captures, which is how a sweep would repeat issue #371.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        ([regex]::Matches($raw, 'Assert-WorktreeCaptureSafe -WorktreePath')).Count |
            Should -Be 3 -Because 'the targeted removal and both sweep removals must each be guarded'
    }

    It 'guards before EVERY --force retry, not just the first' {
        # `worktree remove` refusing is not enough: the script escalates to
        # --force on refusal, so a git-layer guard defeats itself.
        #
        # Checked PER SITE, not on first occurrence. An earlier version compared
        # $raw.IndexOf(guard) with $raw.IndexOf(force): both resolve to the
        # TARGETED path, so swapping the guard and the --force call at either
        # SWEEP site left this test green -- and the sweep sites are the
        # unattended ones, where an unsupervised regression costs the most.
        #
        # The property is interleaving: walking the file, each --force call must
        # be preceded by a guard that comes after the previous --force. Offsets
        # rather than line numbers, so the assertion survives reformatting.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        $guards = @([regex]::Matches($raw, 'Assert-WorktreeCaptureSafe -WorktreePath') |
            ForEach-Object { $_.Index })
        $forces = @([regex]::Matches($raw, "'worktree', 'remove', '--force'") |
            ForEach-Object { $_.Index })

        $guards.Count | Should -Be 3 -Because 'each removal site needs its own guard'
        $forces.Count | Should -Be 3 -Because 'the targeted retry and both sweep removals force'

        $previousForce = -1
        foreach ($force in $forces) {
            $own = @($guards | Where-Object { $_ -lt $force -and $_ -gt $previousForce })
            $own.Count | Should -BeGreaterThan 0 -Because (
                "the --force call at offset $force must be preceded by its OWN guard, " +
                'not merely by the guard belonging to an earlier site')
            $previousForce = $force
        }
    }

    It 'adds no new command-line option' {
        # Adding a flag is an API decision requiring explicit human approval.
        # The refusal's remedy is to move the captures, not to pass a switch.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        $raw | Should -Not -Match 'AllowCaptureLoss|SkipCaptureCheck|IgnoreCaptures'
    }
}

# --- Issue #383: safe-location recognition -------------------------------

Describe 'ConvertTo-NormalizedPath' {
    It 'strips a trailing backslash' {
        ConvertTo-NormalizedPath -Path 'C:\Git\Repo\' | Should -Be 'C:\Git\Repo'
    }

    It 'strips a trailing forward slash' {
        ConvertTo-NormalizedPath -Path 'C:/Git/Repo/' | Should -Be 'C:\Git\Repo'
    }

    It 'converts forward slashes to backslashes (git porcelain format)' {
        ConvertTo-NormalizedPath -Path 'C:/Git/Repo/.worktrees/foo' |
            Should -Be 'C:\Git\Repo\.worktrees\foo'
    }

    It 'returns empty for empty input' {
        ConvertTo-NormalizedPath -Path '' | Should -Be ''
    }
}

Describe 'Test-WorktreeInSafeLocation' {

    Context 'Legit {repo}\.worktrees\{slug} layout (regression)' {
        It 'accepts a worktree directly under .worktrees/' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Git\MyRepo\.worktrees\42-feature' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @() |
                Should -BeTrue
        }

        It 'accepts a nested worktree under .worktrees/' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Git\MyRepo\.worktrees\group\42-feature' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @() |
                Should -BeTrue
        }

        It 'accepts .worktrees/ layout even when git porcelain uses forward slashes' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:/Git/MyRepo/.worktrees/42-feature' `
                -MainRepoRoot  'C:/Git/MyRepo' `
                -RegisteredWorktreePaths @() |
                Should -BeTrue
        }
    }

    Context 'Legit Copilot desktop app layout' {
        It 'accepts **\copilot-worktrees\{repoName}\{slug} when git worktree list registers it' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Users\Me\copilot-worktrees\MyRepo\musical-adventure' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @('C:\Users\Me\copilot-worktrees\MyRepo\musical-adventure') |
                Should -BeTrue
        }

        It 'accepts the {mainRepoRoot}\..\copilot-worktrees\{repoName}\{slug} variant when registered' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Git\copilot-worktrees\MyRepo\my-slug' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @('C:\Git\copilot-worktrees\MyRepo\my-slug') |
                Should -BeTrue
        }

        It 'accepts when the registered list uses forward-slash porcelain output' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Users\Me\copilot-worktrees\MyRepo\musical-adventure' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @('C:/Users/Me/copilot-worktrees/MyRepo/musical-adventure') |
                Should -BeTrue
        }

        It 'is case-insensitive on the copilot-worktrees segment' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Users\Me\Copilot-Worktrees\MyRepo\slug' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @('C:\Users\Me\Copilot-Worktrees\MyRepo\slug') |
                Should -BeTrue
        }
    }

    Context 'copilot-worktrees segment without git registration' {
        It 'rejects a **\copilot-worktrees path that git does NOT list' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Users\Me\copilot-worktrees\MyRepo\stray' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @('C:\Users\Me\copilot-worktrees\MyRepo\real') |
                Should -BeFalse
        }

        It 'rejects a copilot-worktrees path for a different repo name' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Users\Me\copilot-worktrees\OtherRepo\slug' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @('C:\Users\Me\copilot-worktrees\OtherRepo\slug') |
                Should -BeFalse
        }

        It 'rejects when the registered-list is empty' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Users\Me\copilot-worktrees\MyRepo\slug' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @() |
                Should -BeFalse
        }
    }

    Context 'Off-tree foreign paths' {
        It 'rejects an unrelated off-tree path' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Temp\bogus\MyRepo-checkout' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @('C:\Temp\bogus\MyRepo-checkout') |
                Should -BeFalse
        }

        It 'rejects a sibling directory that resembles .worktrees but is not' {
            Test-WorktreeInSafeLocation `
                -WorktreePath 'C:\Git\MyRepo.worktrees-backup\42' `
                -MainRepoRoot  'C:\Git\MyRepo' `
                -RegisteredWorktreePaths @() |
                Should -BeFalse
        }
    }
}

# --- Issue #392: uncommitted-work guard ------------------------------------

Describe 'Get-WorktreeDirtyState' {

    It 'reports a clean worktree as clean' {
        $wt = New-TestWorktree
        try {
            $state = Get-WorktreeDirtyState -WorktreePath $wt
            @($state.Tracked).Count | Should -Be 0
            @($state.Untracked).Count | Should -Be 0
            $state.Unknown | Should -BeFalse
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'classifies a MODIFIED tracked file as tracked work, not as untracked' {
        # The whole point of the split: this is the case that is unrecoverable.
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# edited')
            $state = Get-WorktreeDirtyState -WorktreePath $wt
            @($state.Tracked).Count | Should -Be 1
            @($state.Tracked)[0] | Should -Match '\.gitignore'
            @($state.Untracked).Count | Should -Be 0
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'classifies a STAGED addition as tracked work' {
        # Staged-but-uncommitted survives in the object store, but the operator
        # still loses the index state and the intent; it is not build output.
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt 'new.txt') -Value 'x'
            Push-Location $wt; & git add new.txt 2>$null; Pop-Location
            $state = Get-WorktreeDirtyState -WorktreePath $wt
            @($state.Tracked).Count | Should -Be 1
            @($state.Untracked).Count | Should -Be 0
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'classifies an UNTRACKED file as untracked, so build output does not block cleanup' {
        # The other half of the distinction. If this collapsed into Tracked,
        # every worktree with a bin/ directory would demand consent and the
        # gate would be trained away.
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt 'scratch.txt') -Value 'x'
            $state = Get-WorktreeDirtyState -WorktreePath $wt
            @($state.Untracked).Count | Should -Be 1
            @($state.Tracked).Count | Should -Be 0
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'reports nothing for a path that is not on disk' {
        $state = Get-WorktreeDirtyState -WorktreePath (Join-Path ([System.IO.Path]::GetTempPath()) 'cwdirty-absent')
        @($state.Tracked).Count | Should -Be 0
        $state.Unknown | Should -BeFalse
    }

    It 'reports Unknown -- not clean -- when git cannot answer for an existing path' {
        # "No output" is the failure mode this script's own banner is about.
        # A directory git refuses to report on must not read as empty.
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("cwdirty-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        Set-Content -Path (Join-Path $dir 'work.txt') -Value 'unsaved'
        try {
            $state = Get-WorktreeDirtyState -WorktreePath $dir
            $state.Unknown | Should -BeTrue -Because 'a non-repository directory is unknown, not clean'
        }
        finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Assert-WorktreeRemovalConsent' {

    BeforeEach {
        # Default posture for these cases: nobody is watching. Individual
        # interactive cases override it.
        Mock -CommandName Test-CleanupInteractive -MockWith { $false }
    }

    It 'does not block a clean worktree' {
        $wt = New-TestWorktree
        try { { Assert-WorktreeRemovalConsent -WorktreePath $wt } | Should -Not -Throw }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'does not block on UNTRACKED files alone, even non-interactively' {
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt 'obj-output.txt') -Value 'x'
            { Assert-WorktreeRemovalConsent -WorktreePath $wt } |
                Should -Not -Throw -Because 'build output is a nuisance, not work'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'FAILS non-interactively when tracked changes would be destroyed' {
        # The 2026-09-02 loss, in a fixture: a merge-then-cleanup run with no
        # human attached, over a worktree the authoring agent was still editing.
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            $err = { Assert-WorktreeRemovalConsent -WorktreePath $wt -WarningAction SilentlyContinue } |
                Should -Throw -PassThru
            $err.Exception.Message | Should -Match 'Refusing to force-remove'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'names the dirty files and the flag that would authorise the loss' {
        # A refusal the operator cannot act on is just an outage.
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            $err = { Assert-WorktreeRemovalConsent -WorktreePath $wt -WarningAction SilentlyContinue } |
                Should -Throw -PassThru
            $err.Exception.Message | Should -Match '\.gitignore'
            $err.Exception.Message | Should -Match '-Force'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'reports file NAMES and never file CONTENTS' {
        # This text lands in terminals, transcripts and CI logs.
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', 'SUPERSECRETPAYLOAD')
            $err = { Assert-WorktreeRemovalConsent -WorktreePath $wt -WarningAction SilentlyContinue } |
                Should -Throw -PassThru
            $err.Exception.Message | Should -Not -Match 'SUPERSECRETPAYLOAD'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'treats an Unknown state as work at risk, not as consent to proceed' {
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("cwdirty-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            { Assert-WorktreeRemovalConsent -WorktreePath $dir -WarningAction SilentlyContinue } | Should -Throw
        }
        finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'proceeds under -Force, because -Force is the authorisation' {
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            { Assert-WorktreeRemovalConsent -WorktreePath $wt -Force -WarningAction SilentlyContinue } |
                Should -Not -Throw
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'still says what -Force is about to destroy' {
        # Authorised is not the same as unreported: #392 is as much about the
        # silence as about the escalation.
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            $warnings = @()
            Assert-WorktreeRemovalConsent -WorktreePath $wt -Force -WarningVariable warnings -WarningAction SilentlyContinue
            ($warnings -join ' ') | Should -Match '\.gitignore'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'reports instead of throwing under -DryRun, so an audit run can finish' {
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            { Assert-WorktreeRemovalConsent -WorktreePath $wt -DryRun -WarningAction SilentlyContinue } |
                Should -Not -Throw
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'prompts, and proceeds, when a human is attached and says yes' {
        $wt = New-TestWorktree
        try {
            Mock -CommandName Test-CleanupInteractive -MockWith { $true }
            Mock -CommandName Confirm-WorktreeDirtyDiscard -MockWith { $true }
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            { Assert-WorktreeRemovalConsent -WorktreePath $wt -Cmdlet ([pscustomobject]@{}) -WarningAction SilentlyContinue } |
                Should -Not -Throw
            Should -Invoke -CommandName Confirm-WorktreeDirtyDiscard -Times 1 -Exactly
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'aborts when the human says no' {
        $wt = New-TestWorktree
        try {
            Mock -CommandName Test-CleanupInteractive -MockWith { $true }
            Mock -CommandName Confirm-WorktreeDirtyDiscard -MockWith { $false }
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            $err = { Assert-WorktreeRemovalConsent -WorktreePath $wt -Cmdlet ([pscustomobject]@{}) -WarningAction SilentlyContinue } |
                Should -Throw -PassThru
            $err.Exception.Message | Should -Match 'Aborted at operator request'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'shows the human the file list rather than asking blind' {
        $wt = New-TestWorktree
        try {
            $script:PromptedReport = $null
            Mock -CommandName Test-CleanupInteractive -MockWith { $true }
            Mock -CommandName Confirm-WorktreeDirtyDiscard -MockWith { $script:PromptedReport = $Report; $true }
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            Assert-WorktreeRemovalConsent -WorktreePath $wt -Cmdlet ([pscustomobject]@{}) -WarningAction SilentlyContinue
            $script:PromptedReport | Should -Match '\.gitignore'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'never prompts when nothing can answer, even if the console looks interactive' {
        # -Cmdlet absent means there is no ShouldContinue to reach. Prompting
        # anyway would hang an unattended run rather than failing it.
        $wt = New-TestWorktree
        try {
            Mock -CommandName Test-CleanupInteractive -MockWith { $true }
            Mock -CommandName Confirm-WorktreeDirtyDiscard -MockWith { $true }
            Set-Content -Path (Join-Path $wt '.gitignore') -Value @('.har-captures/', '# mid-edit')
            { Assert-WorktreeRemovalConsent -WorktreePath $wt -WarningAction SilentlyContinue } | Should -Throw
            Should -Invoke -CommandName Confirm-WorktreeDirtyDiscard -Times 0 -Exactly
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Cleanup-Worktree.ps1 consent wiring' {

    It 'gates every --force removal on consent, per site' {
        # Same interleaving property as the capture guard, for the same reason:
        # the sweep sites are the unattended ones, and a first-occurrence check
        # would pass while both of them ran unguarded.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        $consents = @([regex]::Matches($raw, 'Assert-WorktreeRemovalConsent -WorktreePath') |
            ForEach-Object { $_.Index })
        $forces = @([regex]::Matches($raw, "'worktree', 'remove', '--force'") |
            ForEach-Object { $_.Index })

        $consents.Count | Should -Be 3 -Because 'the targeted retry and both sweep removals each need consent'
        $forces.Count | Should -Be 3

        $previousForce = -1
        foreach ($force in $forces) {
            $own = @($consents | Where-Object { $_ -lt $force -and $_ -gt $previousForce })
            $own.Count | Should -BeGreaterThan 0 -Because (
                "the --force call at offset $force must be preceded by its OWN consent gate")
            $previousForce = $force
        }
    }

    It 'keeps the capture guard ahead of the consent gate at every site' {
        # Ordering between the two guards is itself a property: "that worktree
        # holds a capture that exists nowhere else" is a refusal no prompt
        # should be able to override, so it must be reached first.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        $guards = @([regex]::Matches($raw, 'Assert-WorktreeCaptureSafe -WorktreePath') | ForEach-Object { $_.Index })
        $consents = @([regex]::Matches($raw, 'Assert-WorktreeRemovalConsent -WorktreePath') | ForEach-Object { $_.Index })
        $guards.Count | Should -Be 3
        $consents.Count | Should -Be 3
        for ($i = 0; $i -lt 3; $i++) {
            $guards[$i] | Should -BeLessThan $consents[$i]
        }
    }

    It 'passes the operator -Force through to the consent gate at every site' {
        # A gate that always saw $false would fail an authorised run; one that
        # always saw $true would be no gate at all.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        ([regex]::Matches($raw, 'Assert-WorktreeRemovalConsent[^\r\n]*-Force:\$Force')).Count |
            Should -Be 3
    }

    It 'documents that -Force now also authorises destroying uncommitted work' {
        # The widening is only legitimate if the help says so.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        $forceHelp = [regex]::Match($raw, '(?s)\.PARAMETER Force(.*?)\.PARAMETER KeepBranch').Groups[1].Value
        $forceHelp | Should -Match 'uncommitted'
        $forceHelp | Should -Match 'TRACKED'
    }

    It 'adds no new command-line option for either issue' {
        # The parameter block is the API. Pinned by name, so a new switch
        # cannot slip in under a name no negative match anticipated.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        $block = [regex]::Match($raw, '(?s)\[CmdletBinding\(\)\]\s*param\((.*?)\r?\n\)').Groups[1].Value
        $names = @([regex]::Matches($block, '\$(\w+)') | ForEach-Object { $_.Groups[1].Value })
        ($names -join ',') | Should -Be 'Branch,WorktreePath,DefaultBranch,Force,KeepBranch,SkipPull,AllowOutsideWorktreesDir,Sweep,DryRun'
    }
}

Describe 'Issue #390: case-sensitivity comes from the operator' {

    It 'carries no inline (?i) flag anywhere in the script' {
        # Redundant under -match/-notmatch, and a trap for the next edit: a
        # reader switching to -cnotmatch for real case sensitivity would get
        # none. NOTE for ablation: deleting the flag changes no behaviour, so
        # a mutation test on the flag itself proves nothing -- the behavioural
        # case is 'is case-insensitive on the copilot-worktrees segment'
        # above, which only bites when the OPERATOR is changed to -cnotmatch.
        # Comment lines are excluded on purpose: the comment left at the fix
        # site NAMES the flag in order to warn the next reader off re-adding
        # it, and a check that banned the word would ban its own explanation.
        $code = @(Get-Content -LiteralPath $script:ScriptPath |
            Where-Object { $_.TrimStart() -notlike '#*' })
        ($code -join "`n") | Should -Not -Match '\(\?i\)'
    }
}

# --- Independent-review findings (PR #433) --------------------------------

Describe 'Format-PorcelainPath' {

    It 'unwraps the quotes git puts around a path with spaces' {
        Format-PorcelainPath -Path '"my file.txt"' | Should -Be 'my file.txt'
    }

    It 'leaves an ordinary path alone' {
        Format-PorcelainPath -Path 'src/app.ps1' | Should -Be 'src/app.ps1'
    }

    It 'leaves a RENAME line intact rather than eating one quote from each end' {
        # `old -> new` can be quoted on either side; a blind Trim would strip
        # the outermost quote of each path and leave the inner ones, which is
        # worse than doing nothing.
        Format-PorcelainPath -Path '"old name.txt" -> "new name.txt"' |
            Should -Be '"old name.txt" -> "new name.txt"'
    }
}

Describe 'Dirty report legibility' {

    It 'names a non-ASCII file as itself, not as octal escapes' {
        # The operator is being asked to authorise destroying these files.
        # "caf\303\251.txt" is not a name anyone can recognise, and git emits
        # exactly that unless core.quotepath is turned off.
        $wt = New-TestWorktree
        try {
            $name = [string]([char]0x63 + [char]0x61 + [char]0x66 + [char]0xE9) + '.txt'
            $full = Join-Path $wt $name
            [System.IO.File]::WriteAllText($full, 'v1', [System.Text.Encoding]::UTF8)
            Push-Location $wt
            & git add -A 2>$null
            & git -c commit.gpgsign=false commit --quiet -m 'add' 2>$null
            Pop-Location
            [System.IO.File]::WriteAllText($full, 'v2', [System.Text.Encoding]::UTF8)

            $state = Get-WorktreeDirtyState -WorktreePath $wt
            @($state.Tracked).Count | Should -Be 1
            @($state.Tracked)[0] | Should -Match ([regex]::Escape($name))
            @($state.Tracked)[0] | Should -Not -Match '\\303'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'truncates a long list and says how many it withheld' {
        # An unbounded list buries the decision it exists to inform.
        $wt = New-TestWorktree
        try {
            1..25 | ForEach-Object { Set-Content -Path (Join-Path $wt "f$_.txt") -Value 'v1' }
            Push-Location $wt
            & git add -A 2>$null
            & git -c commit.gpgsign=false commit --quiet -m 'add' 2>$null
            Pop-Location
            1..25 | ForEach-Object { Set-Content -Path (Join-Path $wt "f$_.txt") -Value 'v2' }

            $state = Get-WorktreeDirtyState -WorktreePath $wt
            @($state.Tracked).Count | Should -Be 25
            $report = Format-WorktreeDirtyReport -WorktreePath $wt -DirtyState $state
            $report | Should -Match '25 uncommitted change'
            $report | Should -Match 'and 5 more'
            # The count of listed entries must be the cap, not the total.
            @($report -split "`r?`n" | Where-Object { $_ -match '^\s{4}\s*M\s' }).Count |
                Should -Be 20
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It 'says "Would discard" under -DryRun, because a dry run discards nothing' {
        $wt = New-TestWorktree
        try {
            Set-Content -Path (Join-Path $wt 'obj-output.txt') -Value 'x'
            $out = Assert-WorktreeRemovalConsent -WorktreePath $wt -DryRun 6>&1 |
                ForEach-Object { "$_" }
            ($out -join ' ') | Should -Match 'Would discard'
            ($out -join ' ') | Should -Not -Match 'Discarding'
        }
        finally { Remove-Item $wt -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Targeted-site path resolution' {

    It 'hands the consent gate the RESOLVED worktree path, as the capture guard does' {
        # The script may Set-Location to the main repo root before this point,
        # so a relative -WorktreePath no longer means what the operator typed.
        # A guard pointed at the wrong directory answers "nothing to lose".
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        $raw | Should -Match 'Assert-WorktreeRemovalConsent -WorktreePath \$absWorktree'
        $raw | Should -Not -Match 'Assert-WorktreeRemovalConsent -WorktreePath \$WorktreePath '
    }

    It 'force-removes the SAME path the consent gate inspected' {
        # A gate that inspects one directory while the command deletes another
        # is the defect this whole change is about. Pinned so the pair cannot
        # drift back apart -- and so nobody "fixes" the gate to match the call.
        $raw = Get-Content -LiteralPath $script:ScriptPath -Raw
        $raw | Should -Match "'worktree', 'remove', '--force', \`$absWorktree"
    }
}

# --- Issue #551: rebase-merged branches ------------------------------------

Describe 'Issue #551: the branch delete is earned by a content check' {

    BeforeAll {
        function New-IntegrationRepo {
            <# A real repo with a `main` and a feature branch holding two commits. #>
            $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("cw551-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $dir | Out-Null
            & git -C $dir init --quiet --initial-branch=main 2>$null
            & git -C $dir config user.email 'test@example.com'
            & git -C $dir config user.name 'Test'
            & git -C $dir config commit.gpgsign false
            Set-Content -Path (Join-Path $dir 'base.txt') -Value 'base'
            & git -C $dir add -A 2>$null
            & git -C $dir commit --quiet -m 'init' 2>$null
            & git -C $dir switch --quiet -c fix/1-thing 2>$null
            Set-Content -Path (Join-Path $dir 'a.txt') -Value 'a'
            & git -C $dir add -A 2>$null
            & git -C $dir commit --quiet -m 'feat: add a' 2>$null
            Set-Content -Path (Join-Path $dir 'b.txt') -Value 'b'
            & git -C $dir add -A 2>$null
            & git -C $dir commit --quiet -m 'feat: add b' 2>$null
            & git -C $dir switch --quiet main 2>$null
            return $dir
        }

        function Invoke-RebaseMerge {
            <# What GitHub's rebase merge does: the same changes, NEW SHAs, on main. #>
            param([string]$Repo, [string]$Branch = 'fix/1-thing')
            # An unrelated commit first, so the replayed commits cannot keep their SHAs.
            Set-Content -Path (Join-Path $Repo 'other.txt') -Value 'other'
            & git -C $Repo add -A 2>$null
            & git -C $Repo commit --quiet -m 'chore: unrelated work on main' 2>$null
            & git -C $Repo cherry-pick "main..$Branch" 2>$null | Out-Null
        }

        function Invoke-CleanupScript {
            <# Runs the REAL script body in the temp repo; its side effects stay there. #>
            param([string]$Repo, [string[]]$Arguments)
            Push-Location $Repo
            try {
                $out = & pwsh -NoProfile -NonInteractive -File $script:ScriptPath @Arguments 2>&1 |
                    ForEach-Object { "$_" }
                return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($out -join "`n") }
            }
            finally { Pop-Location }
        }

        function Test-BranchExist {
            param([string]$Repo, [string]$Branch)
            & git -C $Repo show-ref --verify --quiet "refs/heads/$Branch"
            return ($LASTEXITCODE -eq 0)
        }

        function New-BareRemote {
            param([string]$Repo)
            $remote = Join-Path ([System.IO.Path]::GetTempPath()) ("cw551r-" + [guid]::NewGuid().ToString('N'))
            & git init --quiet --bare $remote 2>$null
            & git -C $Repo remote add origin $remote
            & git -C $Repo push --quiet -u origin main fix/1-thing 2>$null
            return $remote
        }
    }

    Context 'end to end' {

        It 'deletes a REBASE-merged branch without an error, and says which check authorised it' {
            $repo = New-IntegrationRepo
            try {
                Invoke-RebaseMerge -Repo $repo
                # Precondition, so the test cannot pass vacuously: git's own
                # ancestry check really does refuse this branch.
                & git -C $repo merge-base --is-ancestor fix/1-thing main
                $LASTEXITCODE | Should -Not -Be 0 -Because 'the rebase rewrote the SHAs'

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull')

                $r.ExitCode | Should -Be 0 -Because $r.Output
                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeFalse
                $r.Output | Should -Match 'git cherry'
                $r.Output | Should -Match 'Cleanup complete'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'REFUSES a genuinely unmerged branch, keeps it, and names the commits not on main' {
            $repo = New-IntegrationRepo
            try {
                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull')

                $r.ExitCode | Should -Not -Be 0
                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeTrue
                $r.Output | Should -Match 'feat: add a'
                $r.Output | Should -Match 'feat: add b'
                $r.Output | Should -Match 'LEFT IN PLACE'
                $r.Output | Should -Not -Match 'Cleanup complete'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'refuses a PARTIALLY merged branch, naming only the commit that did not land' {
            $repo = New-IntegrationRepo
            try {
                & git -C $repo cherry-pick fix/1-thing~1 2>$null | Out-Null   # only 'add a' lands

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull')

                $r.ExitCode | Should -Not -Be 0
                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeTrue
                $r.Output | Should -Match '[0-9a-f]{7,} feat: add b'
                $r.Output | Should -Not -Match '[0-9a-f]{7,} feat: add a'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'reports an ALREADY-deleted branch as absent, and succeeds' {
            $repo = New-IntegrationRepo
            try {
                Invoke-RebaseMerge -Repo $repo
                & git -C $repo branch -D fix/1-thing 2>$null | Out-Null

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull')

                $r.ExitCode | Should -Be 0 -Because $r.Output
                $r.Output | Should -Match 'already absent'
                $r.Output | Should -Match 'Cleanup complete'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'still force-deletes an unmerged branch under -Force, because -Force is the authorisation' {
            $repo = New-IntegrationRepo
            try {
                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull', '-Force')

                $r.ExitCode | Should -Be 0 -Because $r.Output
                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeFalse
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'deletes nothing under -DryRun, but says what it would do' {
            $repo = New-IntegrationRepo
            try {
                Invoke-RebaseMerge -Repo $repo
                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull', '-DryRun')

                $r.ExitCode | Should -Be 0 -Because $r.Output
                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeTrue
                $r.Output | Should -Match 'would delete'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'sweep leaves an UNMERGED gone-upstream branch in place rather than force-deleting it' {
            $repo = New-IntegrationRepo
            $remote = New-BareRemote -Repo $repo
            try {
                # PR closed, remote branch deleted, never merged.
                & git -C $repo push --quiet origin --delete fix/1-thing 2>$null

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Sweep', '-SkipPull')

                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeTrue -Because $r.Output
                $r.Output | Should -Match '[0-9a-f]{7,} feat: add b'
                $r.Output | Should -Match 'LEFT IN PLACE'
            }
            finally {
                Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue
                Remove-Item $remote -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        It 'sweep still deletes a REBASE-merged gone-upstream branch' {
            $repo = New-IntegrationRepo
            $remote = New-BareRemote -Repo $repo
            try {
                Invoke-RebaseMerge -Repo $repo
                & git -C $repo push --quiet origin main 2>$null
                & git -C $repo push --quiet origin --delete fix/1-thing 2>$null

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Sweep', '-SkipPull')

                $r.ExitCode | Should -Be 0 -Because $r.Output
                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeFalse
            }
            finally {
                Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue
                Remove-Item $remote -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    Context 'worktrees, end to end' {

        BeforeAll {
            function Add-LinkedWorktree {
                <# Checks the branch out in a worktree, by default where the script expects one. #>
                param([string]$Repo, [string]$Relative = '.worktrees/1-thing', [string]$Branch = 'fix/1-thing')
                $path = [System.IO.Path]::GetFullPath((Join-Path $Repo $Relative))
                & git -C $Repo worktree add --quiet $path $Branch 2>$null | Out-Null
                return $path
            }
        }

        BeforeEach {
            $script:repo = New-IntegrationRepo
            Invoke-RebaseMerge -Repo $script:repo
            $script:wt = Add-LinkedWorktree -Repo $script:repo
            $script:outside = $null
        }

        AfterEach {
            foreach ($dir in $script:repo, $script:outside) {
                if ($dir) { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }

        It 'removes the worktree and the branch it is started in: <Where>' -TestCases @(
            @{ Where = 'its top folder'; Sub = '.' }
            @{ Where = 'a folder below it'; Sub = 'src/deep' }
        ) {
            New-Item -ItemType Directory -Path (Join-Path $wt $Sub) -Force | Out-Null

            $r = Invoke-CleanupScript -Repo (Join-Path $wt $Sub) -Arguments @('-SkipPull')

            $r.ExitCode | Should -Be 0 -Because $r.Output
            Test-Path -LiteralPath $wt | Should -BeFalse
            Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeFalse
        }

        It 'takes the branch from -WorktreePath when no -Branch is given' {
            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-WorktreePath', $wt, '-SkipPull')

            $r.ExitCode | Should -Be 0 -Because $r.Output
            Test-Path -LiteralPath $wt | Should -BeFalse
            Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeFalse
        }

        It 'cleans up the worktree that -WorktreePath names, not the one it is started in' {
            & git -C $repo branch fix/2-other main
            $other = Add-LinkedWorktree -Repo $repo -Relative '.worktrees/2-other' -Branch 'fix/2-other'

            $r = Invoke-CleanupScript -Repo $other -Arguments @('-WorktreePath', '../1-thing', '-SkipPull')

            $r.ExitCode | Should -Be 0 -Because $r.Output
            Test-Path -LiteralPath $wt | Should -BeFalse
            Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeFalse
            Test-Path -LiteralPath $other | Should -BeTrue
            Test-BranchExist -Repo $repo -Branch 'fix/2-other' | Should -BeTrue
        }

        It 'removes a locked worktree' {
            & git -C $repo worktree lock $wt

            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull')

            $r.ExitCode | Should -Be 0 -Because $r.Output
            Test-Path -LiteralPath $wt | Should -BeFalse
        }

        It 'keeps the branch under -KeepBranch' {
            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-KeepBranch', '-SkipPull')

            $r.ExitCode | Should -Be 0 -Because $r.Output
            Test-Path -LiteralPath $wt | Should -BeFalse
            Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeTrue
        }

        It 'keeps a worktree with uncommitted work, and removes it only under -Force' {
            Set-Content -Path (Join-Path $wt 'a.txt') -Value 'unsaved work'

            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull')

            $r.ExitCode | Should -Not -Be 0
            Get-Content (Join-Path $wt 'a.txt') | Should -Be 'unsaved work'
            Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeTrue

            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-Force', '-SkipPull')

            $r.ExitCode | Should -Be 0 -Because $r.Output
            Test-Path -LiteralPath $wt | Should -BeFalse
        }

        It 'keeps a worktree that holds captures, also under -Force: <Name>' -TestCases @(
            @{ Name = 'git ignores them'; Folder = 'captures'; Ignore = 'captures/' }
            @{ Name = 'git ignores them, in a folder with a non-ASCII name'; Folder = "caf$([char]0xE9) captures"; Ignore = '*captures/' }
            @{ Name = 'git does not ignore them'; Folder = 'captures'; Ignore = 'nothing-here/' }
        ) {
            $exclude = Join-Path $repo '.git/info/exclude'
            New-Item -ItemType Directory -Path (Split-Path $exclude) -Force | Out-Null
            Set-Content -Path $exclude -Value $Ignore
            $capture = New-Capture -WorktreePath $wt -Relative "$Folder/raw.har"

            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-Force', '-SkipPull')

            $r.ExitCode | Should -Not -Be 0
            $r.Output | Should -Match 'raw capture'
            Test-Path -LiteralPath $capture | Should -BeTrue
        }

        It 'refuses a worktree outside the known folders unless -AllowOutsideWorktreesDir is given' {
            & git -C $repo worktree remove $wt
            $script:outside = Join-Path ([System.IO.Path]::GetTempPath()) ("cwout-" + [guid]::NewGuid().ToString('N'))
            & git -C $repo worktree add --quiet $outside fix/1-thing 2>$null | Out-Null

            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-SkipPull')

            $r.ExitCode | Should -Not -Be 0
            $r.Output | Should -Match 'AllowOutsideWorktreesDir'
            Test-Path -LiteralPath $outside | Should -BeTrue

            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-AllowOutsideWorktreesDir', '-SkipPull')

            $r.ExitCode | Should -Be 0 -Because $r.Output
            Test-Path -LiteralPath $outside | Should -BeFalse
        }

        It 'refuses the default branch' {
            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'main', '-Force', '-SkipPull')

            $r.ExitCode | Should -Not -Be 0
            $r.Output | Should -Match "Refusing to delete the default branch 'main'"
        }

        It 'fails when nothing says what to clean up' {
            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-SkipPull')

            $r.ExitCode | Should -Not -Be 0
            $r.Output | Should -Match 'Pass -Branch, -WorktreePath, or -Sweep'
            Test-Path -LiteralPath $wt | Should -BeTrue
        }

        It 'changes nothing under -DryRun' {
            $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'fix/1-thing', '-DryRun')

            $r.ExitCode | Should -Be 0 -Because $r.Output
            $r.Output | Should -Match '\[dry-run\] git worktree remove'
            Test-Path -LiteralPath $wt | Should -BeTrue
            Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeTrue
        }

        Context 'sweep' {
            BeforeEach {
                $script:remote = New-BareRemote -Repo $repo
                & git -C $repo push --quiet origin --delete fix/1-thing 2>$null
            }
            AfterEach { Remove-Item $script:remote -Recurse -Force -ErrorAction SilentlyContinue }

            It 'removes the worktree of a merged branch whose remote branch is gone' {
                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Sweep', '-SkipPull')

                $r.ExitCode | Should -Be 0 -Because $r.Output
                Test-Path -LiteralPath $wt | Should -BeFalse
                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeFalse
            }

            It 'stops at uncommitted work' {
                Set-Content -Path (Join-Path $wt 'a.txt') -Value 'unsaved work'

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Sweep', '-SkipPull')

                $r.ExitCode | Should -Not -Be 0
                Get-Content (Join-Path $wt 'a.txt') | Should -Be 'unsaved work'
            }

            It 'leaves a worktree outside the known folders alone, and says so' {
                & git -C $repo worktree remove $wt
                $script:outside = Join-Path ([System.IO.Path]::GetTempPath()) ("cwout-" + [guid]::NewGuid().ToString('N'))
                & git -C $repo worktree add --quiet $outside fix/1-thing 2>$null | Out-Null

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Sweep', '-SkipPull')

                $r.ExitCode | Should -Not -Be 0
                $r.Output | Should -Match 'LEFT IN PLACE'
                $r.Output | Should -Match 'AllowOutsideWorktreesDir'
                Test-Path -LiteralPath $outside | Should -BeTrue
                Test-BranchExist -Repo $repo -Branch 'fix/1-thing' | Should -BeTrue
            }

            It 'under -DryRun, does not take the main checkout for a worktree to remove' {
                & git -C $repo worktree remove $wt
                & git -C $repo switch --quiet fix/1-thing 2>$null

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Branch', 'no/such-branch', '-Sweep', '-DryRun')

                $r.ExitCode | Should -Be 0 -Because $r.Output
                $r.Output | Should -Not -Match 'worktree remove'
            }

            It 'removes a worktree whose branch no longer exists' {
                & git -C $repo update-ref -d refs/heads/fix/1-thing

                $r = Invoke-CleanupScript -Repo $repo -Arguments @('-Sweep', '-Force', '-SkipPull')

                $r.ExitCode | Should -Be 0 -Because $r.Output
                Test-Path -LiteralPath $wt | Should -BeFalse
            }
        }
    }

    Context 'Get-BranchContentAccounting' {

        It 'reports a missing branch as not existing' {
            $repo = New-IntegrationRepo
            try {
                $a = Get-BranchContentAccounting -Branch 'no/such-branch' -IntegrationRef main -RepoPath $repo
                $a.Exists | Should -BeFalse
                $a.Accounted | Should -BeFalse
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'accounts for an ancestry-merged branch by ancestry' {
            $repo = New-IntegrationRepo
            try {
                & git -C $repo merge --quiet --ff-only fix/1-thing 2>$null
                $a = Get-BranchContentAccounting -Branch 'fix/1-thing' -IntegrationRef main -RepoPath $repo
                $a.Accounted | Should -BeTrue
                $a.Check | Should -Match 'ancestry'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'accounts for a rebase-merged branch by patch equivalence' {
            $repo = New-IntegrationRepo
            try {
                Invoke-RebaseMerge -Repo $repo
                $a = Get-BranchContentAccounting -Branch 'fix/1-thing' -IntegrationRef main -RepoPath $repo
                $a.Accounted | Should -BeTrue
                $a.Check | Should -Match 'git cherry'
                $a.Check | Should -Match '2 of 2'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'accounts for a SQUASH-merged branch by merge result, where git cherry sees no equivalent' {
            $repo = New-IntegrationRepo
            try {
                & git -C $repo merge --quiet --squash fix/1-thing 2>$null | Out-Null
                & git -C $repo commit --quiet -m 'feat: a and b (squashed)' 2>$null
                $a = Get-BranchContentAccounting -Branch 'fix/1-thing' -IntegrationRef main -RepoPath $repo
                $a.Accounted | Should -BeTrue
                $a.Check | Should -Match 'merge-tree'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'refuses a branch whose commits cancel out, rather than reading "merge changes nothing" as merged' {
            # Independent review (PR for #551): add-then-delete nets to no
            # change, so a merge would change nothing -- but none of these
            # commits is on main, and git's own -d refuses. Unknown is not empty.
            $repo = New-IntegrationRepo
            try {
                & git -C $repo switch --quiet -c fix/2-netzero 2>$null
                Set-Content -Path (Join-Path $repo 'tmp.txt') -Value 'draft'
                & git -C $repo add -A 2>$null
                & git -C $repo commit --quiet -m 'wip: draft' 2>$null
                & git -C $repo rm --quiet tmp.txt 2>$null
                & git -C $repo commit --quiet -m 'wip: drop draft' 2>$null
                & git -C $repo switch --quiet main 2>$null

                $a = Get-BranchContentAccounting -Branch 'fix/2-netzero' -IntegrationRef main -RepoPath $repo
                $a.Accounted | Should -BeFalse
                ($a.Unaccounted -join "`n") | Should -Match 'wip: drop draft'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'lists every unaccounted commit by sha and subject' {
            $repo = New-IntegrationRepo
            try {
                $a = Get-BranchContentAccounting -Branch 'fix/1-thing' -IntegrationRef main -RepoPath $repo
                $a.Exists | Should -BeTrue
                $a.Accounted | Should -BeFalse
                @($a.Unaccounted).Count | Should -Be 2
                ($a.Unaccounted -join "`n") | Should -Match '[0-9a-f]{7,} feat: add a'
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'treats an integration ref git cannot resolve as unaccounted, not as merged' {
            $repo = New-IntegrationRepo
            try {
                $a = Get-BranchContentAccounting -Branch 'fix/1-thing' -IntegrationRef 'no-such-main' -RepoPath $repo
                $a.Exists | Should -BeTrue
                $a.Accounted | Should -BeFalse
            }
            finally { Remove-Item $repo -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}
