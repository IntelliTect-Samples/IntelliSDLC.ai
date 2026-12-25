BeforeAll {
    . $PSScriptRoot/Pull-SDLC.ai.ps1
}

Describe 'Test-IsUpstreamRepo' {
    It 'returns $true for the upstream HTTPS URL' {
        Test-IsUpstreamRepo -RemoteUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git' | Should -BeTrue
    }

    It 'returns $true for the upstream SSH URL' {
        Test-IsUpstreamRepo -RemoteUrl 'git@github.com:IntelliTect-Samples/IntelliSDLC.ai.git' | Should -BeTrue
    }

    It 'returns $true with no .git suffix' {
        Test-IsUpstreamRepo -RemoteUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai' | Should -BeTrue
    }

    It 'returns $false for a consumer repo' {
        Test-IsUpstreamRepo -RemoteUrl 'https://github.com/SomeOrg/SomeProject.git' | Should -BeFalse
    }

    It 'returns $false for an empty URL' {
        Test-IsUpstreamRepo -RemoteUrl '' | Should -BeFalse
    }
}

Describe 'ConvertTo-GitHubRepoSlug' {
    It 'parses an HTTPS URL with .git suffix' {
        ConvertTo-GitHubRepoSlug -RemoteUrl 'https://github.com/MarkMichaelis/PSBitwarden.git' |
            Should -Be 'MarkMichaelis/PSBitwarden'
    }

    It 'parses an HTTPS URL without .git suffix' {
        ConvertTo-GitHubRepoSlug -RemoteUrl 'https://github.com/Owner/Repo' |
            Should -Be 'Owner/Repo'
    }

    It 'parses an SSH URL' {
        ConvertTo-GitHubRepoSlug -RemoteUrl 'git@github.com:Owner/Repo.git' |
            Should -Be 'Owner/Repo'
    }

    It 'parses an SSH URL with ssh.github.com host alias' {
        ConvertTo-GitHubRepoSlug -RemoteUrl 'git@ssh.github.com:MarkMichaelis/PSBitwarden.git' |
            Should -Be 'MarkMichaelis/PSBitwarden'
    }

    It 'parses an ssh:// URL' {
        ConvertTo-GitHubRepoSlug -RemoteUrl 'ssh://git@github.com/Owner/Repo.git' |
            Should -Be 'Owner/Repo'
    }

    It 'returns $null for an empty URL' {
        ConvertTo-GitHubRepoSlug -RemoteUrl '' | Should -BeNullOrEmpty
    }

    It 'returns $null for a non-GitHub URL' {
        ConvertTo-GitHubRepoSlug -RemoteUrl 'https://gitlab.com/Owner/Repo.git' |
            Should -BeNullOrEmpty
    }

    It 'matches the scheme and host case-insensitively while preserving owner/repo casing' {
        ConvertTo-GitHubRepoSlug -RemoteUrl 'https://GitHub.com/MarkMichaelis/PSBitwarden.git' |
            Should -Be 'MarkMichaelis/PSBitwarden'
        ConvertTo-GitHubRepoSlug -RemoteUrl 'git@SSH.GitHub.com:MarkMichaelis/PSBitwarden.git' |
            Should -Be 'MarkMichaelis/PSBitwarden'
        ConvertTo-GitHubRepoSlug -RemoteUrl 'SSH://git@GitHub.com/Owner/Repo.git' |
            Should -Be 'Owner/Repo'
    }
}

Describe 'Resolve-OpenSyncPRAction' {
    It 'returns Skip with a push remediation when origin lacks the protected branch' {
        $plan = Resolve-OpenSyncPRAction -RemoteHasProtectedBranch $false `
            -ProtectedBranch 'main' `
            -OriginUrl 'git@github.com:MarkMichaelis/PSBitwarden.git'
        $plan.Action     | Should -Be 'Skip'
        $plan.Reason     | Should -Match "no 'main' branch"
        $plan.Reason     | Should -Match 'git push -u origin main'
        $plan.GhRepoArgs | Should -BeNullOrEmpty
    }

    It 'returns Proceed with --repo args derived from a GitHub origin URL' {
        $plan = Resolve-OpenSyncPRAction -RemoteHasProtectedBranch $true `
            -ProtectedBranch 'main' `
            -OriginUrl 'https://github.com/MarkMichaelis/PSBitwarden.git'
        $plan.Action                   | Should -Be 'Proceed'
        $plan.Reason                   | Should -BeNullOrEmpty
        ($plan.GhRepoArgs -join ' ')   | Should -Be '--repo MarkMichaelis/PSBitwarden'
    }

    It 'returns Proceed with --repo derived from an ssh.github.com host alias' {
        $plan = Resolve-OpenSyncPRAction -RemoteHasProtectedBranch $true `
            -ProtectedBranch 'main' `
            -OriginUrl 'git@ssh.github.com:MarkMichaelis/PSBitwarden.git'
        $plan.Action                   | Should -Be 'Proceed'
        ($plan.GhRepoArgs -join ' ')   | Should -Be '--repo MarkMichaelis/PSBitwarden'
    }

    It 'returns Proceed with empty GhRepoArgs when origin URL is not a GitHub URL' {
        $plan = Resolve-OpenSyncPRAction -RemoteHasProtectedBranch $true `
            -ProtectedBranch 'main' `
            -OriginUrl 'https://gitlab.com/Owner/Repo.git'
        $plan.Action     | Should -Be 'Proceed'
        $plan.GhRepoArgs | Should -BeNullOrEmpty
    }

    It 'returns Proceed with empty GhRepoArgs when origin URL is empty' {
        $plan = Resolve-OpenSyncPRAction -RemoteHasProtectedBranch $true `
            -ProtectedBranch 'main' `
            -OriginUrl ''
        $plan.Action     | Should -Be 'Proceed'
        $plan.GhRepoArgs | Should -BeNullOrEmpty
    }
}

Describe 'Resolve-RemoteHasProtectedBranch (issue #204)' {
    It 'returns $true when ls-remote succeeded and reported the exact branch' {
        $out = "abc123`trefs/heads/main`n"
        Resolve-RemoteHasProtectedBranch -LsRemoteOutput $out -LsRemoteSucceeded $true `
            -HasLocalTrackingRef $false -ProtectedBranch 'main' | Should -BeTrue
    }

    It 'returns $false when ls-remote succeeded but the branch is genuinely absent (first push case)' {
        Resolve-RemoteHasProtectedBranch -LsRemoteOutput '' -LsRemoteSucceeded $true `
            -HasLocalTrackingRef $false -ProtectedBranch 'main' | Should -BeFalse
    }

    It 'returns $true when ls-remote FAILED but a local origin/<branch> tracking ref exists (the reported false-negative)' {
        # The reported bug: a transient ls-remote/SSH failure returns empty output;
        # the local tracking ref proves origin/main exists, so we must not skip.
        Resolve-RemoteHasProtectedBranch -LsRemoteOutput '' -LsRemoteSucceeded $false `
            -HasLocalTrackingRef $true -ProtectedBranch 'main' | Should -BeTrue
    }

    It 'returns $true when ls-remote FAILED and there is no tracking ref (cannot determine -> do not false-block)' {
        Resolve-RemoteHasProtectedBranch -LsRemoteOutput '' -LsRemoteSucceeded $false `
            -HasLocalTrackingRef $false -ProtectedBranch 'main' | Should -BeTrue
    }

    It 'returns $true when ls-remote succeeded with no match but a local tracking ref exists' {
        Resolve-RemoteHasProtectedBranch -LsRemoteOutput '' -LsRemoteSucceeded $true `
            -HasLocalTrackingRef $true -ProtectedBranch 'main' | Should -BeTrue
    }

    It 'does not let a glob-spoof refs/heads/release/main count as main' {
        $out = "abc123`trefs/heads/release/main`n"
        Resolve-RemoteHasProtectedBranch -LsRemoteOutput $out -LsRemoteSucceeded $true `
            -HasLocalTrackingRef $false -ProtectedBranch 'main' | Should -BeFalse
    }
}

Describe 'Test-LsRemoteOutputHasExactBranch' {
    It 'returns $true when the output contains the exact refs/heads/<branch>' {
        $out = "abc123`trefs/heads/main`n"
        Test-LsRemoteOutputHasExactBranch -LsRemoteOutput $out -BranchName 'main' | Should -BeTrue
    }

    It 'returns $false when the output is empty' {
        Test-LsRemoteOutputHasExactBranch -LsRemoteOutput '' -BranchName 'main' | Should -BeFalse
        Test-LsRemoteOutputHasExactBranch -LsRemoteOutput $null -BranchName 'main' | Should -BeFalse
    }

    It 'returns $false for a glob-spoof refs/heads/release/main when asked for main' {
        # Regression guard: a naive [bool]$lsRemoteOutput check would let
        # `git ls-remote --heads origin main` matching refs/heads/release/main
        # bypass the missing-base-branch preflight.
        $out = "abc123`trefs/heads/release/main`n"
        Test-LsRemoteOutputHasExactBranch -LsRemoteOutput $out -BranchName 'main' | Should -BeFalse
    }

    It 'returns $false for refs/heads/main-old when asked for main' {
        $out = "abc123`trefs/heads/main-old`n"
        Test-LsRemoteOutputHasExactBranch -LsRemoteOutput $out -BranchName 'main' | Should -BeFalse
    }

    It 'returns $true for an exact match even when other near-misses are also present' {
        $out = "deadbeef`trefs/heads/release/main`nabc123`trefs/heads/main`ncafef00d`trefs/heads/main-old`n"
        Test-LsRemoteOutputHasExactBranch -LsRemoteOutput $out -BranchName 'main' | Should -BeTrue
    }

    It 'handles CRLF line endings from Windows git output' {
        $out = "abc123`trefs/heads/main`r`n"
        Test-LsRemoteOutputHasExactBranch -LsRemoteOutput $out -BranchName 'main' | Should -BeTrue
    }

    It 'is case-sensitive: refs/heads/Main is not a match for branch main' {
        # Git ref names are case-sensitive but PowerShell -eq is case-insensitive
        # by default; the helper must use -ceq so refs/heads/Main does not bypass
        # the missing-base-branch guard for protected branch "main".
        $out = "abc123`trefs/heads/Main`n"
        Test-LsRemoteOutputHasExactBranch -LsRemoteOutput $out -BranchName 'main' | Should -BeFalse
    }
}

Describe 'templates/ retirement (issue #558)' {
    # web-api-discovery moved to its own repository. The managed-path entry
    # stays one release so diff-replay deletes the consumers' copies.

    It 'keeps templates/ managed so its deletion reaches consumers' {
        $script:UpstreamManagedPaths | Should -Contain 'templates/'
    }

    It 'no longer ships anything under templates/' {
        Test-Path -LiteralPath (Join-Path $PSScriptRoot 'templates') | Should -BeFalse
    }

    It 'still withholds tests under the skills tree' {
        Test-IsUpstreamPrivatePath -Path '.github/skills/evidence-capture/tests/Publish-Evidence.Tests.ps1' |
            Should -BeTrue
    }
}

Describe 'Test-IsAlwaysLocalPath' {
    It 'returns $true for README.md' {
        Test-IsAlwaysLocalPath -Path 'README.md' | Should -BeTrue
    }

    It 'returns $true for readme.md (case-insensitive)' {
        Test-IsAlwaysLocalPath -Path 'readme.md' | Should -BeTrue
    }

    It 'returns $false for .gitignore (moved to merge-paths)' {
        Test-IsAlwaysLocalPath -Path '.gitignore' | Should -BeFalse
    }

    It 'returns $false for src/Foo.cs' {
        Test-IsAlwaysLocalPath -Path 'src/Foo.cs' | Should -BeFalse
    }

    It 'returns $false for CLAUDE.md' {
        Test-IsAlwaysLocalPath -Path 'CLAUDE.md' | Should -BeFalse
    }

    It 'returns $false for an empty path' {
        Test-IsAlwaysLocalPath -Path '' | Should -BeFalse
    }

    It 'tolerates a leading ./ on the path' {
        Test-IsAlwaysLocalPath -Path './README.md' | Should -BeTrue
    }

    It 'tolerates a leading .\ (backslash) on the path' {
        Test-IsAlwaysLocalPath -Path '.\README.md' | Should -BeTrue
    }

    It 'returns $true for docs/specs/ directory itself' {
        Test-IsAlwaysLocalPath -Path 'docs/specs/' | Should -BeTrue
    }

    It 'returns $true for a PRD under docs/specs/ (prefix match)' {
        Test-IsAlwaysLocalPath -Path 'docs/specs/foo-prd.md' | Should -BeTrue
    }

    It 'returns $true for docs/designs/ directory itself' {
        Test-IsAlwaysLocalPath -Path 'docs/designs/' | Should -BeTrue
    }

    It 'returns $true for a plan under docs/designs/ (prefix match)' {
        Test-IsAlwaysLocalPath -Path 'docs/designs/bar-plan.md' | Should -BeTrue
    }

    It 'returns $true for a nested path under docs/specs/' {
        Test-IsAlwaysLocalPath -Path 'docs/specs/archive/2025/old-prd.md' | Should -BeTrue
    }

    It 'returns $true for docs/README.md (the scaffolded consumer-owned file)' {
        Test-IsAlwaysLocalPath -Path 'docs/README.md' | Should -BeTrue
    }

    It 'returns $false for an unrelated file directly under docs/ (only specs/designs/README are consumer-owned)' {
        Test-IsAlwaysLocalPath -Path 'docs/whatever.md' | Should -BeFalse
    }

    It 'returns $false for any hypothetical *.template file under docs/designs/ (carve-out keeps templates upstream-managed)' {
        Test-IsAlwaysLocalPath -Path 'docs/designs/some-future.template' | Should -BeFalse
    }

    It 'returns $false for docs/specs/.gitkeep (directory anchor flows from upstream)' {
        Test-IsAlwaysLocalPath -Path 'docs/specs/.gitkeep' | Should -BeFalse
    }

    It 'does not match a path that merely starts with the letters "docs" but is not a consumer-owned directory' {
        Test-IsAlwaysLocalPath -Path 'docsy.md' | Should -BeFalse
        Test-IsAlwaysLocalPath -Path 'src/docs-runner.cs' | Should -BeFalse
    }

    It 'returns $true for a consumer-owned skill under a .github/skills/project-* directory (issue #214)' {
        Test-IsAlwaysLocalPath -Path '.github/skills/project-foo/SKILL.md' | Should -BeTrue
    }

    It 'returns $false for a bare .github/skills/project/ directory (only the hyphenated project- form is consumer-owned) (issue #214)' {
        Test-IsAlwaysLocalPath -Path '.github/skills/project/SKILL.md' | Should -BeFalse
    }

    It 'returns $true for a nested supporting file under a project-* skill (issue #214)' {
        Test-IsAlwaysLocalPath -Path '.github/skills/project-foo/scripts/helper.ps1' | Should -BeTrue
    }

    It 'returns $false for a shared upstream skill (issue #214)' {
        Test-IsAlwaysLocalPath -Path '.github/skills/behavior-first-testing/SKILL.md' | Should -BeFalse
    }

    It 'returns $false for a skill whose name merely starts with the letters "project" but not the "project-" prefix (issue #214)' {
        Test-IsAlwaysLocalPath -Path '.github/skills/projectile/SKILL.md' | Should -BeFalse
    }

    It 'returns $false for a *.template under a project-* skill (upstream can still scaffold a starter) (issue #214)' {
        Test-IsAlwaysLocalPath -Path '.github/skills/project-example/SKILL.md.template' | Should -BeFalse
    }

    It 'returns $false for .gitkeep under a project-* skill (directory anchor flows from upstream) (issue #214)' {
        Test-IsAlwaysLocalPath -Path '.github/skills/project-example/.gitkeep' | Should -BeFalse
    }

    It 'returns $true for run.Tests.ps1, copilot-setup-steps.yml and run.project.ps1 (consumer-owned)' {
        Test-IsAlwaysLocalPath -Path 'run.Tests.ps1' | Should -BeTrue
        Test-IsAlwaysLocalPath -Path '.github/workflows/copilot-setup-steps.yml' | Should -BeTrue
        Test-IsAlwaysLocalPath -Path 'run.project.ps1' | Should -BeTrue -Because 'it is the consumer extension point (issue #462)'
    }

    It 'returns $false for run.ps1, which is upstream-managed as of issue #462' {
        # It was always-local under #222. It is now delivered by diff-replay so
        # consumers actually receive upstream fixes; a consumer that HAS changed
        # it is protected by $script:YieldOnLocalChangePaths instead.
        Test-IsAlwaysLocalPath -Path 'run.ps1' | Should -BeFalse
        Test-IsUpstreamManagedPath -Path 'run.ps1' | Should -BeTrue
        $script:YieldOnLocalChangePaths | Should -Contain 'run.ps1'
    }
}

Describe 'Resolve-AlwaysLocalConflicts (removed)' {
    It 'is no longer exported (subsumed by always-local op filter in diff-replay)' {
        Get-Command Resolve-AlwaysLocalConflicts -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-TemplateScaffold' {
    BeforeEach {
        $script:src = Join-Path $TestDrive 'src'
        $script:dst = Join-Path $TestDrive 'dst'
        # Clean prior test state -- TestDrive may persist within the Describe.
        if (Test-Path $script:src) { Remove-Item -Recurse -Force $script:src }
        if (Test-Path $script:dst) { Remove-Item -Recurse -Force $script:dst }
        New-Item -ItemType Directory -Path $script:src -Force | Out-Null
        New-Item -ItemType Directory -Path $script:dst -Force | Out-Null

        # Two templates the scaffolder should know about.
        New-Item -ItemType Directory -Path (Join-Path $script:src '.github/instructions') -Force | Out-Null
        Set-Content -Path (Join-Path $script:src '.github/instructions/project.instructions.md.template') -Value 'PROJECT_TEMPLATE_BODY'
        Set-Content -Path (Join-Path $script:src 'CLAUDE.project.md.template') -Value 'CLAUDE_TEMPLATE_BODY'

        $script:map = [ordered]@{
            '.github/instructions/project.instructions.md.template' = '.github/instructions/project.instructions.md'
            'CLAUDE.project.md.template'                            = 'CLAUDE.project.md'
        }
    }

    It 'creates both bare-named files when neither exists' {
        $result = @(Invoke-TemplateScaffold -SourceRoot $script:src -TargetRoot $script:dst -ScaffoldMap $script:map)
        $result.Count | Should -Be 2
        Test-Path (Join-Path $script:dst '.github/instructions/project.instructions.md') | Should -BeTrue
        Test-Path (Join-Path $script:dst 'CLAUDE.project.md') | Should -BeTrue
    }

    It 'copies template content verbatim' {
        Invoke-TemplateScaffold -SourceRoot $script:src -TargetRoot $script:dst -ScaffoldMap $script:map | Out-Null
        (Get-Content (Join-Path $script:dst 'CLAUDE.project.md') -Raw).Trim() | Should -Be 'CLAUDE_TEMPLATE_BODY'
    }

    It 'creates intermediate directories when missing' {
        Invoke-TemplateScaffold -SourceRoot $script:src -TargetRoot $script:dst -ScaffoldMap $script:map | Out-Null
        Test-Path (Join-Path $script:dst '.github/instructions') | Should -BeTrue
    }

    It 'never overwrites an existing target file' {
        $existing = Join-Path $script:dst 'CLAUDE.project.md'
        Set-Content -Path $existing -Value 'CONSUMER_OWN_CONTENT'

        $result = @(Invoke-TemplateScaffold -SourceRoot $script:src -TargetRoot $script:dst -ScaffoldMap $script:map)
        # Only the other template should have been scaffolded.
        $result.Count | Should -Be 1
        $result | Should -Not -Contain 'CLAUDE.project.md'
        (Get-Content $existing -Raw).Trim() | Should -Be 'CONSUMER_OWN_CONTENT'
    }

    It 'returns an empty array when all targets already exist' {
        Set-Content -Path (Join-Path $script:dst 'CLAUDE.project.md') -Value 'X'
        New-Item -ItemType Directory -Path (Join-Path $script:dst '.github/instructions') -Force | Out-Null
        Set-Content -Path (Join-Path $script:dst '.github/instructions/project.instructions.md') -Value 'X'

        $result = @(Invoke-TemplateScaffold -SourceRoot $script:src -TargetRoot $script:dst -ScaffoldMap $script:map)
        $result.Count | Should -Be 0
    }

    It 'silently skips entries whose template is missing in source' {
        Remove-Item (Join-Path $script:src 'CLAUDE.project.md.template') -Force
        $result = @(Invoke-TemplateScaffold -SourceRoot $script:src -TargetRoot $script:dst -ScaffoldMap $script:map)
        $result.Count | Should -Be 1
        $result[0] | Should -Be '.github/instructions/project.instructions.md'
    }
}

Describe 'Invoke-TemplateScaffold same-name scaffold from git ref (issue #156)' {
    BeforeEach {
        # Build a tiny upstream-style git repo containing docs/README.md so we
        # can verify the function pulls same-name scaffold content from a ref
        # rather than from the working tree. SourceRoot doubles as the repo
        # passed to `git -C` for the `git show` lookup.
        $script:srcRepo = Join-Path $TestDrive ("samename-src-" + [guid]::NewGuid().ToString('N'))
        $script:dstRoot = Join-Path $TestDrive ("samename-dst-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:srcRepo, $script:dstRoot -Force | Out-Null

        Push-Location $script:srcRepo
        try {
            git init -q -b main
            git config user.email t@t.t
            git config user.name t
            New-Item -ItemType Directory -Path docs -Force | Out-Null
            'UPSTREAM_DOCS_README_BODY' | Out-File -Encoding utf8 docs/README.md -NoNewline
            # Also seed the issue #222 consumer-owned scaffolded files.
            'UPSTREAM_RUN_PS1_BODY' | Out-File -Encoding utf8 run.ps1 -NoNewline
            'UPSTREAM_RUN_TESTS_BODY' | Out-File -Encoding utf8 run.Tests.ps1 -NoNewline
            New-Item -ItemType Directory -Path .github/workflows -Force | Out-Null
            'UPSTREAM_SETUP_YML_BODY' | Out-File -Encoding utf8 .github/workflows/copilot-setup-steps.yml -NoNewline
            git add -A | Out-Null
            git commit -q -m 'seed'
        } finally { Pop-Location }

        $script:samenameMap = [ordered]@{ 'docs/README.md' = 'docs/README.md' }
    }

    It 'reads upstream content via git show Ref colon path when source equals target and target is missing' {
        $result = @(Invoke-TemplateScaffold -SourceRoot $script:srcRepo -TargetRoot $script:dstRoot -ScaffoldMap $script:samenameMap -Ref HEAD)
        $result | Should -Contain 'docs/README.md'
        $written = Join-Path $script:dstRoot 'docs/README.md'
        Test-Path $written | Should -BeTrue
        (Get-Content $written -Raw).Trim() | Should -Be 'UPSTREAM_DOCS_README_BODY'
    }

    It 'leaves an existing consumer same-name target untouched (consumer edits preserved)' {
        New-Item -ItemType Directory -Path (Join-Path $script:dstRoot 'docs') -Force | Out-Null
        Set-Content -Path (Join-Path $script:dstRoot 'docs/README.md') -Value 'CONSUMER_EDITED_BODY'

        $result = @(Invoke-TemplateScaffold -SourceRoot $script:srcRepo -TargetRoot $script:dstRoot -ScaffoldMap $script:samenameMap -Ref HEAD)
        $result.Count | Should -Be 0
        (Get-Content (Join-Path $script:dstRoot 'docs/README.md') -Raw).Trim() | Should -Be 'CONSUMER_EDITED_BODY'
    }

    It 'skips silently when -Ref is omitted and the same-name source is absent from the working tree' {
        # Mirrors the "no ref provided" call path used by unit tests of the
        # other three template entries; same-name scaffold should be a no-op
        # rather than throwing.
        $result = @(Invoke-TemplateScaffold -SourceRoot $script:dstRoot -TargetRoot $script:dstRoot -ScaffoldMap $script:samenameMap)
        $result.Count | Should -Be 0
        Test-Path (Join-Path $script:dstRoot 'docs/README.md') | Should -BeFalse
    }

    It 'scaffolds run.ps1, run.Tests.ps1, and copilot-setup-steps.yml same-name from the upstream ref when missing (issue #222)' {
        $map = [ordered]@{
            'run.ps1'                                   = 'run.ps1'
            'run.Tests.ps1'                             = 'run.Tests.ps1'
            '.github/workflows/copilot-setup-steps.yml' = '.github/workflows/copilot-setup-steps.yml'
        }
        $result = @(Invoke-TemplateScaffold -SourceRoot $script:srcRepo -TargetRoot $script:dstRoot -ScaffoldMap $map -Ref HEAD)
        $result | Should -Contain 'run.ps1'
        $result | Should -Contain 'run.Tests.ps1'
        $result | Should -Contain '.github/workflows/copilot-setup-steps.yml'
        (Get-Content (Join-Path $script:dstRoot 'run.ps1') -Raw).Trim() | Should -Be 'UPSTREAM_RUN_PS1_BODY'
        (Get-Content (Join-Path $script:dstRoot 'run.Tests.ps1') -Raw).Trim() | Should -Be 'UPSTREAM_RUN_TESTS_BODY'
        (Get-Content (Join-Path $script:dstRoot '.github/workflows/copilot-setup-steps.yml') -Raw).Trim() | Should -Be 'UPSTREAM_SETUP_YML_BODY'
    }

    It 'leaves an existing consumer-customized run.ps1 untouched (issue #222)' {
        Set-Content -Path (Join-Path $script:dstRoot 'run.ps1') -Value 'CONSUMER_CUSTOMIZED_RUN' -NoNewline
        $map = [ordered]@{ 'run.ps1' = 'run.ps1' }
        $result = @(Invoke-TemplateScaffold -SourceRoot $script:srcRepo -TargetRoot $script:dstRoot -ScaffoldMap $map -Ref HEAD)
        $result.Count | Should -Be 0
        (Get-Content (Join-Path $script:dstRoot 'run.ps1') -Raw).Trim() | Should -Be 'CONSUMER_CUSTOMIZED_RUN'
    }
}

Describe 'Root-level *.Tests.ps1 are upstream-private (issue #409)' {
    # The counterpart to the #263 guard, which now excludes these from its
    # subject set. Two small tests with one clear job each, rather than one
    # test with a branch: #263 asserts no root script silently FAILS to reach
    # consumers; this asserts the suites deliberately do not.

    BeforeAll {
        $script:privRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("sdlc-priv-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:privRoot -Force | Out-Null
    }

    AfterAll {
        Remove-Item -Recurse -Force -LiteralPath $script:privRoot -ErrorAction SilentlyContinue
    }

    It 'is upstream-private for every root suite except the consumer-owned one' {
        $originUrl = (& git -C $PSScriptRoot remote get-url origin 2>$null)
        if (-not (Test-IsUpstreamRepo -RemoteUrl $originUrl)) {
            Set-ItResult -Skipped -Because 'this invariant only applies in the upstream repo, where the manifest is authored'
            return
        }

        $rootSuites = @(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter '*.Tests.ps1' |
                Select-Object -ExpandProperty Name)
        $rootSuites | Should -Not -BeNullOrEmpty -Because 'the upstream repo root holds its own Pester suites'

        foreach ($suite in $rootSuites) {
            if ($suite -eq 'run.Tests.ps1') { continue }
            Test-IsUpstreamPrivatePath -Path $suite |
                Should -BeTrue -Because "$suite tests this repo's tooling and must not reach a consumer (issue #409)"
            Test-IsUpstreamManagedPath -Path $suite |
                Should -BeFalse -Because "$suite must not be replayed into a consumer"
        }
    }

    It 'exempts run.Tests.ps1, which is genuinely consumer-owned' {
        # Structural, not a special case in the regex: Test-IsUpstreamPrivatePath
        # checks Test-IsAlwaysLocalPath first and returns $false. If that order
        # ever inverted, new consumers would silently stop being seeded with it.
        Test-IsAlwaysLocalPath -Path 'run.Tests.ps1' | Should -BeTrue
        Test-IsUpstreamPrivatePath -Path 'run.Tests.ps1' |
            Should -BeFalse -Because 'it is consumer-owned (issue #222), not one of ours leaking downstream'
        $script:TemplateScaffoldMap.Keys |
            Should -Contain 'run.Tests.ps1' -Because 'a fresh consumer must still be seeded with it'
    }

    It 'enqueues no op for a root suite even when upstream changes it' {
        $fx = New-DiffReplayFixture -Root (Join-Path $script:privRoot ([guid]::NewGuid().ToString('N'))) `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'suite v1' | Out-File -Encoding utf8 Pull-SDLC.ai.Tests.ps1 -NoNewline
            } `
            -Tweak { 'suite v2' | Out-File -Encoding utf8 Pull-SDLC.ai.Tests.ps1 -NoNewline }

        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths $script:UpstreamManagedPaths -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -eq 'Pull-SDLC.ai.Tests.ps1' }) |
            Should -BeNullOrEmpty -Because 'root suites are upstream-private as of issue #409'
    }

    It 'does not auto-delete a root suite a consumer already has' {
        # Deliberate: issue #409 chose a one-time manual sweep over replaying
        # deletes. Auto-deleting from a consumer's working tree is a large
        # blast radius for a cosmetic cleanup -- and a root inventory would
        # also sweep a consumer's OWN root suite that happened to match.
        $fx = New-DiffReplayFixture -Root (Join-Path $script:privRoot ([guid]::NewGuid().ToString('N'))) `
            -Seed { 'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        'stale upstream suite' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'Pull-SDLC.ai.Tests.ps1') -NoNewline
        'the consumer OWN suite' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'Main.Tests.ps1') -NoNewline
        Push-Location $fx.Consumer
        try { git add -A; git commit -q -m 'consumer holds both suites' } finally { Pop-Location }

        $pruned = @(Get-UpstreamPrivatePruneOps -RepoRoot $fx.Consumer) | ForEach-Object { $_.Path }
        $pruned | Should -Not -Contain 'Pull-SDLC.ai.Tests.ps1' -Because 'the sweep is manual, by explicit filename'
        $pruned | Should -Not -Contain 'Main.Tests.ps1' -Because "a consumer's own root suite must never be swept"
    }

    It 'keeps $script:MetaScriptPaths a subset of the managed paths' {
        # The suites were paired with their scripts here. They are private now,
        # so they can never be present downstream to be mistaken for prior
        # managed content -- and listing an unmanaged path here would break
        # the subset invariant that issue #152's bootstrap prompt relies on.
        foreach ($meta in $script:MetaScriptPaths) {
            Test-IsUpstreamManagedPath -Path $meta |
                Should -BeTrue -Because "$meta is in MetaScriptPaths, which must be a subset of UpstreamManagedPaths"
            $meta | Should -Not -BeLike '*.Tests.ps1' -Because 'root suites no longer ship (issue #409)'
        }
    }
}

Describe 'run.ps1 yields to a consumer change (issue #462)' {
    # run.ps1 is upstream-managed so consumers receive fixes, but a consumer
    # that has changed it must be neither overwritten NOR blocked. Ordinary
    # managed drift aborts the whole sync; this path leaves the file alone,
    # warns, and carries on. The uncommitted half matters most: the drift scan
    # is commit-based and cannot see it, so without an explicit check
    # `git add -A` would sweep the edit into the sync commit -- exactly the
    # failure issue #222 was closed to stop.

    BeforeAll {
        $script:yieldRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("sdlc-yield-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:yieldRoot -Force | Out-Null
    }

    AfterAll {
        Remove-Item -Recurse -Force -LiteralPath $script:yieldRoot -ErrorAction SilentlyContinue
    }

    It 'delivers run.ps1 to a consumer that has NOT touched it' {
        $fx = New-DiffReplayFixture -Root $script:yieldRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'runner v1' | Out-File -Encoding utf8 run.ps1 -NoNewline
            } `
            -Tweak { 'runner v2 WITH UPSTREAM FIX' | Out-File -Encoding utf8 run.ps1 -NoNewline }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'run.ps1') -Raw).Trim() |
            Should -Be 'runner v2 WITH UPSTREAM FIX' -Because 'this is the whole point of issue #462'
    }

    It 'leaves a COMMITTED consumer change alone and does not abort the sync' {
        $fx = New-DiffReplayFixture -Root $script:yieldRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'runner v1' | Out-File -Encoding utf8 run.ps1 -NoNewline
            } `
            -Tweak {
                'runner v2 UPSTREAM' | Out-File -Encoding utf8 run.ps1 -NoNewline
                'claude v2' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            }
        'CONSUMER CUSTOMIZED RUNNER' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'run.ps1') -NoNewline
        Push-Location $fx.Consumer
        try { git add run.ps1; git commit -q -m 'consumer customizes run.ps1' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0 -Because 'a customized run.ps1 must not block the sync of everything else'
        (Get-Content (Join-Path $fx.Consumer 'run.ps1') -Raw).Trim() |
            Should -Be 'CONSUMER CUSTOMIZED RUNNER' -Because 'leave it means leave it, not overwrite it'
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw).Trim() |
            Should -Be 'claude v2' -Because 'the rest of the sync must still happen'
    }

    It 'never stages an UNCOMMITTED consumer change into the sync commit' {
        # The half the commit-based drift scan cannot see. This is issue #222's
        # exact failure mode, which returned the moment run.ps1 became managed.
        $fx = New-DiffReplayFixture -Root $script:yieldRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'runner v1' | Out-File -Encoding utf8 run.ps1 -NoNewline
            } `
            -Tweak { 'claude v2 with more content' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        'CONSUMER UNCOMMITTED EDIT' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'run.ps1') -NoNewline
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        Push-Location $fx.Consumer
        try {
            $syncFiles = @(git show --name-only --pretty=format: HEAD | Where-Object { $_ })
            $syncFiles | Should -Contain 'CLAUDE.md'
            $syncFiles | Should -Not -Contain 'run.ps1' -Because 'an uncommitted consumer edit must never be swept into the sync commit'
            (Get-Content run.ps1 -Raw).Trim() | Should -Be 'CONSUMER UNCOMMITTED EDIT'
        } finally { Pop-Location }
    }

    It 'never stages a change the consumer had already STAGED' {
        # Skipping the path in $addPaths only stops the script staging it. A
        # change already in the index before the sync ran is a different route
        # to the same #222 failure: the consumer's work-in-progress ends up in
        # a "chore: sync" commit it did not author.
        $fx = New-DiffReplayFixture -Root $script:yieldRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'runner v1' | Out-File -Encoding utf8 run.ps1 -NoNewline
            } `
            -Tweak { 'claude v2 with more content' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        'CONSUMER STAGED EDIT' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'run.ps1') -NoNewline
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try {
            git add .sdlc-ai-sync.json; git commit -q -m 'seed state'
            git add run.ps1   # staged, deliberately NOT committed
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        Push-Location $fx.Consumer
        try {
            $syncFiles = @(git show --name-only --pretty=format: HEAD | Where-Object { $_ })
            $syncFiles | Should -Contain 'CLAUDE.md'
            $syncFiles | Should -Not -Contain 'run.ps1' -Because 'a staged consumer edit must be unstaged again, not committed by the sync'
            (Get-Content run.ps1 -Raw).Trim() | Should -Be 'CONSUMER STAGED EDIT'
        } finally { Pop-Location }
    }

    It 'does not delete a yielded file when upstream RENAMES it' {
        # A rename op is @{ Op='R'; OldPath=<old>; Path=<new> } and applying it
        # REMOVES OldPath unconditionally. Filtering ops on Path alone would let
        # an upstream rename delete the consumer's customization while the
        # warning claimed the file had been left alone.
        $fx = New-DiffReplayFixture -Root $script:yieldRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'upstream runner v1' | Out-File -Encoding utf8 run.ps1 -NoNewline
            } `
            -Tweak {
                Remove-Item run.ps1 -Force
                'upstream runner v1' | Out-File -Encoding utf8 run.launcher.ps1 -NoNewline
            }
        'CONSUMER CUSTOMIZED RUNNER' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'run.ps1') -NoNewline
        Push-Location $fx.Consumer
        try { git add run.ps1; git commit -q -m 'consumer customizes run.ps1' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        # Teach the running script about the new name, as a maintainer landing
        # such a rename would. Restored in the finally so no other test sees it.
        $savedManaged = $script:UpstreamManagedPaths
        try {
            $script:UpstreamManagedPaths = @($savedManaged) + 'run.launcher.ps1'
            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
            $rc | Should -Be 0
        }
        finally { $script:UpstreamManagedPaths = $savedManaged }

        Test-Path (Join-Path $fx.Consumer 'run.ps1') |
            Should -BeTrue -Because 'a rename must not delete a yielded file out from under the consumer'
        (Get-Content (Join-Path $fx.Consumer 'run.ps1') -Raw).Trim() | Should -Be 'CONSUMER CUSTOMIZED RUNNER'
    }

    It 'still ABORTS on drift to an ordinary managed path' {
        # Yielding is scoped to $script:YieldOnLocalChangePaths. CLAUDE.md and
        # friends must keep failing loudly, or this change quietly turns the
        # policy gate off for everything.
        $fx = New-DiffReplayFixture -Root $script:yieldRoot `
            -Seed { 'anchor body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'upstream new body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        'consumer override' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'CLAUDE.md') -NoNewline
        Push-Location $fx.Consumer
        try { git add CLAUDE.md; git commit -q -m 'local edit to managed file' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 2 -Because 'ordinary managed drift must still be a POLICY VIOLATION'
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw).Trim() | Should -Be 'consumer override'
    }

    It 'run.project.ps1 is never scaffolded' {
        # An empty extension point in every consumer is noise; absent already
        # means no customization.
        $script:TemplateScaffoldMap.Keys | Should -Not -Contain 'run.project.ps1'
        $script:TemplateScaffoldMap.Values | Should -Not -Contain 'run.project.ps1'
    }

    It 'run.project.ps1 is never delivered or deleted by sync' {
        Test-IsAlwaysLocalPath -Path 'run.project.ps1' | Should -BeTrue
        Test-IsUpstreamManagedPath -Path 'run.project.ps1' | Should -BeFalse
    }
}

Describe '.gitattributes delivery (issues #167, #449)' {
    BeforeAll {
        $script:upstreamRoot = Resolve-Path (Join-Path $PSScriptRoot '.') | Select-Object -ExpandProperty Path
    }

    # #167 removed the .gitattributes.template scaffold to make room for a
    # standalone Initialize-GitDefaults.ps1 (#160). That script was never built
    # and #160 is closed as not-planned, which left NOTHING delivering
    # .gitattributes to a consumer. #449 restores delivery through the
    # mechanism that already exists -- a same-name scaffold, seeded from the
    # live upstream file -- so #167's "no second competing template file" half
    # still holds while its "no scaffolding" half is superseded.

    It '$script:TemplateScaffoldMap does not map .gitattributes.template (issue #167)' {
        $script:TemplateScaffoldMap.Keys | Should -Not -Contain '.gitattributes.template'
    }

    It '.gitattributes.template file is absent from the upstream repo root (issue #167)' {
        Test-Path -LiteralPath (Join-Path $script:upstreamRoot '.gitattributes.template') | Should -BeFalse
    }

    It '.gitattributes.template is not in the upstream-managed path list (issue #167)' {
        Test-IsUpstreamManagedPath -Path '.gitattributes.template' | Should -BeFalse
    }

    It 'scaffolds .gitattributes same-name from the live upstream file (issue #449)' {
        $script:TemplateScaffoldMap.Keys | Should -Contain '.gitattributes'
        $script:TemplateScaffoldMap['.gitattributes'] | Should -Be '.gitattributes'
    }

    It 'scaffolds .gitattributes when absent and skips it when present, through the real map (issue #449)' {
        # Drives $script:TemplateScaffoldMap itself rather than a hand-built
        # map, so deleting the entry fails this test. Both branches are
        # asserted in ONE test on purpose: "skips when present" alone passes
        # just as well when the scaffolder was never told about the file at
        # all, which is exactly how a missing entry hides.
        $src = Join-Path $TestDrive ("ga-src-" + [guid]::NewGuid().ToString('N'))
        $absent = Join-Path $TestDrive ("ga-absent-" + [guid]::NewGuid().ToString('N'))
        $present = Join-Path $TestDrive ("ga-present-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $src, $absent, $present -Force | Out-Null

        Push-Location $src
        try {
            git init -q -b main
            git config user.email t@t.t
            git config user.name t
            'UPSTREAM_GITATTRIBUTES_BODY' | Out-File -Encoding utf8 .gitattributes -NoNewline
            git add -A | Out-Null
            git commit -q -m 'seed'
        } finally { Pop-Location }

        # Consumer has none -> upstream's is delivered.
        $scaffolded = @(Invoke-TemplateScaffold -SourceRoot $src -TargetRoot $absent -ScaffoldMap $script:TemplateScaffoldMap -Ref HEAD)
        $scaffolded | Should -Contain '.gitattributes'
        (Get-Content (Join-Path $absent '.gitattributes') -Raw).Trim() | Should -Be 'UPSTREAM_GITATTRIBUTES_BODY'

        # Consumer already has one -> the scaffolder RAN and chose to skip it.
        $consumerRules = '*.bat text eol=crlf'
        Set-Content -LiteralPath (Join-Path $present '.gitattributes') -Value $consumerRules -NoNewline
        $skipped = @(Invoke-TemplateScaffold -SourceRoot $src -TargetRoot $present -ScaffoldMap $script:TemplateScaffoldMap -Ref HEAD)
        $skipped | Should -Not -Contain '.gitattributes' -Because 'scaffolding fires only when the target is absent'
        (Get-Content (Join-Path $present '.gitattributes') -Raw) | Should -Be $consumerRules
    }

    It '.gitattributes remains on the always-local list (consumer-owned, never touched by sync)' {
        Test-IsAlwaysLocalPath -Path '.gitattributes' | Should -BeTrue
    }

    It '.gitattributes is not upstream-managed, so a consumer edit never trips the drift guard' {
        Test-IsUpstreamManagedPath -Path '.gitattributes' | Should -BeFalse
    }

    It '.gitattributes is NOT union-merged (issue #449)' {
        # Merge-FileFromUpstream APPENDS absent upstream chunks, and
        # .gitattributes is last-match-wins per attribute. Appending upstream's
        # `* text=auto eol=lf` would silently override every earlier, more
        # specific consumer rule -- a deliberate `*.bat text eol=crlf` would be
        # reversed. Tolerable for .gitignore; for .gitattributes it changes how
        # files are STORED.
        $script:MergePaths | Should -Not -Contain '.gitattributes'
    }

    It 'the upstream .gitattributes it seeds normalizes line endings' {
        $body = Get-Content -LiteralPath (Join-Path $script:upstreamRoot '.gitattributes') -Raw
        $body | Should -Match '(?m)^\* text=auto eol=lf$' -Because 'the seed is what closes the "no normalization at all" gap (issue #173)'
    }
}
Describe 'README.md.template bootstrap (issue #158)' {
    BeforeAll {
        $script:rmRepoRoot = Resolve-Path (Join-Path $PSScriptRoot '.') | Select-Object -ExpandProperty Path
    }

    It '$script:TemplateScaffoldMap maps README.md.template -> README.md' {
        $script:TemplateScaffoldMap.Keys | Should -Contain 'README.md.template'
        $script:TemplateScaffoldMap['README.md.template'] | Should -Be 'README.md'
    }

    It 'README.md.template exists at upstream repo root' {
        Test-Path -LiteralPath (Join-Path $script:rmRepoRoot 'README.md.template') | Should -BeTrue
    }

    It 'README.md is on the always-local list (consumer-owned once placed)' {
        Test-IsAlwaysLocalPath -Path 'README.md' | Should -BeTrue
    }

    It 'README.md.template is upstream-managed (so first-time scaffold flows from upstream)' {
        Test-IsUpstreamManagedPath -Path 'README.md.template' | Should -BeTrue
    }

    It 'creates consumer README.md on first scaffold when none exists' {
        $src = Join-Path $TestDrive 'rmt-src'
        $dst = Join-Path $TestDrive 'rmt-dst1'
        New-Item -ItemType Directory -Path $src, $dst -Force | Out-Null
        Set-Content -Path (Join-Path $src 'README.md.template') -Value 'README_TEMPLATE_BODY'
        $map = [ordered]@{ 'README.md.template' = 'README.md' }
        $result = @(Invoke-TemplateScaffold -SourceRoot $src -TargetRoot $dst -ScaffoldMap $map)
        $result | Should -Contain 'README.md'
        Test-Path (Join-Path $dst 'README.md') | Should -BeTrue
        (Get-Content (Join-Path $dst 'README.md') -Raw).Trim() | Should -Be 'README_TEMPLATE_BODY'
    }

    It 'leaves an existing consumer README.md untouched' {
        $src = Join-Path $TestDrive 'rmt-src2'
        $dst = Join-Path $TestDrive 'rmt-dst2'
        New-Item -ItemType Directory -Path $src, $dst -Force | Out-Null
        Set-Content -Path (Join-Path $src 'README.md.template') -Value 'README_TEMPLATE_BODY'
        Set-Content -Path (Join-Path $dst 'README.md')          -Value 'CONSUMER_OWNED_README'
        $map = [ordered]@{ 'README.md.template' = 'README.md' }
        $result = @(Invoke-TemplateScaffold -SourceRoot $src -TargetRoot $dst -ScaffoldMap $map)
        $result.Count | Should -Be 0
        (Get-Content (Join-Path $dst 'README.md') -Raw).Trim() | Should -Be 'CONSUMER_OWNED_README'
    }

    It 'template body carries the scaffolded-by-Pull-SDLC.ai marker comment' {
        $body = Get-Content -LiteralPath (Join-Path $script:rmRepoRoot 'README.md.template') -Raw
        $body | Should -Match 'scaffolded by Pull-SDLC\.ai on first sync'
    }

    It 'template uses H2 (not H1) for top-level sections so GitHubs auto-TOC works' {
        $body = Get-Content -LiteralPath (Join-Path $script:rmRepoRoot 'README.md.template') -Raw
        # Strip fenced code blocks before counting H1s -- a `# comment` inside a
        # ```bash fence is shell syntax, not a markdown heading.
        $stripped = [regex]::Replace($body, '(?s)```.*?```', '')
        $h1Count = ([regex]::Matches($stripped, '(?m)^#\s+')).Count
        $h1Count | Should -Be 1
        $body | Should -Match '(?m)^##\s+Overview'
        $body | Should -Match '(?m)^##\s+Quick Start'
        $body | Should -Match '(?m)^##\s+Support'
        $body | Should -Match '(?m)^##\s+License'
        $body | Should -Match '(?m)^##\s+Contributing'
    }
}

Describe 'Pull-SDLC.ai.ps1 end-to-end (regression for #26)' {
    BeforeEach {
        $script:repo = Join-Path ([System.IO.Path]::GetTempPath()) ("pull-e2e-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:repo | Out-Null
        Push-Location $script:repo
        git init -q
        git config user.email 't@t.t'
        git config user.name 't'
        git remote add origin 'https://github.com/SomeOrg/SomeProject.git'
        'seed' | Out-File -Encoding utf8 _seed.txt
        # Pre-create both scaffold targets so 0 templates get scaffolded.
        New-Item -ItemType Directory -Path .github/instructions -Force | Out-Null
        Set-Content -Path .github/instructions/project.instructions.md -Value 'existing'
        Set-Content -Path CLAUDE.project.md -Value 'existing'
        git add . | Out-Null
        git commit -q -m 'initial'
        Copy-Item (Join-Path $PSScriptRoot 'Pull-SDLC.ai.ps1') .
    }

    AfterEach {
        Pop-Location
        Remove-Item -Recurse -Force -LiteralPath $script:repo -ErrorAction SilentlyContinue
    }

    It 'does not throw "Count cannot be found" when no templates need scaffolding' {
        $stdout = Join-Path $script:repo 'out.txt'
        $stderr = Join-Path $script:repo 'err.txt'
        $proc = Start-Process pwsh -ArgumentList '-NoProfile','-NonInteractive','-File',(Join-Path $script:repo 'Pull-SDLC.ai.ps1') -WorkingDirectory $script:repo -RedirectStandardOutput $stdout -RedirectStandardError $stderr -Wait -PassThru -WindowStyle Hidden
        $combined = (Get-Content $stdout -Raw) + (Get-Content $stderr -Raw)
        $combined | Should -Not -Match "property 'Count' cannot be found"
    }
}

# --- New tests for diff-replay functionality (issue #298) ---

function global:New-DiffReplayFixture {
    <#
    .SYNOPSIS
        Builds a self-contained upstream + consumer git layout in $Root.
        - $Root\upstream is a normal repo seeded with managed paths.
        - $Root\consumer is a separate repo with $RemoteName -> upstream.
        Returns @{ Upstream; Consumer; AnchorSha; UpstreamHead }.
    .DESCRIPTION
        $Seed builds the anchor commit. $Tweak (optional) runs after the
        anchor commit and before the final commit; use it to stage adds,
        modifies, renames, deletes for the next upstream commit.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][scriptblock]$Seed,
        [scriptblock]$Tweak,
        [string]$RemoteName = 'sdlc.ai'
    )
    $upstream = Join-Path $Root 'upstream'
    $consumer = Join-Path $Root 'consumer'
    New-Item -ItemType Directory -Path $upstream -Force | Out-Null
    New-Item -ItemType Directory -Path $consumer -Force | Out-Null

    Push-Location $upstream
    try {
        git init -q -b main
        git config user.email u@u.u
        git config user.name u
        & $Seed
        git add -A | Out-Null
        git commit -q -m "anchor"
        $anchorSha = (git rev-parse HEAD).Trim()
        if ($Tweak) {
            & $Tweak
            git add -A | Out-Null
            git commit -q -m "upstream change"
        }
        $upstreamHead = (git rev-parse HEAD).Trim()
    } finally { Pop-Location }

    Push-Location $consumer
    try {
        git init -q -b main
        git config user.email c@c.c
        git config user.name c
        # Seed the consumer with the upstream anchor contents so HEAD blobs match anchor.
        & $Seed
        # Ensure README.md / .gitignore exist as consumer-owned baseline.
        if (-not (Test-Path README.md)) { 'consumer readme' | Out-File -Encoding utf8 README.md -NoNewline }
        if (-not (Test-Path .gitignore)) { '*.local' | Out-File -Encoding utf8 .gitignore -NoNewline }
        git add -A | Out-Null
        git commit -q -m "seed"
        git checkout -q -b chore/sdlc-sync
        git remote add $RemoteName $upstream
        git fetch $RemoteName --quiet 2>$null | Out-Null
    } finally { Pop-Location }

    return @{
        Upstream     = $upstream
        Consumer     = $consumer
        AnchorSha    = $anchorSha
        UpstreamHead = $upstreamHead
    }
}


function global:Find-BashExecutable {
    $bash = Get-Command bash -ErrorAction SilentlyContinue
    if ($bash) { return $bash.Source }

    $candidates = @(
        'C:\Program Files\Git\bin\bash.exe',
        'C:\Program Files\Git\usr\bin\bash.exe',
        'C:\Program Files (x86)\Git\bin\bash.exe',
        'C:\Program Files (x86)\Git\usr\bin\bash.exe'
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }

    return $null
}

function global:Invoke-GitForHookTest {
    param(
        [Parameter(Mandatory)][string]$WorkingDirectory,
        [Parameter(Mandatory)][string[]]$Arguments
    )

    $output = & git -C $WorkingDirectory @Arguments 2>&1
    [pscustomobject]@{
        ExitCode = $LASTEXITCODE
        Output   = ($output | Out-String)
    }
}

function global:New-PreCommitHookFixture {
    param([Parameter(Mandatory)][string]$Root)

    $sourceHook = Join-Path $PSScriptRoot '.githooks/pre-commit'
    Test-Path -LiteralPath $sourceHook | Should -BeTrue -Because 'the upstream pre-commit hook must be shipped'

    $repo = Join-Path $Root ('repo-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $repo -Force | Out-Null
    Push-Location $repo
    try {
        git init -q -b main
        git config user.email hook@example.test
        git config user.name HookTest
        New-Item -ItemType Directory -Path .githooks -Force | Out-Null
        Copy-Item -LiteralPath $sourceHook -Destination .githooks/pre-commit
        'seed' | Out-File -Encoding utf8 seed.txt -NoNewline
        git add -A | Out-Null
        git commit -q -m 'seed'
        git config core.hooksPath .githooks
    } finally { Pop-Location }

    return $repo
}

Describe '.githooks/pre-commit' {

    BeforeAll {
        $script:bashPath = Find-BashExecutable
    }

    BeforeEach {
        $script:hookFixtureRoot = Join-Path $TestDrive ("hook-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:hookFixtureRoot -Force | Out-Null
    }

    It 'can be invoked by bash' {
        $script:bashPath | Should -Not -BeNullOrEmpty -Because 'behavioral hook tests require bash; Git for Windows normally provides bash.exe'
        $sourceHook = Join-Path $PSScriptRoot '.githooks/pre-commit'
        Test-Path -LiteralPath $sourceHook | Should -BeTrue

        $result = & $script:bashPath -n $sourceHook 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($result | Out-String)
    }

    It 'rejects a commit from the repository root' {
        $script:bashPath | Should -Not -BeNullOrEmpty -Because 'behavioral hook tests require bash; Git for Windows normally provides bash.exe'
        $repo = New-PreCommitHookFixture -Root $script:hookFixtureRoot
        $checkout = Invoke-GitForHookTest -WorkingDirectory $repo -Arguments @('checkout','-q','-b','feature/root-block')
        $checkout.ExitCode | Should -Be 0 -Because $checkout.Output
        'root change' | Out-File -Encoding utf8 (Join-Path $repo 'root.txt') -NoNewline
        $add = Invoke-GitForHookTest -WorkingDirectory $repo -Arguments @('add','root.txt')
        $add.ExitCode | Should -Be 0 -Because $add.Output

        $commit = Invoke-GitForHookTest -WorkingDirectory $repo -Arguments @('commit','-m','root commit')

        $commit.ExitCode | Should -Not -Be 0
        $commit.Output | Should -Match 'COMMIT BLOCKED: You are committing from the repository root'
    }

    It 'rejects a commit on main from a worktree' {
        $script:bashPath | Should -Not -BeNullOrEmpty -Because 'behavioral hook tests require bash; Git for Windows normally provides bash.exe'
        $repo = New-PreCommitHookFixture -Root $script:hookFixtureRoot
        $checkout = Invoke-GitForHookTest -WorkingDirectory $repo -Arguments @('checkout','-q','-b','parking')
        $checkout.ExitCode | Should -Be 0 -Because $checkout.Output
        $mainWorktree = Join-Path $script:hookFixtureRoot 'main-worktree'
        $addWorktree = Invoke-GitForHookTest -WorkingDirectory $repo -Arguments @('worktree','add','-q',$mainWorktree,'main')
        $addWorktree.ExitCode | Should -Be 0 -Because $addWorktree.Output
        'main change' | Out-File -Encoding utf8 (Join-Path $mainWorktree 'main.txt') -NoNewline
        $add = Invoke-GitForHookTest -WorkingDirectory $mainWorktree -Arguments @('add','main.txt')
        $add.ExitCode | Should -Be 0 -Because $add.Output

        $commit = Invoke-GitForHookTest -WorkingDirectory $mainWorktree -Arguments @('commit','-m','main commit')

        $commit.ExitCode | Should -Not -Be 0
        $commit.Output | Should -Match "COMMIT BLOCKED: You are on the 'main' branch"
    }

    It 'allows a commit from a feature-branch worktree' {
        $script:bashPath | Should -Not -BeNullOrEmpty -Because 'behavioral hook tests require bash; Git for Windows normally provides bash.exe'
        $repo = New-PreCommitHookFixture -Root $script:hookFixtureRoot
        $checkout = Invoke-GitForHookTest -WorkingDirectory $repo -Arguments @('checkout','-q','-b','parking')
        $checkout.ExitCode | Should -Be 0 -Because $checkout.Output
        $featureWorktree = Join-Path $script:hookFixtureRoot 'feature-worktree'
        $addWorktree = Invoke-GitForHookTest -WorkingDirectory $repo -Arguments @('worktree','add','-q','-b','feature/hook-pass',$featureWorktree,'main')
        $addWorktree.ExitCode | Should -Be 0 -Because $addWorktree.Output
        'feature change' | Out-File -Encoding utf8 (Join-Path $featureWorktree 'feature.txt') -NoNewline
        $add = Invoke-GitForHookTest -WorkingDirectory $featureWorktree -Arguments @('add','feature.txt')
        $add.ExitCode | Should -Be 0 -Because $add.Output

        $commit = Invoke-GitForHookTest -WorkingDirectory $featureWorktree -Arguments @('commit','-m','feature commit')

        $commit.ExitCode | Should -Be 0 -Because $commit.Output
    }
}

Describe 'Get-UpstreamOps' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("fx-" + [guid]::NewGuid().ToString('N'))
    }

    It 'returns an A row for a newly added file under a managed path' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; 'one' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline } `
            -Tweak { 'two' | Out-File -Encoding utf8 .github/agents/b.md -NoNewline }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('CLAUDE.md','.github/copilot-instructions.md','.github/agents/','.github/skills/','.github/instructions/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Op -eq 'A' -and $_.Path -eq '.github/agents/b.md' }) | Should -Not -BeNullOrEmpty
    }


    It 'returns an A row for a newly added file under .githooks' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak {
                New-Item -ItemType Directory -Path .githooks -Force | Out-Null
                'hook body' | Out-File -Encoding utf8 .githooks/pre-commit -NoNewline
            }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths $script:UpstreamManagedPaths -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Op -eq 'A' -and $_.Path -eq '.githooks/pre-commit' }) |
            Should -Not -BeNullOrEmpty -Because '.githooks must be upstream-managed so hooks reach consumers'
    }

    It 'returns a D row when upstream deletes a managed file' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; 'one' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline } `
            -Tweak { Remove-Item .github/agents/a.md }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('CLAUDE.md','.github/copilot-instructions.md','.github/agents/','.github/skills/','.github/instructions/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Op -eq 'D' -and $_.Path -eq '.github/agents/a.md' }) | Should -Not -BeNullOrEmpty
    }

    It 'returns an M row when upstream modifies a managed file' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'v1' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'v2 with more content to avoid break detection threshold' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('CLAUDE.md','.github/copilot-instructions.md','.github/agents/','.github/skills/','.github/instructions/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Op -eq 'M' -and $_.Path -eq 'CLAUDE.md' }) | Should -Not -BeNullOrEmpty
    }

    It 'returns an R row for an upstream rename' {
        $body = ("aaaaaaaa`nbbbbbbbb`ncccccccc`ndddddddd`neeeeeeee`n" * 4)
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; $body | Out-File -Encoding utf8 .github/agents/old.md -NoNewline } `
            -Tweak { git mv .github/agents/old.md .github/agents/new.md }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('CLAUDE.md','.github/copilot-instructions.md','.github/agents/','.github/skills/','.github/instructions/') -RepoRoot $fx.Consumer
        $r = $ops | Where-Object { $_.Op -eq 'R' }
        $r | Should -Not -BeNullOrEmpty
        $r.OldPath | Should -Be '.github/agents/old.md'
        $r.Path    | Should -Be '.github/agents/new.md'
    }

    It 'replays the Consolidate-Tasks -> Consolidate-Specs rename as an orphan-removing op when both names are managed (issue #184)' {
        # Guards the orphan-cleanup contract: the retired filename must stay in
        # ManagedPaths so the diff-replay pathspec sees both sides and removes
        # the stale Consolidate-Tasks.ps1 from consumer trees. If the old name
        # were dropped from the pathspec, git would emit an add-only op and the
        # orphan would survive -- this test would then fail.
        $body = ("aaaaaaaa`nbbbbbbbb`ncccccccc`ndddddddd`neeeeeeee`n" * 4)
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { $body | Out-File -Encoding utf8 Consolidate-Tasks.ps1 -NoNewline } `
            -Tweak { git mv Consolidate-Tasks.ps1 Consolidate-Specs.ps1 }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('Consolidate-Tasks.ps1','Consolidate-Specs.ps1') -RepoRoot $fx.Consumer
        # The old path must be removed (either as the OldPath of a rename op or
        # as a standalone delete) and the new path must be written.
        $removesOld = $ops | Where-Object { ($_.Op -eq 'R' -and $_.OldPath -eq 'Consolidate-Tasks.ps1') -or ($_.Op -eq 'D' -and $_.Path -eq 'Consolidate-Tasks.ps1') }
        $removesOld | Should -Not -BeNullOrEmpty -Because 'the stale Consolidate-Tasks.ps1 must be removed from consumer trees'
        $writesNew = $ops | Where-Object { $_.Path -eq 'Consolidate-Specs.ps1' }
        $writesNew | Should -Not -BeNullOrEmpty -Because 'the renamed Consolidate-Specs.ps1 must be delivered'
    }

    It 'returns every managed file when called with empty anchor (bootstrap)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'x' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'y' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
                'z' | Out-File -Encoding utf8 .github/agents/b.md -NoNewline
            }
        $ops = Get-UpstreamOps -Anchor '' -Ref 'sdlc.ai/main' -ManagedPaths @('CLAUDE.md','.github/copilot-instructions.md','.github/agents/','.github/skills/','.github/instructions/') -RepoRoot $fx.Consumer
        $paths = $ops | ForEach-Object { $_.Path } | Sort-Object
        $paths | Should -Contain 'CLAUDE.md'
        $paths | Should -Contain '.github/agents/a.md'
        $paths | Should -Contain '.github/agents/b.md'
        ($ops | Where-Object { $_.Op -ne 'A' }) | Should -BeNullOrEmpty
    }

    It 'filters out always-local paths even when upstream changed them' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'orig readme' | Out-File -Encoding utf8 README.md -NoNewline } `
            -Tweak { 'upstream readme override' | Out-File -Encoding utf8 README.md -NoNewline }
        # Include README.md explicitly in managed paths to simulate the worst case.
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('README.md') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -eq 'README.md' }) | Should -BeNullOrEmpty
    }

    It 'filters out .github/instructions/project.instructions.md (always-local under managed prefix)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/instructions -Force | Out-Null
                'should not sync' | Out-File -Encoding utf8 .github/instructions/project.instructions.md -NoNewline
            } `
            -Tweak { 'changed upstream' | Out-File -Encoding utf8 .github/instructions/project.instructions.md -NoNewline }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('CLAUDE.md','.github/copilot-instructions.md','.github/agents/','.github/skills/','.github/instructions/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -match 'project\.instructions\.md' }) | Should -BeNullOrEmpty
    }

    It 'does not enqueue an op for a consumer-owned .github/skills/project-*/ file even when upstream changed it (issue #214)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/skills/project-foo -Force | Out-Null
                'consumer skill' | Out-File -Encoding utf8 .github/skills/project-foo/SKILL.md -NoNewline
            } `
            -Tweak { 'upstream override that must be ignored' | Out-File -Encoding utf8 .github/skills/project-foo/SKILL.md -NoNewline }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('.github/skills/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -match 'project-foo' }) | Should -BeNullOrEmpty
    }

    It 'filters out an upstream delete of a consumer-owned .github/skills/project-*/ file so consumers keep their copy (issue #214)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                # File exists at the anchor (both upstream and consumer have it)...
                New-Item -ItemType Directory -Path .github/skills/project-del -Force | Out-Null
                'skill body' | Out-File -Encoding utf8 .github/skills/project-del/SKILL.md -NoNewline
            } `
            -Tweak {
                # ...and upstream deletes it. The raw diff yields a D op, but the
                # always-local rule must drop it so the consumer's copy survives.
                Remove-Item .github/skills/project-del/SKILL.md
            }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('.github/skills/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -match 'project-del' }) | Should -BeNullOrEmpty
    }

    It 'still delivers *.template / .gitkeep scaffolds under a project-* skill from upstream (issue #214)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/skills -Force | Out-Null; 'x' | Out-File -Encoding utf8 .github/skills/anchor.md -NoNewline } `
            -Tweak {
                New-Item -ItemType Directory -Path .github/skills/project-example -Force | Out-Null
                'starter' | Out-File -Encoding utf8 .github/skills/project-example/SKILL.md.template -NoNewline
                '' | Out-File -Encoding utf8 .github/skills/project-example/.gitkeep -NoNewline
            }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('.github/skills/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -eq '.github/skills/project-example/SKILL.md.template' }) | Should -Not -BeNullOrEmpty
        ($ops | Where-Object { $_.Path -eq '.github/skills/project-example/.gitkeep' }) | Should -Not -BeNullOrEmpty
    }

    It 'does not enqueue an op for consumer-owned run.Tests.ps1 / copilot-setup-steps.yml even when upstream changes them (issue #222)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'consumer runner' | Out-File -Encoding utf8 run.ps1 -NoNewline
                'consumer runner tests' | Out-File -Encoding utf8 run.Tests.ps1 -NoNewline
                New-Item -ItemType Directory -Path .github/workflows -Force | Out-Null
                'consumer setup' | Out-File -Encoding utf8 .github/workflows/copilot-setup-steps.yml -NoNewline
            } `
            -Tweak {
                'upstream override that must be ignored' | Out-File -Encoding utf8 run.ps1 -NoNewline
                'upstream tests override' | Out-File -Encoding utf8 run.Tests.ps1 -NoNewline
                'upstream setup override' | Out-File -Encoding utf8 .github/workflows/copilot-setup-steps.yml -NoNewline
            }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('run.ps1','run.Tests.ps1','.github/workflows/copilot-setup-steps.yml') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -eq 'run.Tests.ps1' }) | Should -BeNullOrEmpty
        ($ops | Where-Object { $_.Path -eq '.github/workflows/copilot-setup-steps.yml' }) | Should -BeNullOrEmpty
        # run.ps1 is the opposite case now -- it MUST enqueue, or the whole
        # point of issue #462 (consumers receive upstream fixes) is lost.
        ($ops | Where-Object { $_.Path -eq 'run.ps1' }) | Should -Not -BeNullOrEmpty -Because 'run.ps1 is upstream-managed as of issue #462'
    }
}

Describe 'Invoke-UpstreamOp' {

    It 'stops with the reason when git cannot give the content, and leaves the file as it was' {
        $fx = New-DiffReplayFixture -Root (Join-Path $TestDrive ("op-" + [guid]::NewGuid().ToString('N'))) `
            -Seed { 'v1' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'v2' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        $file = Join-Path $fx.Consumer 'CLAUDE.md'
        Set-Content -LiteralPath $file -Value 'mine' -NoNewline
        { Invoke-UpstreamOp -Op @{ Op = 'M'; Path = 'CLAUDE.md'; OldPath = $null } -Ref 'sdlc.ai/no-such-branch' -RepoRoot $fx.Consumer } |
            Should -Throw '*sdlc.ai/no-such-branch:CLAUDE.md failed*'
        Get-Content -LiteralPath $file -Raw | Should -Be 'mine'
    }

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("op-" + [guid]::NewGuid().ToString('N'))
    }

    It 'A op writes the upstream blob byte-for-byte' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'baseline' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; "hello`nworld`n" | Out-File -Encoding utf8 .github/agents/new.md -NoNewline }
        Invoke-UpstreamOp -Op @{ Op = 'A'; Path = '.github/agents/new.md'; OldPath = $null } -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        Push-Location $fx.Consumer
        try {
            $local = (git hash-object -- .github/agents/new.md).Trim()
            $upstream = (git rev-parse "sdlc.ai/main:.github/agents/new.md").Trim()
            $local | Should -Be $upstream
        } finally { Pop-Location }
    }

    It 'D op removes the local file' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; 'x' | Out-File -Encoding utf8 .github/agents/old.md -NoNewline }
        Test-Path (Join-Path $fx.Consumer '.github/agents/old.md') | Should -BeTrue
        Invoke-UpstreamOp -Op @{ Op = 'D'; Path = '.github/agents/old.md'; OldPath = $null } -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        Test-Path (Join-Path $fx.Consumer '.github/agents/old.md') | Should -BeFalse
    }

    It 'R op deletes the old path and writes the new one' {
        $body = ("aaaaaaaa`nbbbbbbbb`ncccccccc`ndddddddd`neeeeeeee`n" * 4)
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; $body | Out-File -Encoding utf8 .github/agents/old.md -NoNewline } `
            -Tweak { git mv .github/agents/old.md .github/agents/new.md }
        Invoke-UpstreamOp -Op @{ Op = 'R'; Path = '.github/agents/new.md'; OldPath = '.github/agents/old.md' } -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        Test-Path (Join-Path $fx.Consumer '.github/agents/old.md') | Should -BeFalse
        Test-Path (Join-Path $fx.Consumer '.github/agents/new.md') | Should -BeTrue
    }
}

Describe 'Invoke-PullSDLC end-to-end' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("e2e-" + [guid]::NewGuid().ToString('N'))
    }

    It 'bootstraps when no anchor is present and writes the state file + sync commit' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'aaa' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
            }
        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch
        $rc | Should -Be 0
        Test-Path (Join-Path $fx.Consumer '.sdlc-ai-sync.json') | Should -BeTrue
        $state = Get-Content (Join-Path $fx.Consumer '.sdlc-ai-sync.json') -Raw | ConvertFrom-Json
        $state.lastSyncCommit | Should -Be $fx.UpstreamHead
        Push-Location $fx.Consumer
        try {
            (git log -1 --pretty=%s).Trim() | Should -Match '^chore: sync IntelliSDLC\.ai to'
        } finally { Pop-Location }
    }

    It 'D row deletes the file and a rerun is a no-op' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; 'will be deleted' | Out-File -Encoding utf8 .github/agents/zap.md -NoNewline } `
            -Tweak { Remove-Item .github/agents/zap.md }
        # Seed the state file with the anchor so we don't bootstrap.
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        Test-Path (Join-Path $fx.Consumer '.github/agents/zap.md') | Should -BeFalse

        # Rerun -- no ops, no new sync commit (state already current).
        $beforeSha = $null
        Push-Location $fx.Consumer
        try { $beforeSha = (git rev-parse HEAD).Trim() } finally { Pop-Location }
        $rc2 = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc2 | Should -Be 0
        Push-Location $fx.Consumer
        try {
            $afterSha = (git rev-parse HEAD).Trim()
            # Allow a state-file refresh commit (syncedAt timestamp changes) but
            # never a content commit.
            $changed = git diff --name-only "$beforeSha..HEAD"
            $changed | Where-Object { $_ -ne '.sdlc-ai-sync.json' } | Should -BeNullOrEmpty
        } finally { Pop-Location }
    }

    It 'pre-flight guard aborts when an upstream-managed file has local drift' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'anchor body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'upstream new body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        # Consumer locally edits the managed file -- policy violation.
        'consumer override' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'CLAUDE.md') -NoNewline
        Push-Location $fx.Consumer
        try { git add CLAUDE.md; git commit -q -m 'local edit to managed file' } finally { Pop-Location }
        # Set anchor.
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 2
        # CLAUDE.md should NOT have been overwritten.
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'consumer override'
    }

    It 'does not sweep a consumer''s uncommitted run.ps1 edits into the sync commit (issue #222)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'upstream runner' | Out-File -Encoding utf8 run.ps1 -NoNewline
            } `
            -Tweak { 'upstream claude v2 with more content to sync' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        # Consumer has an UNCOMMITTED local edit to its (consumer-owned) run.ps1.
        'CONSUMER UNCOMMITTED EDIT' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'run.ps1') -NoNewline
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        Push-Location $fx.Consumer
        try {
            # The sync commit updated CLAUDE.md but must NOT include run.ps1.
            $syncFiles = @(git show --name-only --pretty=format: HEAD | Where-Object { $_ })
            $syncFiles | Should -Contain 'CLAUDE.md'
            $syncFiles | Should -Not -Contain 'run.ps1' -Because 'run.ps1 is consumer-owned and must never be staged into the sync commit (issue #222)'
            # The consumer's uncommitted edit survives untouched in the working tree.
            (Get-Content run.ps1 -Raw).Trim() | Should -Be 'CONSUMER UNCOMMITTED EDIT'
        } finally { Pop-Location }
    }

    It '-Force bypasses the pre-flight guard and overwrites' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'anchor body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'upstream new body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        'consumer override' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'CLAUDE.md') -NoNewline
        Push-Location $fx.Consumer
        try { git add CLAUDE.md; git commit -q -m 'local edit to managed file' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -Force
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'upstream new body'
    }

    It '-WhatIf prints ops but leaves the working tree untouched' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; 'one' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline } `
            -Tweak {
                'TWO' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
                'three' | Out-File -Encoding utf8 .github/agents/b.md -NoNewline
            }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $beforeA = (Get-Content (Join-Path $fx.Consumer '.github/agents/a.md') -Raw)
        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -WhatIf
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer '.github/agents/a.md') -Raw) | Should -Be $beforeA
        Test-Path (Join-Path $fx.Consumer '.github/agents/b.md') | Should -BeFalse
    }

    It 'README.md is immune to upstream changes' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'consumer-baseline' | Out-File -Encoding utf8 README.md -NoNewline
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            } `
            -Tweak {
                'UPSTREAM README OVERRIDE' | Out-File -Encoding utf8 README.md -NoNewline
                'new claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            }
        # Make consumer README differ from upstream anchor by re-writing post-seed:
        'consumer-only readme content' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'README.md') -NoNewline
        Push-Location $fx.Consumer
        try { git add README.md; git commit -q -m 'consumer readme' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'README.md') -Raw) | Should -Be 'consumer-only readme content'
        # CLAUDE.md did get updated.
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'new claude'
    }

    It 'scaffolds docs/README.md from upstream content on first sync into an empty consumer (issue #156)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                New-Item -ItemType Directory -Path docs -Force | Out-Null
                'UPSTREAM_DOCS_README_BODY' | Out-File -Encoding utf8 docs/README.md -NoNewline
            }
        # Consumer has no docs/ at all -- this is the "first sync into empty consumer" case.
        Remove-Item -Recurse -Force (Join-Path $fx.Consumer 'docs') -ErrorAction SilentlyContinue

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch
        $rc | Should -Be 0
        $scaffolded = Join-Path $fx.Consumer 'docs/README.md'
        Test-Path $scaffolded | Should -BeTrue
        (Get-Content $scaffolded -Raw).Trim() | Should -Be 'UPSTREAM_DOCS_README_BODY'
    }

    It 'preserves consumer edits to docs/README.md on subsequent sync (issue #156)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                New-Item -ItemType Directory -Path docs -Force | Out-Null
                'UPSTREAM_DOCS_README_BODY' | Out-File -Encoding utf8 docs/README.md -NoNewline
            } `
            -Tweak {
                'UPSTREAM_DOCS_README_BODY_V2' | Out-File -Encoding utf8 docs/README.md -NoNewline
            }
        # Consumer has its own edited docs/README.md tracked in git.
        New-Item -ItemType Directory -Path (Join-Path $fx.Consumer 'docs') -Force | Out-Null
        'CONSUMER_EDITED_BODY' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'docs/README.md') -NoNewline
        Push-Location $fx.Consumer
        try { git add docs/README.md; git commit -q -m 'consumer docs readme' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'docs/README.md') -Raw) | Should -Be 'CONSUMER_EDITED_BODY'
    }

    It 'scaffolds .gitattributes from upstream content on first sync into an empty consumer (issue #449)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                '* text=auto eol=lf' | Out-File -Encoding utf8 .gitattributes -NoNewline
            }
        # Four of five known consumers have no .gitattributes at all (issue #173).
        Remove-Item -Force (Join-Path $fx.Consumer '.gitattributes') -ErrorAction SilentlyContinue

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch
        $rc | Should -Be 0
        $scaffolded = Join-Path $fx.Consumer '.gitattributes'
        Test-Path $scaffolded | Should -BeTrue
        (Get-Content $scaffolded -Raw).Trim() | Should -Be '* text=auto eol=lf'
    }

    It 'never overwrites a consumer that already has a .gitattributes (issue #449)' {
        # The scaffold fires only when the target is absent. This is the whole
        # reason #449 chose scaffold-once over union-merge: a consumer with a
        # 44-rule .gitattributes must come through a sync untouched.
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                '* text=auto eol=lf' | Out-File -Encoding utf8 .gitattributes -NoNewline
                New-Item -ItemType Directory -Path docs -Force | Out-Null
                'UPSTREAM_DOCS_README_BODY' | Out-File -Encoding utf8 docs/README.md -NoNewline
            } `
            -Tweak {
                'baseline-claude-v2' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            }
        $consumerRules = "*.bat text eol=crlf`n* text=auto eol=lf"
        Set-Content -LiteralPath (Join-Path $fx.Consumer '.gitattributes') -Value $consumerRules -NoNewline
        Push-Location $fx.Consumer
        try { git add .gitattributes; git commit -q -m 'consumer gitattributes' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        # Remove another same-name scaffold target so the scaffolder is known
        # to have run in THIS sync. Without this, the assertion below passes
        # equally well when scaffolding never engaged at all.
        Remove-Item -Force (Join-Path $fx.Consumer 'docs/README.md') -ErrorAction SilentlyContinue

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        Test-Path (Join-Path $fx.Consumer 'docs/README.md') | Should -BeTrue -Because 'the scaffolder must have run for the skip below to mean anything'
        (Get-Content (Join-Path $fx.Consumer '.gitattributes') -Raw) | Should -Be $consumerRules -Because 'appending upstream rules would reverse the consumer .bat rule'
        # And CLAUDE.md still synced, so the run was not a no-op.
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'baseline-claude-v2'
    }

    It 'scaffolds README.md from README.md.template on first sync into an empty consumer (issue #158)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'UPSTREAM_README_TEMPLATE_BODY' | Out-File -Encoding utf8 README.md.template -NoNewline
            }
        # Consumer starts with no README.md at all.
        Remove-Item (Join-Path $fx.Consumer 'README.md') -ErrorAction SilentlyContinue

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch
        $rc | Should -Be 0
        $scaffolded = Join-Path $fx.Consumer 'README.md'
        Test-Path $scaffolded | Should -BeTrue
        (Get-Content $scaffolded -Raw).Trim() | Should -Be 'UPSTREAM_README_TEMPLATE_BODY'
    }

    It 'preserves consumer-owned README.md on subsequent sync even when upstream template changes (issue #158)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'UPSTREAM_README_TEMPLATE_BODY' | Out-File -Encoding utf8 README.md.template -NoNewline
            } `
            -Tweak {
                'UPSTREAM_README_TEMPLATE_BODY_V2' | Out-File -Encoding utf8 README.md.template -NoNewline
            }
        # Consumer has its own README.md tracked in git, plus the synced state file.
        'CONSUMER_OWNED_README' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'README.md') -NoNewline
        Push-Location $fx.Consumer
        try { git add README.md; git commit -q -m 'consumer readme' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'README.md') -Raw) | Should -Be 'CONSUMER_OWNED_README'
    }
}

function global:New-StaleUpstreamFixture {
    <#
    .SYNOPSIS
        Builds an upstream whose managed path passes through three versions and a
        consumer whose HEAD holds the *oldest* upstream version -- not the recorded
        anchor. Returns @{ Upstream; Consumer; AnchorSha; UpstreamHead; Path }.
    .DESCRIPTION
        Reproduces the self-update / mis-recorded-anchor scenario: the consumer's
        committed managed file is genuine upstream content, just from a different
        commit than the recorded anchor. When -TipUnchangedFromAnchor is set the
        tip commit touches a *different* managed file, so the managed path stays at
        the anchor version through the tip -- exercising the reconciliation path
        where the anchor->tip diff emits no op for the stale managed file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [string]$Path = 'CLAUDE.md',
        [string]$OtherPath = '.github/copilot-instructions.md',
        [switch]$TipUnchangedFromAnchor,
        [string]$RemoteName = 'sdlc.ai'
    )
    $upstream = Join-Path $Root 'upstream'
    $consumer = Join-Path $Root 'consumer'
    New-Item -ItemType Directory -Path $upstream -Force | Out-Null
    New-Item -ItemType Directory -Path $consumer -Force | Out-Null

    Push-Location $upstream
    try {
        git init -q -b main
        git config user.email u@u.u; git config user.name u
        New-Item -ItemType Directory -Path (Split-Path $OtherPath) -Force | Out-Null
        'v1-old-upstream' | Out-File -Encoding utf8 $Path -NoNewline
        'instructions-v1' | Out-File -Encoding utf8 $OtherPath -NoNewline
        git add -A | Out-Null; git commit -q -m 'v1'
        'v2-anchor' | Out-File -Encoding utf8 $Path -NoNewline
        git add -A | Out-Null; git commit -q -m 'v2 anchor'
        $anchorSha = (git rev-parse HEAD).Trim()
        if ($TipUnchangedFromAnchor) {
            # Leave $Path at v2; advance a different managed file so tip != anchor.
            'instructions-v2' | Out-File -Encoding utf8 $OtherPath -NoNewline
        }
        else {
            'v3-tip' | Out-File -Encoding utf8 $Path -NoNewline
        }
        git add -A | Out-Null; git commit -q -m 'v3 tip'
        $upstreamHead = (git rev-parse HEAD).Trim()
    } finally { Pop-Location }

    Push-Location $consumer
    try {
        git init -q -b main
        git config user.email c@c.c; git config user.name c
        # Consumer HEAD holds the OLDEST upstream version of the managed file.
        New-Item -ItemType Directory -Path (Split-Path $OtherPath) -Force | Out-Null
        'v1-old-upstream' | Out-File -Encoding utf8 $Path -NoNewline
        'instructions-v1' | Out-File -Encoding utf8 $OtherPath -NoNewline
        'consumer readme' | Out-File -Encoding utf8 README.md -NoNewline
        '*.local' | Out-File -Encoding utf8 .gitignore -NoNewline
        git add -A | Out-Null; git commit -q -m 'seed'
        git checkout -q -b chore/sdlc-sync
        git remote add $RemoteName $upstream
        git fetch $RemoteName --quiet 2>$null | Out-Null
    } finally { Pop-Location }

    return @{
        Upstream     = $upstream
        Consumer     = $consumer
        AnchorSha    = $anchorSha
        UpstreamHead = $upstreamHead
        Path         = $Path
    }
}

Describe 'Invoke-PullSDLC upstream-sourced managed files are not local drift' {

    BeforeEach {
        $script:staleRoot = Join-Path $TestDrive ("stale-" + [guid]::NewGuid().ToString('N'))
    }

    It 'does not raise a policy violation when HEAD holds an older upstream version (changed at tip)' {
        $fx = New-StaleUpstreamFixture -Root $script:staleRoot
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer $fx.Path) -Raw) | Should -Be 'v3-tip'
    }

    It 'reconciles a stale managed file to the tip even when the anchor->tip diff has no op for it' {
        $fx = New-StaleUpstreamFixture -Root $script:staleRoot -TipUnchangedFromAnchor
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        # Tip never advanced $Path past the anchor version, but the consumer's
        # stale v1 must still be reconciled up to the tip's v2.
        (Get-Content (Join-Path $fx.Consumer $fx.Path) -Raw) | Should -Be 'v2-anchor'
    }
}

Describe 'Test-CommitContextAllowed' {

    BeforeEach {
        $script:ctxRoot = Join-Path $TestDrive ("ctx-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:ctxRoot -Force | Out-Null
        Push-Location $script:ctxRoot
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            'seed' | Out-File -Encoding utf8 README.md -NoNewline
            git add -A | Out-Null
            git commit -q -m 'seed'
            # Default fixture: established repo with an origin remote.
            git remote add origin https://example.invalid/owner/repo.git
        } finally { Pop-Location }
    }

    It 'blocks when HEAD is on the protected branch' {
        $r = Test-CommitContextAllowed -RepoRoot $script:ctxRoot -ProtectedBranch 'main'
        $r.Allowed | Should -BeFalse
        $r.Branch | Should -Be 'main'
        $r.Reason | Should -Match "protected branch 'main'"
    }

    It 'allows when HEAD is on a feature branch' {
        Push-Location $script:ctxRoot
        try { git checkout -q -b chore/sdlc-sync } finally { Pop-Location }
        $r = Test-CommitContextAllowed -RepoRoot $script:ctxRoot -ProtectedBranch 'main'
        $r.Allowed | Should -BeTrue
        $r.Branch | Should -Be 'chore/sdlc-sync'
    }

    It 'still blocks on protected branch even with no origin remote (no carve-out -- handled by caller via Test-IsBootstrapSync)' {
        Push-Location $script:ctxRoot
        try { git remote remove origin } finally { Pop-Location }
        $r = Test-CommitContextAllowed -RepoRoot $script:ctxRoot -ProtectedBranch 'main'
        $r.Allowed | Should -BeFalse
        $r.Branch | Should -Be 'main'
    }
}

Describe 'Test-IsBootstrapSync' {

    BeforeEach {
        $script:bsRoot = Join-Path $TestDrive ("bs-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:bsRoot -Force | Out-Null
        Push-Location $script:bsRoot
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            'seed' | Out-File -Encoding utf8 README.md -NoNewline
            git add -A | Out-Null
            git commit -q -m 'seed'
        } finally { Pop-Location }
    }

    It 'returns $true when neither state file nor prior sync commit exist' {
        Test-IsBootstrapSync -RepoRoot $script:bsRoot | Should -BeTrue
    }

    It 'returns $false when .sdlc-ai-sync.json exists' {
        $statePath = Join-Path $script:bsRoot '.sdlc-ai-sync.json'
        '{"remote":"sdlc.ai","ref":"main","lastSyncCommit":"abc","syncedAt":"2026-01-01T00:00:00Z"}' |
            Out-File -Encoding utf8 -LiteralPath $statePath -NoNewline
        Test-IsBootstrapSync -RepoRoot $script:bsRoot | Should -BeFalse
    }

    It 'returns $false when a prior chore sync commit is present in the log' {
        Push-Location $script:bsRoot
        try {
            'x' | Out-File -Encoding utf8 -LiteralPath (Join-Path $script:bsRoot 'CLAUDE.md') -NoNewline
            git add -A | Out-Null
            git commit -q -m 'chore: sync IntelliSDLC.ai @ deadbeef'
        } finally { Pop-Location }
        Test-IsBootstrapSync -RepoRoot $script:bsRoot | Should -BeFalse
    }
}

Describe 'Invoke-PullSDLC protected-branch guard' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("guard-" + [guid]::NewGuid().ToString('N'))
    }

    It 'aborts with rc=3 in steady state on main with -NoAutoWorktree (no -CommitOnMain)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        # Steady state: plant a state file so Test-IsBootstrapSync returns $false.
        '{"remote":"sdlc.ai","ref":"main","lastSyncCommit":"abc","syncedAt":"2026-01-01T00:00:00Z"}' |
            Out-File -Encoding utf8 -LiteralPath (Join-Path $fx.Consumer '.sdlc-ai-sync.json') -NoNewline
        # Move the consumer back onto main so the guard fires.
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git remote add origin https://example.invalid/owner/repo.git
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoWorktree
        $rc | Should -Be 3
        # Working tree must be untouched.
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'a'
    }

    It '-CommitOnMain bypasses the guard on main in steady state' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        # Steady state: plant a state file so Test-IsBootstrapSync returns $false.
        '{"remote":"sdlc.ai","ref":"main","lastSyncCommit":"abc","syncedAt":"2026-01-01T00:00:00Z"}' |
            Out-File -Encoding utf8 -LiteralPath (Join-Path $fx.Consumer '.sdlc-ai-sync.json') -NoNewline
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git remote add origin https://example.invalid/owner/repo.git
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -CommitOnMain
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'b'
    }

    It '-WhatIf bypasses the guard even on main (no mutation possible)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git remote add origin https://example.invalid/owner/repo.git
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -WhatIf
        $rc | Should -Be 0
        # Untouched.
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'a'
    }

    It 'routes a bootstrap sync to the worktree when origin is configured (issue #567)' {
        # Bootstrap state: no .sdlc-ai-sync.json, no prior sync commit -- and an
        # origin to open the PR against. Bootstrap state alone NO LONGER enables
        # commit-on-main: a first sync is reviewable like any other, and routing it
        # through the worktree is what stops the sync tripping over the guard hook
        # it installs (issue #567). Commit-on-main is now reserved for the states
        # where the worktree path cannot deliver at all -- no commits yet, or no
        # origin to push to (both covered below).
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        $origin = Join-Path (Split-Path $fx.Consumer -Parent) 'origin.git'
        git init --bare -q -b main $origin
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git remote add origin $origin
            git push -q origin main
        } finally { Pop-Location }

        # -NoAutoPR only skips the `gh pr create` call; the route under test is the
        # worktree + commit, which is what the guard hook accepts.
        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR
        $rc | Should -Be 0
        Push-Location $fx.Consumer
        try {
            (git log -1 --pretty=%s main).Trim() | Should -Be 'seed' -Because 'main must not carry the sync commit'
        } finally { Pop-Location }
        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        (Get-Content (Join-Path $wt 'CLAUDE.md') -Raw) | Should -Be 'b'
    }

    It 'allows direct commit on main when no origin is configured (brand-new project, bootstrap state)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        # Move to main; do NOT add origin -- this is the brand-new project case.
        Push-Location $fx.Consumer
        try { git checkout -q main } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch
        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'b'
    }

    It '-CommitOnMain:$false forces auto-worktree-or-block even at bootstrap' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        # Bootstrap state (no state file, no prior sync commit) but user
        # explicitly opts out of commit-on-main; with -NoAutoWorktree
        # we should rc=3 instead of falling through to commit on main.
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git remote add origin https://example.invalid/owner/repo.git
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoWorktree -CommitOnMain:$false
        $rc | Should -Be 3
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'a'
    }
}

function global:New-GuardHookSyncFixture {
    <#
    .SYNOPSIS
        Builds an upstream + consumer pair where the consumer activated the
        upstream guard hook (core.hooksPath -> .githooks) BEFORE its first
        sync -- which is exactly what CLAUDE.md -> "Before ANY Commit" tells
        consumers to do (issue #567).
    .DESCRIPTION
        The consumer has one seed commit, sits on main in bootstrap state (no
        .sdlc-ai-sync.json, no prior sync commit) and has NO .githooks
        directory of its own: the guard hook arrives with the sync, into the
        directory core.hooksPath already points at.

        -WithOrigin adds a local bare origin (with main pushed) so the
        auto-worktree path has somewhere to push. -HooksPath aims
        core.hooksPath somewhere other than the upstream-managed .githooks/.
        -NoHooksPath leaves hooks unconfigured, so the synced hook file is
        inert.
    .OUTPUTS
        @{ Upstream; Consumer; Origin }
    #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [switch]$WithOrigin,
        [switch]$NoHooksPath,
        [string]$HooksPath = '.githooks',
        [string]$Branch = 'main'
    )

    $sourceHook = Join-Path $PSScriptRoot '.githooks/pre-commit'
    Test-Path -LiteralPath $sourceHook | Should -BeTrue -Because 'the upstream pre-commit hook must be shipped'

    $upstream = Join-Path $Root 'upstream'
    $consumer = Join-Path $Root 'consumer'
    New-Item -ItemType Directory -Path $upstream, $consumer -Force | Out-Null

    Push-Location $upstream
    try {
        git init -q -b main
        git config user.email u@u.u
        git config user.name u
        'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
        New-Item -ItemType Directory -Path .githooks -Force | Out-Null
        Copy-Item -LiteralPath $sourceHook -Destination .githooks/pre-commit
        git add -A | Out-Null
        git commit -q -m anchor
        'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
        git add -A | Out-Null
        git commit -q -m 'upstream change'
    } finally { Pop-Location }

    $origin = $null
    Push-Location $consumer
    try {
        git init -q -b $Branch
        git config user.email c@c.c
        git config user.name c
        'seed' | Out-File -Encoding utf8 seed.txt -NoNewline
        git add -A | Out-Null
        git commit -q -m seed
        if (-not $NoHooksPath) { git config core.hooksPath $HooksPath }
        git remote add sdlc.ai $upstream
        git fetch sdlc.ai --quiet 2>$null | Out-Null
        if ($WithOrigin) {
            $origin = Join-Path $Root 'origin.git'
            git init --bare -q -b $Branch $origin
            git remote add origin $origin
            git push -q origin $Branch
        }
    } finally { Pop-Location }

    return @{ Upstream = $upstream; Consumer = $consumer; Origin = $origin }
}

Describe 'Test-IsSdlcGuardHook' {

    It 'recognizes the hook this repository ships' {
        $content = Get-Content -LiteralPath (Join-Path $PSScriptRoot '.githooks/pre-commit') -Raw
        Test-IsSdlcGuardHook -Content $content | Should -BeTrue
    }

    It 'does not claim an unrelated consumer hook' {
        Test-IsSdlcGuardHook -Content "#!/bin/sh`nnpx lint-staged`n" | Should -BeFalse
    }

    It 'returns false for empty or missing content' {
        Test-IsSdlcGuardHook -Content '' | Should -BeFalse
        Test-IsSdlcGuardHook -Content $null | Should -BeFalse
    }
}

Describe 'Resolve-GitHooksDirectory / Test-SdlcGuardHookWouldRefuse (issue #567)' {

    BeforeEach {
        $script:hookDirRoot = Join-Path $TestDrive ("hookdir-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:hookDirRoot -Force | Out-Null
    }

    It 'resolves the default hooks directory when core.hooksPath is unset' {
        $repo = New-GuardHookSyncFixture -Root $script:hookDirRoot -NoHooksPath

        $resolved = Resolve-GitHooksDirectory -RepoRoot $repo.Consumer

        Test-SamePath -Left $resolved -Right (Join-Path $repo.Consumer '.git/hooks') | Should -BeTrue
    }

    It 'resolves the default hooks directory to the COMMON git dir inside a linked worktree' {
        # Hooks are not per-worktree: a commit made inside a linked worktree runs
        # <git-common-dir>/hooks and ignores <git-dir>/hooks entirely. Asking
        # --git-dir here would name a directory git never reads (review finding
        # on #567), and the repo-root case cannot catch it because the two flags
        # answer identically there.
        $repo = New-GuardHookSyncFixture -Root $script:hookDirRoot -NoHooksPath
        $wt = Join-Path $script:hookDirRoot 'default-hooks-wt'
        git -C $repo.Consumer worktree add -q -b feat/default-hooks $wt main 2>&1 | Out-Null
        Test-Path -LiteralPath (Join-Path $wt '.git') | Should -BeTrue -Because 'the worktree under test must exist'

        $resolved = Resolve-GitHooksDirectory -RepoRoot $wt

        Test-SamePath -Left $resolved -Right (Join-Path $repo.Consumer '.git/hooks') | Should -BeTrue
        Test-SamePath -Left $resolved -Right (Join-Path $repo.Consumer '.git/worktrees/default-hooks-wt/hooks') |
            Should -BeFalse -Because 'git never reads the per-worktree hooks directory'
    }

    It 'resolves a relative core.hooksPath against the repo root, not the process directory' {
        # The caller's working directory is deliberately somewhere else entirely:
        # git resolves a relative core.hooksPath against the top level of the
        # working tree, and so must this.
        $repo = New-GuardHookSyncFixture -Root $script:hookDirRoot
        Push-Location $TestDrive
        try { $resolved = Resolve-GitHooksDirectory -RepoRoot $repo.Consumer } finally { Pop-Location }

        Test-SamePath -Left $resolved -Right (Join-Path $repo.Consumer '.githooks') | Should -BeTrue
    }

    It 'honors an absolute core.hooksPath pointing outside the repository' {
        $outside = Join-Path $script:hookDirRoot 'elsewhere-hooks'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        $repo = New-GuardHookSyncFixture -Root $script:hookDirRoot -HooksPath $outside

        $resolved = Resolve-GitHooksDirectory -RepoRoot $repo.Consumer

        Test-SamePath -Left $resolved -Right $outside | Should -BeTrue
    }

    It 'reports a refusal in the repo root, and none inside a worktree on a feature branch' {
        # The root/worktree answer is the one the whole reroute hangs on, and it
        # is also what a version-dependent `git rev-parse` flag would silently
        # get wrong on an older git (review finding on #567), so assert both
        # sides of it directly rather than only through a full sync.
        $repo = New-GuardHookSyncFixture -Root $script:hookDirRoot -WithOrigin

        $atRoot = Test-SdlcGuardHookWouldRefuse -RepoRoot $repo.Consumer -ProtectedBranch 'main'
        $atRoot.Refuses | Should -BeTrue
        $atRoot.Reason | Should -Match 'repository root'

        $wt = Join-Path $script:hookDirRoot 'feature-wt'
        git -C $repo.Consumer worktree add -q -b feat/guard-check $wt main 2>&1 | Out-Null
        # The guard hook has to be present in the worktree for the resolved
        # core.hooksPath to find it; the sync delivers it, so plant it here.
        New-Item -ItemType Directory -Path (Join-Path $wt '.githooks') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '.githooks/pre-commit') `
            -Destination (Join-Path $wt '.githooks/pre-commit')

        $inWorktree = Test-SdlcGuardHookWouldRefuse -RepoRoot $wt -ProtectedBranch 'main'

        $inWorktree.Refuses | Should -BeFalse -Because 'a feature branch inside a worktree is exactly what the hook accepts'
    }

    It 'reports a refusal on main inside a worktree, even when the protected branch is named something else' {
        # The shipped hook's second check is a literal `== "main"`, so main is
        # refused whatever this run was pointed at (review finding on #567).
        $repo = New-GuardHookSyncFixture -Root $script:hookDirRoot -WithOrigin
        $wt = Join-Path $script:hookDirRoot 'main-wt'
        # main cannot be checked out twice, so park the root checkout elsewhere
        # before handing main to the worktree.
        git -C $repo.Consumer checkout -q -b parking 2>&1 | Out-Null
        git -C $repo.Consumer worktree add -q $wt main 2>&1 | Out-Null
        Test-Path -LiteralPath (Join-Path $wt '.git') | Should -BeTrue -Because 'the worktree under test must exist'
        New-Item -ItemType Directory -Path (Join-Path $wt '.githooks') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '.githooks/pre-commit') `
            -Destination (Join-Path $wt '.githooks/pre-commit')

        $result = Test-SdlcGuardHookWouldRefuse -RepoRoot $wt -ProtectedBranch 'release'

        $result.Refuses | Should -BeTrue
        $result.Reason | Should -Match "commit on 'main'"
    }

    It 'does not predict a refusal for a differently-cased branch name' {
        # The hook compares in bash, which is case-sensitive, so a branch named
        # 'Main' is not refused by it. Predicting that it is would reroute for
        # nothing (review finding on #567).
        # The repo's only branch is MAIN -- a case-insensitive filesystem cannot
        # hold both 'main' and 'MAIN' as loose refs, so this is the only shape the
        # scenario has on Windows.
        $repo = New-GuardHookSyncFixture -Root $script:hookDirRoot -WithOrigin -Branch 'MAIN'
        $wt = Join-Path $script:hookDirRoot 'cased-wt'
        git -C $repo.Consumer checkout -q -b parking 2>&1 | Out-Null
        git -C $repo.Consumer worktree add -q $wt MAIN 2>&1 | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $wt '.githooks') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '.githooks/pre-commit') `
            -Destination (Join-Path $wt '.githooks/pre-commit')
        (git -C $wt rev-parse --abbrev-ref HEAD).Trim() | Should -Be 'MAIN' -Because 'the fixture must actually sit on the differently-cased branch'

        (Test-SdlcGuardHookWouldRefuse -RepoRoot $wt -ProtectedBranch 'main').Refuses | Should -BeFalse
    }

    It 'reports no refusal when core.hooksPath is unset, even in the repo root on main' {
        $repo = New-GuardHookSyncFixture -Root $script:hookDirRoot -NoHooksPath

        (Test-SdlcGuardHookWouldRefuse -RepoRoot $repo.Consumer -ProtectedBranch 'main').Refuses |
            Should -BeFalse
    }
}

Describe 'Resolve-GitRevParsePath (issue #567)' {

    BeforeEach {
        $script:revParseRoot = Join-Path $TestDrive ("revparse-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:revParseRoot -Force | Out-Null
    }

    It 'returns the same absolute path for --git-dir and --git-common-dir in the repo root' {
        $repo = New-GuardHookSyncFixture -Root $script:revParseRoot -NoHooksPath

        $gitDir = Resolve-GitRevParsePath -RepoRoot $repo.Consumer -Flag '--git-dir'
        $commonDir = Resolve-GitRevParsePath -RepoRoot $repo.Consumer -Flag '--git-common-dir'

        [System.IO.Path]::IsPathRooted($gitDir) | Should -BeTrue -Because 'a relative answer must be resolved before it is compared'
        Test-SamePath -Left $gitDir -Right $commonDir | Should -BeTrue
    }

    It 'returns different paths for the two flags inside a linked worktree' {
        $repo = New-GuardHookSyncFixture -Root $script:revParseRoot -NoHooksPath
        $wt = Join-Path $script:revParseRoot 'linked-wt'
        git -C $repo.Consumer worktree add -q -b feat/revparse $wt main 2>&1 | Out-Null

        $gitDir = Resolve-GitRevParsePath -RepoRoot $wt -Flag '--git-dir'
        $commonDir = Resolve-GitRevParsePath -RepoRoot $wt -Flag '--git-common-dir'

        Test-SamePath -Left $gitDir -Right $commonDir | Should -BeFalse -Because 'that difference IS how a worktree is told apart from the repo root'
    }

    It 'returns $null outside a git repository' {
        $plain = Join-Path $script:revParseRoot 'not-a-repo'
        New-Item -ItemType Directory -Path $plain -Force | Out-Null

        Resolve-GitRevParsePath -RepoRoot $plain -Flag '--git-dir' | Should -BeNullOrEmpty
    }

    It 'refuses a flag outside the two it is allowed to ask for' {
        # The ValidateSet is the guard against reintroducing a version-dependent
        # flag whose unknown-option output git echoes back as a path.
        { Resolve-GitRevParsePath -RepoRoot $script:revParseRoot -Flag '--path-format=absolute' } |
            Should -Throw
    }
}

Describe 'Test-SamePath' {

    It 'ignores a trailing separator' {
        Test-SamePath -Left 'C:\a\b' -Right 'C:\a\b\' | Should -BeTrue
    }

    It 'normalizes a relative segment' {
        Test-SamePath -Left 'C:\a\b\..\b' -Right 'C:\a\b' | Should -BeTrue
    }

    It 'distinguishes different paths' {
        Test-SamePath -Left 'C:\a\b' -Right 'C:\a\c' | Should -BeFalse
    }

    It 'returns false when either side is empty' {
        Test-SamePath -Left '' -Right 'C:\a' | Should -BeFalse
        Test-SamePath -Left 'C:\a' -Right $null | Should -BeFalse
    }

    It 'compares case-insensitively on Windows' -Skip:(-not $IsWindows) {
        Test-SamePath -Left 'C:\A\B' -Right 'c:\a\b' | Should -BeTrue
    }
}

Describe 'Issue #567: the sync must not install the guard hook and then trip over it' {

    BeforeEach {
        $script:g567Root = Join-Path $TestDrive ("g567-" + [guid]::NewGuid().ToString('N'))
    }

    It 'routes a bootstrap sync to the sync branch when the guard hook is already activated' {
        # The reported failure: core.hooksPath was set before the first sync, the
        # sync wrote .githooks/pre-commit into it, and the guard hook then refused
        # the sync own commit on main from the repo root (rc=4, nothing committed).
        $fx = New-GuardHookSyncFixture -Root $script:g567Root -WithOrigin

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR

        $rc | Should -Be 0
        Push-Location $fx.Consumer
        try {
            (git rev-parse --abbrev-ref HEAD).Trim() | Should -Be 'main'
            (git log -1 --pretty=%s main).Trim() | Should -Be 'seed' -Because 'main must not carry the sync commit'
        } finally { Pop-Location }
        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        Test-Path -LiteralPath $wt | Should -BeTrue
        Push-Location $wt
        try {
            (git log -1 --pretty=%s).Trim() | Should -Match '^chore: sync IntelliSDLC\.ai to'
            (Get-Content (Join-Path $wt 'CLAUDE.md') -Raw) | Should -Be 'b'
            Test-Path -LiteralPath (Join-Path $wt '.githooks/pre-commit') | Should -BeTrue
        } finally { Pop-Location }
    }

    It 'routes to the sync branch from a feature branch too, because the guard refuses any root commit' {
        # Test-CommitContextAllowed only looks at the branch, but the guard hook
        # first check refuses a commit from the repo root on ANY branch.
        $fx = New-GuardHookSyncFixture -Root $script:g567Root -WithOrigin
        Push-Location $fx.Consumer
        try { git checkout -q -b feat/already-working } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR

        $rc | Should -Be 0
        Push-Location $fx.Consumer
        try {
            (git log -1 --pretty=%s 'feat/already-working').Trim() | Should -Be 'seed'
        } finally { Pop-Location }
        Push-Location (Join-Path $fx.Consumer '.worktrees/sdlc-sync')
        try { (git log -1 --pretty=%s).Trim() | Should -Match '^chore: sync IntelliSDLC\.ai to' } finally { Pop-Location }
    }

    It 'aborts before applying any ops when the guard hook is active and no worktree sync is possible' {
        # No origin -> the auto-worktree path cannot deliver (the push fails and the
        # commit is stranded on a local scratch branch), so commit-on-main is the
        # only route -- and the guard hook refuses it. Say so before touching the tree.
        $fx = New-GuardHookSyncFixture -Root $script:g567Root

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch

        $rc | Should -Be 3
        Test-Path -LiteralPath (Join-Path $fx.Consumer 'CLAUDE.md') | Should -BeFalse -Because 'no op may be applied once the commit is known to be refused'
        Test-Path -LiteralPath (Join-Path $fx.Consumer '.sdlc-ai-sync.json') | Should -BeFalse
        Push-Location $fx.Consumer
        try { (git status --porcelain | Out-String).Trim() | Should -BeNullOrEmpty } finally { Pop-Location }
    }

    It 'aborts the same way when -CommitOnMain is explicit, instead of failing at the commit' {
        $fx = New-GuardHookSyncFixture -Root $script:g567Root -WithOrigin

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -CommitOnMain

        $rc | Should -Be 3
        Test-Path -LiteralPath (Join-Path $fx.Consumer 'CLAUDE.md') | Should -BeFalse
    }

    It 'still commits on main when the synced hook is inert (core.hooksPath unset)' {
        # The hook file lands in .githooks/ on every sync. Without core.hooksPath
        # git never runs it, so nothing is refused and first-time onboarding must
        # keep landing the files in the consumer own checkout.
        $fx = New-GuardHookSyncFixture -Root $script:g567Root -NoHooksPath

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch

        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'b'
        Push-Location $fx.Consumer
        try { (git log -1 --pretty=%s).Trim() | Should -Match '^chore: sync IntelliSDLC\.ai to' } finally { Pop-Location }
    }

    It 'does not divert on an unrelated consumer pre-commit hook' {
        # A husky / lint-staged hook is not the guard hook: it says nothing about
        # worktrees, so the sync has no reason to change route for it.
        $fx = New-GuardHookSyncFixture -Root $script:g567Root -HooksPath '.myhooks'
        $hookDir = Join-Path $fx.Consumer '.myhooks'
        New-Item -ItemType Directory -Path $hookDir -Force | Out-Null
        "#!/bin/sh`nexit 0`n" | Out-File -Encoding ascii -LiteralPath (Join-Path $hookDir 'pre-commit') -NoNewline

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch

        $rc | Should -Be 0
        (Get-Content (Join-Path $fx.Consumer 'CLAUDE.md') -Raw) | Should -Be 'b'
    }

    It 'leaves no .sdlc-ai-sync.json behind when the sync commit never lands' {
        # "Resolve the policy violation and rerun" must mean the rerun is classified
        # the way the failed run was. A state file left behind by a failed run makes
        # the next run read the repo as already-synced and take a different path.
        $fx = New-GuardHookSyncFixture -Root $script:g567Root -HooksPath '.myhooks'
        $hookDir = Join-Path $fx.Consumer '.myhooks'
        New-Item -ItemType Directory -Path $hookDir -Force | Out-Null
        "#!/bin/sh`nexit 1`n" | Out-File -Encoding ascii -LiteralPath (Join-Path $hookDir 'pre-commit') -NoNewline

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch

        $rc | Should -Be 4 -Because 'the consumer hook rejected the commit'
        Test-Path -LiteralPath (Join-Path $fx.Consumer '.sdlc-ai-sync.json') | Should -BeFalse
        Test-IsBootstrapSync -RepoRoot $fx.Consumer | Should -BeTrue -Because 'the rerun must be classified exactly as the run that failed'
    }
}

Describe 'Resolve-SyncAnchor -Bootstrap regression' {

    It 'returns bootstrap anchor even when state file is present (regression for upstream #102)' {
        $root = Join-Path $TestDrive ("anchor-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Push-Location $root
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            'x' | Out-File -Encoding utf8 README.md -NoNewline
            git add -A | Out-Null
            git commit -q -m seed
        } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $root -Remote 'sdlc.ai' -Ref 'main' -Commit 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef'

        $anchor = Resolve-SyncAnchor -RepoRoot $root -Bootstrap
        $anchor.Source | Should -Be 'bootstrap'
        $anchor.Sha | Should -Be ''
    }
}

Describe 'Resolve-SyncAnchor auto-detect (issue #136)' {

    It 'auto-bootstraps silently when no state, no sync commit, and no managed files exist' {
        $root = Join-Path $TestDrive ("auto-empty-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Push-Location $root
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            'hello' | Out-File -Encoding utf8 README.md -NoNewline
            git add -A | Out-Null
            git commit -q -m initial
        } finally { Pop-Location }

        $anchor = Resolve-SyncAnchor -RepoRoot $root
        $anchor | Should -Not -BeNullOrEmpty
        $anchor.Source | Should -Be 'auto-bootstrap'
        $anchor.Sha | Should -Be ''
    }

    It 'auto-bootstraps when only consumer-owned files (e.g. README, .gitignore) are present' {
        $root = Join-Path $TestDrive ("auto-consumer-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Push-Location $root
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            'project' | Out-File -Encoding utf8 README.md -NoNewline
            'node_modules/' | Out-File -Encoding utf8 .gitignore -NoNewline
            git add -A | Out-Null
            git commit -q -m initial
        } finally { Pop-Location }

        $anchor = Resolve-SyncAnchor -RepoRoot $root
        $anchor.Source | Should -Be 'auto-bootstrap'
    }

    It 'returns null (not auto-bootstrap) when managed files are present and user declines prompt' {
        $root = Join-Path $TestDrive ("auto-managed-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Push-Location $root
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            New-Item -ItemType Directory -Path '.github' -Force | Out-Null
            'managed' | Out-File -Encoding utf8 'CLAUDE.md' -NoNewline
            'instr' | Out-File -Encoding utf8 '.github/copilot-instructions.md' -NoNewline
            git add -A | Out-Null
            git commit -q -m seed
        } finally { Pop-Location }

        # Without -NoPrompt and with managed files present the operator is
        # prompted -- mock the prompt to simulate a decline (issue #114
        # replaced the Read-Host call with Confirm-SyncBootstrap).
        Mock -CommandName Confirm-SyncBootstrap -MockWith { $false }

        $anchor = Resolve-SyncAnchor -RepoRoot $root
        $anchor | Should -BeNullOrEmpty
    }

    It 'auto-bootstraps when only the bootstrap script (Pull-SDLC.ai.ps1) is present (issue #152 regression)' {
        # Reproduces the user-reported bug from issue #152: a brand-new
        # directory containing only the just-downloaded bootstrap script
        # used to fall through to the protective overwrite prompt because
        # Pull-SDLC.ai.ps1 itself was a managed path. With MetaScriptPaths
        # excluded from Test-NoManagedFilesPresent the silent auto-bootstrap
        # path fires as expected.
        $root = Join-Path $TestDrive ("auto-bootstrap-script-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Push-Location $root
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            '# stub bootstrap script' | Out-File -Encoding utf8 'Pull-SDLC.ai.ps1' -NoNewline
            git add -A | Out-Null
            git commit -q -m initial
        } finally { Pop-Location }

        $anchor = Resolve-SyncAnchor -RepoRoot $root
        $anchor.Source | Should -Be 'auto-bootstrap'
    }

    It 'falls through to -NoPrompt bootstrap when managed files exist' {
        $root = Join-Path $TestDrive ("auto-managed-noprompt-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Push-Location $root
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            'managed' | Out-File -Encoding utf8 'CLAUDE.md' -NoNewline
            git add -A | Out-Null
            git commit -q -m seed
        } finally { Pop-Location }

        $anchor = Resolve-SyncAnchor -RepoRoot $root -NoPrompt
        $anchor.Source | Should -Be 'bootstrap'
    }
}

Describe 'Test-NoManagedFilesPresent (issue #136)' {

    It 'returns $true for an empty directory' {
        $root = Join-Path $TestDrive ("nm-empty-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        Test-NoManagedFilesPresent -RepoRoot $root | Should -BeTrue
    }

    It 'returns $true when only consumer-owned files exist' {
        $root = Join-Path $TestDrive ("nm-consumer-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        'x' | Out-File -Encoding utf8 (Join-Path $root 'README.md') -NoNewline
        'y' | Out-File -Encoding utf8 (Join-Path $root 'CLAUDE.project.md') -NoNewline
        Test-NoManagedFilesPresent -RepoRoot $root | Should -BeTrue
    }

    It 'returns $false when CLAUDE.md is present' {
        $root = Join-Path $TestDrive ("nm-claude-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        'x' | Out-File -Encoding utf8 (Join-Path $root 'CLAUDE.md') -NoNewline
        Test-NoManagedFilesPresent -RepoRoot $root | Should -BeFalse
    }

    It 'returns $false when .github/agents/ contains files' {
        $root = Join-Path $TestDrive ("nm-agents-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $root '.github/agents') -Force | Out-Null
        'agent' | Out-File -Encoding utf8 (Join-Path $root '.github/agents/x.agent.md') -NoNewline
        Test-NoManagedFilesPresent -RepoRoot $root | Should -BeFalse
    }

    It 'returns $true when only the bootstrap script (Pull-SDLC.ai.ps1) is present (issue #152)' {
        $root = Join-Path $TestDrive ("nm-bootstrap-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        '# stub' | Out-File -Encoding utf8 (Join-Path $root 'Pull-SDLC.ai.ps1') -NoNewline
        Test-NoManagedFilesPresent -RepoRoot $root | Should -BeTrue
    }

    It 'returns $true when only meta-scripts (Pull-SDLC.ai + Cleanup-Worktree + Consolidate-Specs) are present (issue #152)' {
        $root = Join-Path $TestDrive ("nm-meta-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        foreach ($f in 'Pull-SDLC.ai.ps1','Pull-SDLC.ai.Tests.ps1','Cleanup-Worktree.ps1','Consolidate-Specs.ps1','Consolidate-Specs.Tests.ps1') {
            '# stub' | Out-File -Encoding utf8 (Join-Path $root $f) -NoNewline
        }
        Test-NoManagedFilesPresent -RepoRoot $root | Should -BeTrue
    }

    It 'still returns $false when a meta-script AND CLAUDE.md are present (prompt must still fire to protect hand-authored content)' {
        $root = Join-Path $TestDrive ("nm-meta-plus-claude-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        '# stub' | Out-File -Encoding utf8 (Join-Path $root 'Pull-SDLC.ai.ps1') -NoNewline
        'hand-authored' | Out-File -Encoding utf8 (Join-Path $root 'CLAUDE.md') -NoNewline
        Test-NoManagedFilesPresent -RepoRoot $root | Should -BeFalse
    }
}

Describe 'Invoke-PullSDLC auto-worktree mode' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("auto-" + [guid]::NewGuid().ToString('N'))
    }

    It 'on main without -NoAutoWorktree, creates .worktrees/sdlc-sync, syncs, and pushes -NoAutoPR' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        # Add a fake origin pointing back to a bare clone so push has a target.
        $origin = Join-Path $fx.Consumer.._origin.git
        $origin = Join-Path (Split-Path $fx.Consumer -Parent) 'origin.git'
        git -C $fx.Consumer remote remove origin 2>$null | Out-Null
        git init --bare -q -b main $origin
        git -C $fx.Consumer remote add origin $origin
        # Push main so origin/main exists.
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git push -q origin main
        } finally { Pop-Location }

        # Invoke from main (we *are* on main after checkout above).
        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR -CommitOnMain:$false
        $rc | Should -Be 0

        # Worktree should exist at .worktrees/sdlc-sync.
        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        Test-Path $wt | Should -BeTrue
        # Worktree HEAD has the sync commit; main untouched.
        Push-Location $fx.Consumer
        try {
            (git rev-parse --abbrev-ref HEAD).Trim() | Should -Be 'main'
            (git log -1 --pretty=%s main).Trim() | Should -Be 'seed'
            # Pushed branch exists on origin.
            (git ls-remote --heads origin chore/sdlc-sync) | Should -Not -BeNullOrEmpty
        } finally { Pop-Location }
        Push-Location $wt
        try {
            (git rev-parse --abbrev-ref HEAD).Trim() | Should -Be 'chore/sdlc-sync'
            (git log -1 --pretty=%s).Trim() | Should -Match '^chore: sync IntelliSDLC\.ai to'
            (Get-Content (Join-Path $wt 'CLAUDE.md') -Raw) | Should -Be 'b'
        } finally { Pop-Location }
    }

    It 'auto-recovers when existing worktree has uncommitted changes' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        $origin = Join-Path (Split-Path $fx.Consumer -Parent) 'origin.git'
        git init --bare -q -b main $origin
        git -C $fx.Consumer remote remove origin 2>$null | Out-Null
        git -C $fx.Consumer remote add origin $origin
        # Pre-create a dirty worktree mimicking a prior interrupted run:
        # an untracked stray file AND a modified tracked file.
        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git push -q origin main
            git worktree add $wt chore/sdlc-sync | Out-Null
        } finally { Pop-Location }
        'leftover from interrupted run' | Out-File -Encoding utf8 (Join-Path $wt 'STRAY.md') -NoNewline
        'half-edited' | Out-File -Encoding utf8 (Join-Path $wt 'CLAUDE.md') -NoNewline

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR -CommitOnMain:$false
        $rc | Should -Be 0
        # Stray untracked file scrubbed, tracked file reset to the sync commit's content.
        Test-Path (Join-Path $wt 'STRAY.md') | Should -BeFalse
        (Get-Content (Join-Path $wt 'CLAUDE.md') -Raw) | Should -Be 'b'
    }

    It 'auto-recovers when existing worktree has stale unpushed commits' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        $origin = Join-Path (Split-Path $fx.Consumer -Parent) 'origin.git'
        git init --bare -q -b main $origin
        git -C $fx.Consumer remote remove origin 2>$null | Out-Null
        git -C $fx.Consumer remote add origin $origin
        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git push -q origin main
            git worktree add $wt chore/sdlc-sync | Out-Null
        } finally { Pop-Location }
        # Drop a stale commit into the worktree branch (the kind that a prior
        # incomplete sync run would have left behind, never pushed).
        Push-Location $wt
        try {
            'stale' | Out-File -Encoding utf8 STALE.md -NoNewline
            git add STALE.md | Out-Null
            git -c user.email=test@example.com -c user.name=Test commit -q -m 'stale commit from prior run'
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR -CommitOnMain:$false
        $rc | Should -Be 0
        # Stale commit's file is gone; the worktree was reset before the sync ran.
        Test-Path (Join-Path $wt 'STALE.md') | Should -BeFalse
        (Get-Content (Join-Path $wt 'CLAUDE.md') -Raw) | Should -Be 'b'
    }

    It 'reuses existing clean worktree' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        $origin = Join-Path (Split-Path $fx.Consumer -Parent) 'origin.git'
        git init --bare -q -b main $origin
        git -C $fx.Consumer remote remove origin 2>$null | Out-Null
        git -C $fx.Consumer remote add origin $origin
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git push -q origin main
            $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
            git worktree add $wt chore/sdlc-sync | Out-Null
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR -CommitOnMain:$false
        $rc | Should -Be 0
        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        (Get-Content (Join-Path $wt 'CLAUDE.md') -Raw) | Should -Be 'b'
    }

    It 'recovers from a stale worktree marker pointing to a foreign / deleted gitdir (issue #180)' {
        # Reproduces the real PSBitWarden symptom: a leftover .worktrees/sdlc-sync/
        # directory whose .git file says `gitdir: <some other repo>` (or a
        # deleted path). The reuse check that only inspects the marker's
        # existence is fooled, then every git command inside the directory
        # fails with "fatal: not a git repository: (NULL)" and the auto-
        # worktree flow blows up. The fix discards the stale directory and
        # creates a fresh worktree.
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        $origin = Join-Path (Split-Path $fx.Consumer -Parent) 'origin.git'
        git init --bare -q -b main $origin
        git -C $fx.Consumer remote remove origin 2>$null | Out-Null
        git -C $fx.Consumer remote add origin $origin
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git push -q origin main
        } finally { Pop-Location }
        # Manually fabricate a stale worktree directory: a directory with a
        # .git FILE whose gitdir points somewhere this repo knows nothing about.
        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        New-Item -ItemType Directory -Path $wt -Force | Out-Null
        $foreignGitDir = Join-Path (Split-Path $fx.Consumer -Parent) 'foreign-repo/.git/worktrees/sdlc-sync'
        Set-Content -LiteralPath (Join-Path $wt '.git') -Value ("gitdir: $foreignGitDir") -NoNewline
        'leftover from a different repo' | Out-File -Encoding utf8 (Join-Path $wt 'STRAY.md') -NoNewline

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR -CommitOnMain:$false
        $rc | Should -Be 0
        # The worktree must now belong to this repo and carry the synced content.
        Test-Path (Join-Path $wt '.git') | Should -BeTrue
        Push-Location $wt
        try {
            $wtCommonDir = (git rev-parse --git-common-dir).Trim()
            $wtAbs = (Resolve-Path -LiteralPath $wtCommonDir).Path
        } finally { Pop-Location }
        Push-Location $fx.Consumer
        try {
            $thisCommonDir = (git rev-parse --git-common-dir).Trim()
            $thisAbs = (Resolve-Path -LiteralPath $thisCommonDir).Path
        } finally { Pop-Location }
        $wtAbs | Should -Be $thisAbs
        # Stray content from the old foreign tree is gone; sync produced new content.
        Test-Path (Join-Path $wt 'STRAY.md') | Should -BeFalse
        (Get-Content (Join-Path $wt 'CLAUDE.md') -Raw) | Should -Be 'b'
    }

    It 'auto-recovers a divergent push to chore/sdlc-sync via force-with-lease retry' {
        # Reproduces the real-world divergent-scratch-branch case: a previous
        # successful run pushed commit X to origin/chore/sdlc-sync. The
        # current run resets the worktree to ProtectedBranch and replays the
        # sync, producing a new commit Y whose history does not include X.
        # The straight push is rejected non-fast-forward. Because the local
        # remote-tracking ref still matches origin (we never fetched origin
        # in between), --force-with-lease succeeds and the second run should
        # return 0 (not the warning path).
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        $origin = Join-Path (Split-Path $fx.Consumer -Parent) 'origin.git'
        git init --bare -q -b main $origin
        git -C $fx.Consumer remote remove origin 2>$null | Out-Null
        git -C $fx.Consumer remote add origin $origin
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git push -q origin main
        } finally { Pop-Location }

        # First run: seeds origin/chore/sdlc-sync with commit X.
        $rc1 = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR -CommitOnMain:$false
        $rc1 | Should -Be 0
        $shaAfterRun1 = (& git -c safe.bareRepository=all -C $origin rev-parse 'chore/sdlc-sync').Trim()
        $shaAfterRun1 | Should -Not -BeNullOrEmpty

        # Wait a moment so the second commit gets a distinct timestamp/SHA.
        Start-Sleep -Seconds 1

        # Second run: worktree resets to main, replays sync, produces commit
        # Y. Y's parent is ProtectedBranch HEAD, NOT X. Straight push is
        # non-fast-forward; auto-recovery must retry with force-with-lease.
        $rc2 = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoPR -CommitOnMain:$false
        $rc2 | Should -Be 0

        $shaAfterRun2 = (& git -c safe.bareRepository=all -C $origin rev-parse 'chore/sdlc-sync').Trim()
        # Force-push moved origin/chore/sdlc-sync to a new SHA that is NOT a
        # descendant of run-1's SHA (different parents -> not fast-forward).
        $shaAfterRun2 | Should -Not -Be $shaAfterRun1
        # And it really isn't fast-forward: X is not an ancestor of Y.
        & git -c safe.bareRepository=all -C $origin merge-base --is-ancestor $shaAfterRun1 $shaAfterRun2 2>$null
        $LASTEXITCODE | Should -Not -Be 0
    }
}

# --- Tests for issue #106: self-refresh + clearer Planned ops wording ---

Describe 'Test-SelfRefreshRequired' {
    BeforeEach {
        Remove-Item Env:PULL_SDLC_NO_SELF_UPDATE -ErrorAction SilentlyContinue
        $script:fakeScript = Join-Path $TestDrive 'Pull-SDLC.ai.ps1'
        Set-Content -LiteralPath $script:fakeScript -Value '# fake'
    }

    It 'returns $false when -NoSelfUpdate is set' {
        Test-SelfRefreshRequired -ScriptPath $script:fakeScript -NoSelfUpdate | Should -BeFalse
    }

    It 'returns $false when PULL_SDLC_NO_SELF_UPDATE env var is set' {
        $env:PULL_SDLC_NO_SELF_UPDATE = '1'
        try {
            Test-SelfRefreshRequired -ScriptPath $script:fakeScript | Should -BeFalse
        } finally {
            Remove-Item Env:PULL_SDLC_NO_SELF_UPDATE -ErrorAction SilentlyContinue
        }
    }

    It 'returns $false when ScriptPath is empty' {
        Test-SelfRefreshRequired -ScriptPath '' | Should -BeFalse
    }

    It 'returns $false when ScriptPath leaf is not Pull-SDLC.ai.ps1' {
        $other = Join-Path $TestDrive 'Some-Other.ps1'
        Set-Content -LiteralPath $other -Value '# other'
        Test-SelfRefreshRequired -ScriptPath $other | Should -BeFalse
    }

    It 'returns $false when running from inside .worktrees/sdlc-sync' {
        $wtPath = Join-Path $TestDrive '.worktrees/sdlc-sync/Pull-SDLC.ai.ps1'
        New-Item -ItemType Directory -Path (Split-Path $wtPath) -Force | Out-Null
        Set-Content -LiteralPath $wtPath -Value '# wt'
        Test-SelfRefreshRequired -ScriptPath $wtPath | Should -BeFalse
    }

    It 'returns $true for a normal script path with no opt-out' {
        Test-SelfRefreshRequired -ScriptPath $script:fakeScript | Should -BeTrue
    }

    It 'returns $false when the script lives in the upstream IntelliSDLC.ai repo' {
        # Initialize a git repo at the script's dir with an upstream-looking origin.
        $repoDir = Join-Path $TestDrive 'upstream-check'
        New-Item -ItemType Directory -Path $repoDir -Force | Out-Null
        $script = Join-Path $repoDir 'Pull-SDLC.ai.ps1'
        Set-Content -LiteralPath $script -Value '# upstream'
        Push-Location $repoDir
        try {
            git init -q
            git remote add origin 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git'
        } finally { Pop-Location }
        Test-SelfRefreshRequired -ScriptPath $script | Should -BeFalse
    }

    It 'returns $false when the on-disk script has uncommitted local edits (issue #202)' {
        # A consumer repo whose committed Pull-SDLC.ai.ps1 is then locally edited.
        $repoDir = Join-Path $TestDrive 'dirty-consumer'
        New-Item -ItemType Directory -Path $repoDir -Force | Out-Null
        $script = Join-Path $repoDir 'Pull-SDLC.ai.ps1'
        Push-Location $repoDir
        try {
            git init -q
            git config user.email c@c.c; git config user.name c
            git remote add origin 'https://github.com/SomeOrg/SomeConsumer.git'
            'committed body' | Out-File -Encoding utf8 $script -NoNewline
            git add Pull-SDLC.ai.ps1; git commit -q -m 'add script'
            # Local edit, not committed.
            'LOCALLY EDITED body' | Out-File -Encoding utf8 $script -NoNewline
        } finally { Pop-Location }
        Test-SelfRefreshRequired -ScriptPath $script | Should -BeFalse
    }

    It 'returns $true when a tracked on-disk script is clean (no uncommitted edits) (issue #202)' {
        $repoDir = Join-Path $TestDrive 'clean-consumer'
        New-Item -ItemType Directory -Path $repoDir -Force | Out-Null
        $script = Join-Path $repoDir 'Pull-SDLC.ai.ps1'
        Push-Location $repoDir
        try {
            git init -q
            git config user.email c@c.c; git config user.name c
            git remote add origin 'https://github.com/SomeOrg/SomeConsumer.git'
            'committed body' | Out-File -Encoding utf8 $script -NoNewline
            git add Pull-SDLC.ai.ps1; git commit -q -m 'add script'
        } finally { Pop-Location }
        Test-SelfRefreshRequired -ScriptPath $script | Should -BeTrue
    }
}

Describe 'Test-ScriptHasUncommittedEdits (issue #202)' {
    BeforeEach {
        $script:edRepo = Join-Path $TestDrive ("ed-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:edRepo -Force | Out-Null
        $script:edScript = Join-Path $script:edRepo 'Pull-SDLC.ai.ps1'
    }

    It 'returns $true for a tracked file with uncommitted working-tree changes' {
        Push-Location $script:edRepo
        try {
            git init -q; git config user.email c@c.c; git config user.name c
            'v1' | Out-File -Encoding utf8 $script:edScript -NoNewline
            git add Pull-SDLC.ai.ps1; git commit -q -m 'v1'
            'v2 local edit' | Out-File -Encoding utf8 $script:edScript -NoNewline
        } finally { Pop-Location }
        Test-ScriptHasUncommittedEdits -ScriptPath $script:edScript | Should -BeTrue
    }

    It 'returns $false for a tracked file that matches HEAD' {
        Push-Location $script:edRepo
        try {
            git init -q; git config user.email c@c.c; git config user.name c
            'v1' | Out-File -Encoding utf8 $script:edScript -NoNewline
            git add Pull-SDLC.ai.ps1; git commit -q -m 'v1'
        } finally { Pop-Location }
        Test-ScriptHasUncommittedEdits -ScriptPath $script:edScript | Should -BeFalse
    }

    It 'returns $false for an untracked file (fresh bootstrap)' {
        Push-Location $script:edRepo
        try {
            git init -q; git config user.email c@c.c; git config user.name c
            'downloaded' | Out-File -Encoding utf8 $script:edScript -NoNewline
        } finally { Pop-Location }
        Test-ScriptHasUncommittedEdits -ScriptPath $script:edScript | Should -BeFalse
    }

    It 'returns $false when the file is not inside a git repository' {
        $loose = Join-Path $TestDrive ("loose-" + [guid]::NewGuid().ToString('N') + ".ps1")
        Set-Content -LiteralPath $loose -Value 'no-git' -NoNewline
        Test-ScriptHasUncommittedEdits -ScriptPath $loose | Should -BeFalse
    }

    It 'returns $false for an EOL-only difference (CRLF vs LF normalization)' {
        Push-Location $script:edRepo
        try {
            git init -q; git config user.email c@c.c; git config user.name c
            # Commit with LF.
            [System.IO.File]::WriteAllText($script:edScript, "line1`nline2")
            git add Pull-SDLC.ai.ps1; git commit -q -m 'lf'
            # Rewrite the working tree with CRLF, same content.
            [System.IO.File]::WriteAllText($script:edScript, "line1`r`nline2")
        } finally { Pop-Location }
        Test-ScriptHasUncommittedEdits -ScriptPath $script:edScript | Should -BeFalse
    }
}

Describe 'Invoke-SelfRefresh' {
    BeforeEach {
        $script:scriptPath = Join-Path $TestDrive 'Pull-SDLC.ai.ps1'
        Set-Content -LiteralPath $script:scriptPath -Value 'original-body' -NoNewline
    }

    It 'returns empty and leaves the file unchanged when remote hash matches local' {
        Mock -CommandName Invoke-WebRequest -MockWith {
            param($Uri, $OutFile, $TimeoutSec, $UseBasicParsing)
            Set-Content -LiteralPath $OutFile -Value 'original-body' -NoNewline
        }
        $result = Invoke-SelfRefresh -ScriptPath $script:scriptPath
        $result | Should -BeNullOrEmpty
        (Get-Content -LiteralPath $script:scriptPath -Raw) | Should -Be 'original-body'
    }

    It 'overwrites the on-disk script with upstream content and returns a backup of the original when remote hash differs (issue #200)' {
        Mock -CommandName Invoke-WebRequest -MockWith {
            param($Uri, $OutFile, $TimeoutSec, $UseBasicParsing)
            Set-Content -LiteralPath $OutFile -Value 'NEW-upstream-body' -NoNewline
        }
        $result = Invoke-SelfRefresh -ScriptPath $script:scriptPath
        $result | Should -Not -BeNullOrEmpty
        $result | Should -Match 'pull-sdlc-self-backup-.*\.ps1$'
        Test-Path -LiteralPath $result | Should -BeTrue
        # The on-disk script IS overwritten with the new upstream content (issue #200).
        (Get-Content -LiteralPath $script:scriptPath -Raw) | Should -Be 'NEW-upstream-body'
        # The returned backup file holds the ORIGINAL on-disk content.
        (Get-Content -LiteralPath $result -Raw) | Should -Be 'original-body'
        # Clean up the backup the function intentionally leaves behind for the caller.
        Remove-Item -LiteralPath $result -Force -ErrorAction SilentlyContinue
    }

    It 'returns empty and emits a warning when Invoke-WebRequest throws' {
        Mock -CommandName Invoke-WebRequest -MockWith { throw 'simulated network failure' }
        $warnings = @()
        $result = Invoke-SelfRefresh -ScriptPath $script:scriptPath -WarningVariable warnings -WarningAction SilentlyContinue
        $result | Should -BeNullOrEmpty
        (Get-Content -LiteralPath $script:scriptPath -Raw) | Should -Be 'original-body'
        ($warnings -join ' ') | Should -Match 'Self-update check skipped'
    }

    It 'deletes its temp file even when $WhatIfPreference is true (no-update path)' {
        # Clean any stragglers from prior runs so this assertion is hermetic.
        Get-ChildItem -Path ([System.IO.Path]::GetTempPath()) -Filter 'pull-sdlc-self-*.ps1' -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
        Mock -CommandName Invoke-WebRequest -MockWith {
            param($Uri, $OutFile, $TimeoutSec, $UseBasicParsing)
            # -WhatIf:$false so the mock itself doesn't get short-circuited by the
            # caller's $WhatIfPreference; we are simulating a real network write.
            Set-Content -LiteralPath $OutFile -Value 'original-body' -NoNewline -WhatIf:$false
        }
        $WhatIfPreference = $true
        try {
            $result = Invoke-SelfRefresh -ScriptPath $script:scriptPath
        }
        finally {
            $WhatIfPreference = $false
        }
        $result | Should -BeNullOrEmpty
        $leftover = Get-ChildItem -Path ([System.IO.Path]::GetTempPath()) -Filter 'pull-sdlc-self-*.ps1' -ErrorAction SilentlyContinue
        $leftover | Should -BeNullOrEmpty
    }

    It 'produces no "What if:" output when called with $WhatIfPreference = $true' {
        Mock -CommandName Invoke-WebRequest -MockWith {
            param($Uri, $OutFile, $TimeoutSec, $UseBasicParsing)
            Set-Content -LiteralPath $OutFile -Value 'original-body' -NoNewline -WhatIf:$false
        }
        $transcriptPath = Join-Path $TestDrive ("transcript-" + [guid]::NewGuid().ToString('N') + ".txt")
        $WhatIfPreference = $true
        try {
            Start-Transcript -LiteralPath $transcriptPath -Force -WhatIf:$false | Out-Null
            try {
                Invoke-SelfRefresh -ScriptPath $script:scriptPath | Out-Null
            }
            finally {
                Stop-Transcript -WhatIf:$false | Out-Null
            }
        }
        finally {
            $WhatIfPreference = $false
        }
        $captured = Get-Content -LiteralPath $transcriptPath -Raw
        $captured | Should -Not -Match 'What if:.*pull-sdlc-self-'
    }

    It 'cache-busts the fetch with a query parameter to defeat Fastly stale hits' {
        $script:capturedUri = $null
        Mock -CommandName Invoke-WebRequest -MockWith {
            param($Uri, $OutFile, $TimeoutSec, $UseBasicParsing, $Headers)
            $script:capturedUri = $Uri
            Set-Content -LiteralPath $OutFile -Value 'original-body' -NoNewline -WhatIf:$false
        }
        Invoke-SelfRefresh -ScriptPath $script:scriptPath | Out-Null
        $script:capturedUri | Should -Match '[?&]cb='
    }

    It 'emits a verbose line reporting up-to-date result with the SHA-256 short hash' {
        Mock -CommandName Invoke-WebRequest -MockWith {
            param($Uri, $OutFile, $TimeoutSec, $UseBasicParsing, $Headers)
            Set-Content -LiteralPath $OutFile -Value 'original-body' -NoNewline -WhatIf:$false
        }
        $verboseMsgs = & { Invoke-SelfRefresh -ScriptPath $script:scriptPath -Verbose 4>&1 } |
            Where-Object { $_ -is [System.Management.Automation.VerboseRecord] }
        ($verboseMsgs -join ' ') | Should -Match 'Self-refresh: up-to-date'
        ($verboseMsgs -join ' ') | Should -Match '[0-9A-Fa-f]{7}'
    }

    It 'emits a verbose line reporting updated result with old and new SHA-256 short hashes' {
        Mock -CommandName Invoke-WebRequest -MockWith {
            param($Uri, $OutFile, $TimeoutSec, $UseBasicParsing, $Headers)
            Set-Content -LiteralPath $OutFile -Value 'NEW-upstream-body' -NoNewline -WhatIf:$false
        }
        # Single invocation: the overwrite mutates the on-disk file, so a second
        # call would see matching hashes and report up-to-date instead.
        $verboseMsgs = & { Invoke-SelfRefresh -ScriptPath $script:scriptPath -Verbose 4>&1 } |
            Where-Object { $_ -is [System.Management.Automation.VerboseRecord] }
        ($verboseMsgs -join ' ') | Should -Match 'Self-refresh: updated'
        # The on-disk file was overwritten with the new content (issue #200).
        (Get-Content -LiteralPath $script:scriptPath -Raw) | Should -Be 'NEW-upstream-body'
        # Clean up backup files produced by the invocation.
        Get-ChildItem -Path ([System.IO.Path]::GetTempPath()) -Filter 'pull-sdlc-self-*.ps1' -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }

    It 'produces no "What if:" output from the overwrite path when $WhatIfPreference is true (issue #200)' {
        Mock -CommandName Invoke-WebRequest -MockWith {
            param($Uri, $OutFile, $TimeoutSec, $UseBasicParsing, $Headers)
            Set-Content -LiteralPath $OutFile -Value 'NEW-upstream-body' -NoNewline -WhatIf:$false
        }
        $transcriptPath = Join-Path $TestDrive ("transcript-ow-" + [guid]::NewGuid().ToString('N') + ".txt")
        $WhatIfPreference = $true
        try {
            Start-Transcript -LiteralPath $transcriptPath -Force -WhatIf:$false | Out-Null
            try {
                $backup = Invoke-SelfRefresh -ScriptPath $script:scriptPath
            }
            finally {
                Stop-Transcript -WhatIf:$false | Out-Null
            }
        }
        finally {
            $WhatIfPreference = $false
        }
        $captured = Get-Content -LiteralPath $transcriptPath -Raw
        # The overwrite (Copy-Item backup + Move-Item) must be -WhatIf:$false so a
        # dry run does not print "What if:" noise or skip the in-place update.
        $captured | Should -Not -Match 'What if:'
        (Get-Content -LiteralPath $script:scriptPath -Raw) | Should -Be 'NEW-upstream-body'
        if ($backup) { Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue }
    }
}

Describe 'Complete-SelfReExec restore/cleanup (issue #200)' {
    BeforeEach {
        $script:reexecScript = Join-Path $TestDrive ("Pull-SDLC-" + [guid]::NewGuid().ToString('N') + ".ps1")
        $script:reexecBackup = Join-Path $TestDrive ("backup-" + [guid]::NewGuid().ToString('N') + ".ps1")
        Set-Content -LiteralPath $script:reexecScript -Value 'NEW-upstream-body' -NoNewline
        Set-Content -LiteralPath $script:reexecBackup -Value 'original-body' -NoNewline
    }

    It 'restores the original on-disk content from the backup under -RestoreOriginal (-WhatIf dry run)' {
        Complete-SelfReExec -ScriptPath $script:reexecScript -BackupPath $script:reexecBackup -RestoreOriginal
        (Get-Content -LiteralPath $script:reexecScript -Raw) | Should -Be 'original-body'
        # Backup is always cleaned up.
        Test-Path -LiteralPath $script:reexecBackup | Should -BeFalse
    }

    It 'keeps the new on-disk content (does not restore) for a normal run, and removes the backup' {
        Complete-SelfReExec -ScriptPath $script:reexecScript -BackupPath $script:reexecBackup
        (Get-Content -LiteralPath $script:reexecScript -Raw) | Should -Be 'NEW-upstream-body'
        Test-Path -LiteralPath $script:reexecBackup | Should -BeFalse
    }

    It 'is a no-op when no backup path is supplied' {
        { Complete-SelfReExec -ScriptPath $script:reexecScript -RestoreOriginal } | Should -Not -Throw
        (Get-Content -LiteralPath $script:reexecScript -Raw) | Should -Be 'NEW-upstream-body'
    }
}

Describe 'Invoke-SelfReExec restores the parent tree when the child aborts (issue #118)' {
    # Invoke-SelfReExec ends in `exit`, which Pester cannot survive in-process,
    # so these run the REAL function in a child pwsh -- no mocks at all. The
    # fixture stands in for the self-refreshed Pull-SDLC.ai.ps1: a tracked file
    # whose committed content is the ORIGINAL, overwritten on disk with the
    # "new upstream" body, with a backup of the original beside it. That is
    # exactly the on-disk state Invoke-SelfRefresh leaves behind.
    #
    # The assertion is the one the operator actually sees: `git status` on the
    # branch they ran from.
    BeforeAll {
        $script:abSut = Join-Path $PSScriptRoot 'Pull-SDLC.ai.ps1'

        # Runs the real Invoke-SelfReExec in a child process against a fixture
        # "new upstream" body, and returns the child's exit code.
        function Invoke-RealSelfReExec {
            param([string]$NewBody, [switch]$RestoreOriginal)
            Set-Content -LiteralPath $script:abScript -Value $NewBody -NoNewline
            $restoreArg = if ($RestoreOriginal) { '-RestoreOriginal' } else { '' }
            $cmd = ". '$($script:abSut)'; Invoke-SelfReExec -ScriptPath '$($script:abScript)' -BackupPath '$($script:abBackup)' $restoreArg"
            $out = Join-Path $script:abRoot 'out.txt'
            $err = Join-Path $script:abRoot 'err.txt'
            $proc = Start-Process pwsh `
                -ArgumentList '-NoProfile', '-NonInteractive', '-Command', $cmd `
                -WorkingDirectory $script:abRoot -RedirectStandardOutput $out -RedirectStandardError $err `
                -Wait -PassThru -WindowStyle Hidden
            return $proc.ExitCode
        }
    }

    BeforeEach {
        $script:abRoot = Join-Path $TestDrive ("selfreexec-abort-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:abRoot -Force | Out-Null
        $script:abScript = Join-Path $script:abRoot 'Pull-SDLC.ai.ps1'
        $script:abBackup = Join-Path $script:abRoot 'backup.ps1'
        $script:abOriginal = "param([switch]`$NoSelfUpdate)`nexit 0`n"
        Set-Content -LiteralPath $script:abBackup -Value $script:abOriginal -NoNewline

        Push-Location $script:abRoot
        try {
            git init -q -b feat/other
            git config user.email c@c.c
            git config user.name c
            Set-Content -LiteralPath $script:abScript -Value $script:abOriginal -NoNewline
            git add -A | Out-Null
            git commit -q -m 'seed'
        } finally { Pop-Location }
    }

    It 'restores the pre-refresh bytes when the child exits non-zero (the rc=5 dirty-worktree abort)' {
        $newBody = "param([switch]`$NoSelfUpdate)`nexit 5`n"
        $rc = Invoke-RealSelfReExec -NewBody $newBody

        $rc | Should -Be 5
        (Get-Content -LiteralPath $script:abScript -Raw) | Should -Be $script:abOriginal
        # The symptom issue #118 reports: `modified: Pull-SDLC.ai.ps1` left on
        # a branch the operator never edited.
        Push-Location $script:abRoot
        try { $status = @(git status --porcelain -- 'Pull-SDLC.ai.ps1') } finally { Pop-Location }
        $status | Should -BeNullOrEmpty
        Test-Path -LiteralPath $script:abBackup | Should -BeFalse
    }

    It 'restores the pre-refresh bytes on the rc=6 inner-sync-failed abort too' {
        $rc = Invoke-RealSelfReExec -NewBody "param([switch]`$NoSelfUpdate)`nexit 6`n"

        $rc | Should -Be 6
        (Get-Content -LiteralPath $script:abScript -Raw) | Should -Be $script:abOriginal
    }

    It 'restores on an ordinary refusal too (rc=2 drift), not just the worktree aborts' {
        # Deliberate, and the case that matters most rather than least: on rc=2
        # the operator already has local edits to managed files and is being told
        # to clean up and rerun. Leaving unowned dirt on top of theirs is exactly
        # what tips them into the issue #202 wedge.
        $rc = Invoke-RealSelfReExec -NewBody "param([switch]`$NoSelfUpdate)`nexit 2`n"

        $rc | Should -Be 2
        (Get-Content -LiteralPath $script:abScript -Raw) | Should -Be $script:abOriginal
    }

    It 'restores an UNTRACKED bootstrap download, not just a tracked file' {
        # The restore is a byte copy, deliberately git-agnostic: the fresh
        # `curl`-and-run bootstrap case has no committed version to fall back on,
        # so the backup is the only thing standing between an abort and a
        # silently-replaced script.
        Push-Location $script:abRoot
        try { git rm -q --cached 'Pull-SDLC.ai.ps1' | Out-Null; git commit -q -m 'untrack' } finally { Pop-Location }

        $rc = Invoke-RealSelfReExec -NewBody "param([switch]`$NoSelfUpdate)`nexit 5`n"

        $rc | Should -Be 5
        (Get-Content -LiteralPath $script:abScript -Raw) | Should -Be $script:abOriginal
        Push-Location $script:abRoot
        try { $status = @(git status --porcelain -- 'Pull-SDLC.ai.ps1') } finally { Pop-Location }
        # Still untracked -- the restore put the operator's bytes back without
        # inventing any git state.
        $status | Should -Match '^\?\?'
    }

    It 'restores the pre-refresh bytes when the child throws instead of exiting' {
        $rc = Invoke-RealSelfReExec -NewBody "param([switch]`$NoSelfUpdate)`nthrow 'boom'`n"

        $rc | Should -Not -Be 0
        (Get-Content -LiteralPath $script:abScript -Raw) | Should -Be $script:abOriginal
    }

    It 'keeps the refreshed content when the child succeeds -- the run wanted the newer script' {
        $newBody = "param([switch]`$NoSelfUpdate)`n# NEW-UPSTREAM`nexit 0`n"
        $rc = Invoke-RealSelfReExec -NewBody $newBody

        $rc | Should -Be 0
        # Mirror image of the abort cases: on a feature branch (or under
        # -CommitOnMain) a successful run is meant to leave the newest upstream
        # script on disk -- issue #200. Restoring here would undo the self-update.
        (Get-Content -LiteralPath $script:abScript -Raw) | Should -Be $newBody
        Test-Path -LiteralPath $script:abBackup | Should -BeFalse
    }

    It 'still restores under -RestoreOriginal when the child succeeds (-WhatIf / issue #247 path)' {
        $rc = Invoke-RealSelfReExec -NewBody "param([switch]`$NoSelfUpdate)`nexit 0`n" -RestoreOriginal

        $rc | Should -Be 0
        (Get-Content -LiteralPath $script:abScript -Raw) | Should -Be $script:abOriginal
    }
}

Describe 'Invoke-PullSDLC self-refresh wiring' {
    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("sr-" + [guid]::NewGuid().ToString('N'))
    }

    It 'Invoke-PullSDLC no longer performs self-refresh internally (moved to script top level)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh -MockWith { return 'C:\fake\tmp.ps1' }
        Mock -CommandName Invoke-SelfReExec -MockWith { return 0 }
        # Even when self-refresh would say "go", Invoke-PullSDLC must not
        # invoke the gate -- it is the script's top-level responsibility now.
        Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch | Out-Null
        Should -Invoke -CommandName Test-SelfRefreshRequired -Times 0 -Exactly
        Should -Invoke -CommandName Invoke-SelfRefresh -Times 0 -Exactly
        Should -Invoke -CommandName Invoke-SelfReExec -Times 0 -Exactly
    }
}

Describe 'Invoke-SelfRefreshGate (issue #110)' {
    It 'short-circuits when Test-SelfRefreshRequired returns $false' {
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $false }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return 'C:\fake\tmp.ps1' }
        Mock -CommandName Invoke-SelfReExec    -MockWith { return 0 }
        $result = Invoke-SelfRefreshGate -ScriptPath 'C:\fake\Pull-SDLC.ai.ps1' -BoundParameters @{}
        $result | Should -BeFalse
        Should -Invoke -CommandName Invoke-SelfRefresh -Times 0 -Exactly
        Should -Invoke -CommandName Invoke-SelfReExec  -Times 0 -Exactly
    }

    It 'short-circuits when Invoke-SelfRefresh returns empty (hashes match / fetch failed)' {
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return '' }
        Mock -CommandName Invoke-SelfReExec    -MockWith { return 0 }
        $result = Invoke-SelfRefreshGate -ScriptPath 'C:\fake\Pull-SDLC.ai.ps1' -BoundParameters @{}
        $result | Should -BeFalse
        Should -Invoke -CommandName Invoke-SelfReExec -Times 0 -Exactly
    }

    It 're-execs via Invoke-SelfReExec when an update was applied' {
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return 'C:\fake\tmp.ps1' }
        $script:reExecCount = 0
        Mock -CommandName Invoke-SelfReExec -MockWith {
            $script:reExecCount++
            return 0
        }
        $null = Invoke-SelfRefreshGate -ScriptPath 'C:\fake\Pull-SDLC.ai.ps1' -BoundParameters @{ Branch = 'main' }
        $script:reExecCount | Should -Be 1
    }

    It 'passes the on-disk ScriptPath (not a temp file) and the backup to Invoke-SelfReExec (issue #200)' {
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return 'C:\Temp\pull-sdlc-self-backup-abc.ps1' }
        $script:capturedScriptPath = $null
        $script:capturedBackupPath = $null
        Mock -CommandName Invoke-SelfReExec -MockWith {
            param([string]$ScriptPath, [hashtable]$BoundParameters, [string]$BackupPath, [switch]$RestoreOriginal)
            $script:capturedScriptPath = $ScriptPath
            $script:capturedBackupPath = $BackupPath
        }
        $null = Invoke-SelfRefreshGate -ScriptPath 'C:\Consumer\Pull-SDLC.ai.ps1' -BoundParameters @{ Branch = 'main' }
        # The on-disk script (now overwritten with upstream content) is re-exec'd.
        $script:capturedScriptPath | Should -Be 'C:\Consumer\Pull-SDLC.ai.ps1'
        # The backup returned by Invoke-SelfRefresh is forwarded for restore.
        $script:capturedBackupPath | Should -Be 'C:\Temp\pull-sdlc-self-backup-abc.ps1'
    }

    It 'sets -RestoreOriginal when BoundParameters carries WhatIf=$true (issue #200)' {
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return 'C:\Temp\pull-sdlc-self-backup-abc.ps1' }
        $script:capturedRestore = $null
        Mock -CommandName Invoke-SelfReExec -MockWith {
            param([string]$ScriptPath, [hashtable]$BoundParameters, [string]$BackupPath, [switch]$RestoreOriginal)
            $script:capturedRestore = [bool]$RestoreOriginal
        }
        $null = Invoke-SelfRefreshGate -ScriptPath 'C:\Consumer\Pull-SDLC.ai.ps1' -BoundParameters @{ Branch = 'main'; WhatIf = $true }
        $script:capturedRestore | Should -BeTrue
    }

    It 'does NOT set -RestoreOriginal for a normal (non-WhatIf) run (issue #200)' {
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return 'C:\Temp\pull-sdlc-self-backup-abc.ps1' }
        $script:capturedRestore2 = $null
        Mock -CommandName Invoke-SelfReExec -MockWith {
            param([string]$ScriptPath, [hashtable]$BoundParameters, [string]$BackupPath, [switch]$RestoreOriginal)
            $script:capturedRestore2 = [bool]$RestoreOriginal
        }
        $null = Invoke-SelfRefreshGate -ScriptPath 'C:\Consumer\Pull-SDLC.ai.ps1' -BoundParameters @{ Branch = 'main' }
        $script:capturedRestore2 | Should -BeFalse
    }

    It 'forwards exactly the supplied BoundParameters to Invoke-SelfReExec (regression for #110)' {
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return 'C:\fake\tmp.ps1' }
        $script:capturedBound = $null
        Mock -CommandName Invoke-SelfReExec -MockWith {
            param([string]$ScriptPath, [hashtable]$BoundParameters)
            $script:capturedBound = $BoundParameters
        }
        $inputBound = @{ Branch = 'main'; RemoteName = 'sdlc.ai'; NoAutoPR = $true }
        $null = Invoke-SelfRefreshGate -ScriptPath 'C:\fake\Pull-SDLC.ai.ps1' -BoundParameters $inputBound
        # Captured keys must match input exactly -- no function-only leak (e.g. RemoteUrl).
        ($script:capturedBound.Keys | Sort-Object) -join ',' | Should -Be (($inputBound.Keys | Sort-Object) -join ',')
        $script:capturedBound.Keys | Should -Not -Contain 'RemoteUrl'
    }
}

Describe 'Test-SelfRefreshTargetsProtectedMain (issue #247)' {
    BeforeEach {
        $script:pmRoot = Join-Path $TestDrive ("pm-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:pmRoot -Force | Out-Null
        $script:pmScript = Join-Path $script:pmRoot 'Pull-SDLC.ai.ps1'
        Push-Location $script:pmRoot
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            'seed' | Out-File -Encoding utf8 $script:pmScript -NoNewline
            git add -A | Out-Null
            git commit -q -m 'seed'
            # A prior sync commit marks this repo as past bootstrap (steady state).
            'x' | Out-File -Encoding utf8 -LiteralPath (Join-Path $script:pmRoot 'CLAUDE.md') -NoNewline
            git add -A | Out-Null
            git commit -q -m 'chore: sync IntelliSDLC.ai @ deadbeef'
        } finally { Pop-Location }
    }

    It 'returns $true on the protected branch in steady state (no -CommitOnMain)' {
        Test-SelfRefreshTargetsProtectedMain -ScriptPath $script:pmScript -BoundParameters @{ Branch = 'main' } |
            Should -BeTrue
    }

    It 'returns $false when -CommitOnMain is explicitly set' {
        Test-SelfRefreshTargetsProtectedMain -ScriptPath $script:pmScript -BoundParameters @{ Branch = 'main'; CommitOnMain = $true } |
            Should -BeFalse
    }

    It 'returns $false on a feature branch' {
        Push-Location $script:pmRoot
        try { git checkout -q -b feat/other } finally { Pop-Location }
        Test-SelfRefreshTargetsProtectedMain -ScriptPath $script:pmScript -BoundParameters @{ Branch = 'main' } |
            Should -BeFalse
    }

    It 'returns $false when the script path is not inside a git repo' {
        $orphan = Join-Path $TestDrive ("orphan-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $orphan -Force | Out-Null
        $orphanScript = Join-Path $orphan 'Pull-SDLC.ai.ps1'
        'x' | Out-File -Encoding utf8 $orphanScript -NoNewline
        Test-SelfRefreshTargetsProtectedMain -ScriptPath $orphanScript -BoundParameters @{ Branch = 'main' } |
            Should -BeFalse
    }
}

Describe 'Invoke-SelfRefreshGate restores on protected main (issue #247)' {
    It 'sets -RestoreOriginal for a normal run on the protected branch headed to auto-worktree' {
        $repoDir = Join-Path $TestDrive ("gate-pm-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repoDir -Force | Out-Null
        $script = Join-Path $repoDir 'Pull-SDLC.ai.ps1'
        Push-Location $repoDir
        try {
            git init -q -b main
            git config user.email c@c.c; git config user.name c
            'seed' | Out-File -Encoding utf8 $script -NoNewline
            git add -A | Out-Null
            git commit -q -m 'chore: sync IntelliSDLC.ai @ deadbeef'
        } finally { Pop-Location }

        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return 'C:\Temp\pull-sdlc-self-backup-abc.ps1' }
        $script:capturedRestore3 = $null
        Mock -CommandName Invoke-SelfReExec -MockWith {
            param([string]$ScriptPath, [hashtable]$BoundParameters, [string]$BackupPath, [switch]$RestoreOriginal)
            $script:capturedRestore3 = [bool]$RestoreOriginal
        }
        $null = Invoke-SelfRefreshGate -ScriptPath $script -BoundParameters @{ Branch = 'main' }
        $script:capturedRestore3 | Should -BeTrue
    }

    It 'does NOT set -RestoreOriginal when -CommitOnMain is in effect on the protected branch' {
        $repoDir = Join-Path $TestDrive ("gate-pm-commitmain-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repoDir -Force | Out-Null
        $script = Join-Path $repoDir 'Pull-SDLC.ai.ps1'
        Push-Location $repoDir
        try {
            git init -q -b main
            git config user.email c@c.c; git config user.name c
            'seed' | Out-File -Encoding utf8 $script -NoNewline
            git add -A | Out-Null
            git commit -q -m 'chore: sync IntelliSDLC.ai @ deadbeef'
        } finally { Pop-Location }

        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh   -MockWith { return 'C:\Temp\pull-sdlc-self-backup-abc.ps1' }
        $script:capturedRestore4 = $null
        Mock -CommandName Invoke-SelfReExec -MockWith {
            param([string]$ScriptPath, [hashtable]$BoundParameters, [string]$BackupPath, [switch]$RestoreOriginal)
            $script:capturedRestore4 = [bool]$RestoreOriginal
        }
        $null = Invoke-SelfRefreshGate -ScriptPath $script -BoundParameters @{ Branch = 'main'; CommitOnMain = $true }
        $script:capturedRestore4 | Should -BeFalse
    }
}

Describe 'Self-refresh leaves the protected branch clean (issue #247 end-to-end)' {
    # The sibling #247 Describes mock Invoke-SelfReExec and assert only the
    # captured -RestoreOriginal switch. These exercise the whole chain against a
    # real on-disk file -- real overwrite, real backup, real Complete-SelfReExec --
    # and assert the outcome a consumer actually observes: `git status` on the
    # protected branch after a sync run. Only the network fetch and the child
    # process are stood in for (the real Invoke-SelfReExec calls `exit`).
    BeforeEach {
        $script:e2eRoot = Join-Path $TestDrive ("selfrefresh-e2e-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:e2eRoot -Force | Out-Null
        $script:e2eScript = Join-Path $script:e2eRoot 'Pull-SDLC.ai.ps1'
        $script:e2eOriginal = '# ORIGINAL-ON-DISK-CONTENT'
        $script:e2eUpstream = '# NEW-UPSTREAM-CONTENT'
        $script:e2eBackup = $null
        Push-Location $script:e2eRoot
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            $script:e2eOriginal | Out-File -Encoding utf8 -LiteralPath $script:e2eScript -NoNewline
            git add -A | Out-Null
            # A prior sync commit marks the repo as past bootstrap (steady state),
            # so the effective -CommitOnMain is $false and the run is headed to
            # the auto-worktree path.
            git commit -q -m 'chore: sync IntelliSDLC.ai @ deadbeef'
        } finally { Pop-Location }

        # Stand in for the network fetch, but perform exactly the on-disk work the
        # real Invoke-SelfRefresh performs: back up the original, overwrite in
        # place, return the backup path.
        Mock -CommandName Test-SelfRefreshRequired -MockWith { return $true }
        Mock -CommandName Invoke-SelfRefresh -MockWith {
            param([string]$ScriptPath)
            $backup = Join-Path $TestDrive ("pull-sdlc-self-backup-" + [guid]::NewGuid().ToString('N') + '.ps1')
            Copy-Item -LiteralPath $ScriptPath -Destination $backup -Force
            $script:e2eUpstream | Out-File -Encoding utf8 -LiteralPath $ScriptPath -NoNewline
            $script:e2eBackup = $backup
            return $backup
        }
        # Skip the child process (the real Invoke-SelfReExec calls `exit`, which
        # Pester cannot survive) but run the REAL Complete-SelfReExec so the
        # restore/cleanup path is genuinely exercised.
        Mock -CommandName Invoke-SelfReExec -MockWith {
            param([string]$ScriptPath, [hashtable]$BoundParameters, [string]$BackupPath, [switch]$RestoreOriginal)
            Complete-SelfReExec -ScriptPath $ScriptPath -BackupPath $BackupPath -RestoreOriginal:$RestoreOriginal
        }
    }

    It 'leaves no unstaged change to Pull-SDLC.ai.ps1 on the protected branch' {
        $null = Invoke-SelfRefreshGate -ScriptPath $script:e2eScript -BoundParameters @{ Branch = 'main' }

        Push-Location $script:e2eRoot
        try { $status = @(git status --porcelain) } finally { Pop-Location }
        # This is the symptom from issue #247: a `modified: Pull-SDLC.ai.ps1`
        # entry left behind on main after a sync run.
        $status | Should -BeNullOrEmpty
        (Get-Content -Raw -LiteralPath $script:e2eScript) | Should -Be $script:e2eOriginal
    }

    It 'removes the backup temp file after restoring' {
        $null = Invoke-SelfRefreshGate -ScriptPath $script:e2eScript -BoundParameters @{ Branch = 'main' }

        $script:e2eBackup | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $script:e2eBackup | Should -BeFalse
    }

    It 'persists the overwrite when -CommitOnMain keeps the run on the protected branch' {
        $null = Invoke-SelfRefreshGate -ScriptPath $script:e2eScript -BoundParameters @{ Branch = 'main'; CommitOnMain = $true }

        # No sync PR will deliver the new content here, so the newest script must
        # stay on disk -- the mirror image of the case above.
        (Get-Content -Raw -LiteralPath $script:e2eScript) | Should -Be $script:e2eUpstream
        Push-Location $script:e2eRoot
        try { $status = @(git status --porcelain) } finally { Pop-Location }
        $status | Should -Not -BeNullOrEmpty
    }

    It 'persists the overwrite on a feature branch' {
        Push-Location $script:e2eRoot
        try { git checkout -q -b feat/other } finally { Pop-Location }
        $null = Invoke-SelfRefreshGate -ScriptPath $script:e2eScript -BoundParameters @{ Branch = 'main' }

        (Get-Content -Raw -LiteralPath $script:e2eScript) | Should -Be $script:e2eUpstream
    }

    It 'restores the original under a -WhatIf dry run' {
        $null = Invoke-SelfRefreshGate -ScriptPath $script:e2eScript -BoundParameters @{ Branch = 'main'; CommitOnMain = $true; WhatIf = $true }

        (Get-Content -Raw -LiteralPath $script:e2eScript) | Should -Be $script:e2eOriginal
    }
}

Describe '-WhatIf never writes to an already-dirty bootstrap script (issue #135)' {
    # Issue #135 carries a second-hand report that the permanent
    # `modified: Pull-SDLC.ai.ps1` "even happens during -WhatIf". A dry run that
    # writes to the working tree would break the same side-effect-free promise
    # issues #200 and #108 established, so pin it: with the on-disk script
    # already carrying uncommitted content, a -WhatIf run must leave those bytes
    # exactly as found and add no further modification.
    It 'leaves the on-disk bytes byte-identical when the script is already modified' {
        $repoDir = Join-Path $TestDrive ("whatif-dirty-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $repoDir -Force | Out-Null
        $scriptPath = Join-Path $repoDir 'Pull-SDLC.ai.ps1'
        Push-Location $repoDir
        try {
            git init -q -b main
            git config user.email c@c.c; git config user.name c
            '# COMMITTED-CONTENT' | Out-File -Encoding utf8 -LiteralPath $scriptPath -NoNewline
            git add -A | Out-Null
            git commit -q -m 'chore: sync IntelliSDLC.ai @ deadbeef'
            # The consumer's wedged starting state: tracked, and modified.
            '# ALREADY-DIRTY-CONTENT' | Out-File -Encoding utf8 -LiteralPath $scriptPath -NoNewline
        } finally { Pop-Location }
        $before = [System.IO.File]::ReadAllBytes($scriptPath)

        # Real Test-SelfRefreshRequired: it must refuse (issue #202 guard), so
        # nothing is fetched and nothing is written. Fail loudly if the refresh
        # or the re-exec is reached anyway.
        Mock -CommandName Invoke-SelfRefresh -MockWith { throw 'Invoke-SelfRefresh must not run for a dirty script' }
        Mock -CommandName Invoke-SelfReExec -MockWith { throw 'Invoke-SelfReExec must not run for a dirty script' }

        $reExeced = Invoke-SelfRefreshGate -ScriptPath $scriptPath `
            -BoundParameters @{ Branch = 'main'; WhatIf = $true } -WarningAction SilentlyContinue
        $reExeced | Should -BeFalse

        [System.IO.File]::ReadAllBytes($scriptPath) | Should -Be $before
        Push-Location $repoDir
        try { $status = @(git status --porcelain) } finally { Pop-Location }
        # Exactly the one modification the test set up -- no new dirt.
        $status.Count | Should -Be 1
        $status[0] | Should -Match 'Pull-SDLC\.ai\.ps1'
    }
}

Describe 'Script top-level self-refresh (issue #110 end-to-end)' {
    It 'exposes RemoteUrl as a script param (org-portability) and excludes function-only params' {
        # Issue #110 originally asserted RemoteUrl was NOT a script param so
        # PSBoundParameters at script top level couldn't leak it into the
        # re-exec hashtable. As of issue #136 RemoteUrl is intentionally a
        # top-level CLI param (so a fork in another org can override the
        # canonical URL); the re-exec path then propagates it correctly,
        # which is the desired behavior. Function-only params (RepoRoot,
        # NoFetch) remain excluded.
        $scriptCmd = Get-Command "$PSScriptRoot\Pull-SDLC.ai.ps1"
        $scriptCmd.Parameters.Keys | Should -Contain 'RemoteUrl'
        $scriptCmd.Parameters.Keys | Should -Not -Contain 'RepoRoot'
        $scriptCmd.Parameters.Keys | Should -Not -Contain 'NoFetch'
        # Sanity: outer params we expect are present.
        $scriptCmd.Parameters.Keys | Should -Contain 'Branch'
        $scriptCmd.Parameters.Keys | Should -Contain 'NoSelfUpdate'
        $scriptCmd.Parameters.Keys | Should -Contain 'NoAutoInit'
    }
}

Describe 'Planned ops output wording (issue #106)' {
    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("ops-" + [guid]::NewGuid().ToString('N'))
        $script:hostLines = New-Object System.Collections.Generic.List[string]
        Mock -CommandName Write-Host -MockWith {
            param($Object, $ForegroundColor, $NoNewline, $BackgroundColor, $Separator)
            $script:hostLines.Add([string]$Object) | Out-Null
        }
    }

    It 'renders the no-op message when count == 0' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.UpstreamHead
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoSelfUpdate | Out-Null
        $sha7 = $fx.UpstreamHead.Substring(0,7)
        ($script:hostLines -join "`n") | Should -Match "Files to update: 0 \(already at upstream $sha7 -- nothing to sync\)"
    }

    It 'renders the syncing message and word-coded op rows when count > 0' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'one'  | Out-File -Encoding utf8 .github/agents/keep.md -NoNewline
                'gone' | Out-File -Encoding utf8 .github/agents/zap.md -NoNewline
            } `
            -Tweak {
                'NEW'   | Out-File -Encoding utf8 .github/agents/keep.md -NoNewline
                'added' | Out-File -Encoding utf8 .github/agents/fresh.md -NoNewline
                Remove-Item .github/agents/zap.md
            }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoSelfUpdate -WhatIf | Out-Null
        $anchor7 = $fx.AnchorSha.Substring(0,7)
        $head7   = $fx.UpstreamHead.Substring(0,7)
        $combined = $script:hostLines -join "`n"
        $combined | Should -Match "Files to update: 3 \(syncing $anchor7 -> $head7\)"
        # Word-coded rows (8-char column, ASCII only).
        $combined | Should -Match 'add     \.github/agents/fresh\.md'
        $combined | Should -Match 'update  \.github/agents/keep\.md'
        $combined | Should -Match 'delete  \.github/agents/zap\.md'
    }
}

Describe 'Test-IsMergePath' {
    It 'returns $true for .gitignore' {
        Test-IsMergePath -Path '.gitignore' | Should -BeTrue
    }

    It 'returns $true for .GitIgnore (case-insensitive)' {
        Test-IsMergePath -Path '.GitIgnore' | Should -BeTrue
    }

    It 'tolerates a leading ./ on the path' {
        Test-IsMergePath -Path './.gitignore' | Should -BeTrue
    }

    It 'tolerates a leading .\ (backslash) on the path' {
        Test-IsMergePath -Path '.\.gitignore' | Should -BeTrue
    }

    It 'returns $false for README.md' {
        Test-IsMergePath -Path 'README.md' | Should -BeFalse
    }

    It 'returns $false for src/Foo.cs' {
        Test-IsMergePath -Path 'src/Foo.cs' | Should -BeFalse
    }

    It 'returns $false for an empty path' {
        Test-IsMergePath -Path '' | Should -BeFalse
    }
}

Describe 'ConvertTo-GitignoreChunk' {
    It 'returns an empty array for empty input' {
        $chunks = ConvertTo-GitignoreChunk -Text ''
        @($chunks).Count | Should -Be 0
    }

    It 'groups a comment block with its following entries into one chunk' {
        $text = "# header`n.evidence/`n.playwright-mcp/`n"
        $chunks = @(ConvertTo-GitignoreChunk -Text $text)
        $chunks.Count | Should -Be 1
        $chunks[0].Comments | Should -Be @('# header')
        $chunks[0].Entries  | Should -Be @('.evidence/', '.playwright-mcp/')
    }

    It 'splits chunks on blank lines' {
        $text = "# a`nfoo`n`n# b`nbar`n"
        $chunks = @(ConvertTo-GitignoreChunk -Text $text)
        $chunks.Count | Should -Be 2
        $chunks[0].Entries | Should -Be @('foo')
        $chunks[1].Entries | Should -Be @('bar')
    }

    It 'allows entries without preceding comments' {
        $text = "foo`nbar`n"
        $chunks = @(ConvertTo-GitignoreChunk -Text $text)
        $chunks.Count | Should -Be 1
        $chunks[0].Comments | Should -BeNullOrEmpty
        $chunks[0].Entries  | Should -Be @('foo', 'bar')
    }

    It 'preserves multi-line comment blocks' {
        $text = "# line 1`n# line 2`nfoo`n"
        $chunks = @(ConvertTo-GitignoreChunk -Text $text)
        $chunks[0].Comments | Should -Be @('# line 1', '# line 2')
        $chunks[0].Entries  | Should -Be @('foo')
    }
}

Describe 'Merge-FileFromUpstream (.gitignore union)' {

    BeforeAll {
        function New-MergeFixture {
            param([string]$Root, [string]$UpstreamContent, [string]$ConsumerContent)
            $upstream = Join-Path $Root 'upstream'
            $consumer = Join-Path $Root 'consumer'
            New-Item -ItemType Directory -Path $upstream -Force | Out-Null
            New-Item -ItemType Directory -Path $consumer -Force | Out-Null

            Push-Location $upstream
            try {
                git init -q -b main
                git config user.email u@u.u
                git config user.name u
                Set-Content -LiteralPath '.gitignore' -Value $UpstreamContent -NoNewline
                git add -A | Out-Null
                git commit -q -m "upstream"
            } finally { Pop-Location }

            Push-Location $consumer
            try {
                git init -q -b main
                git config user.email c@c.c
                git config user.name c
                if ($null -ne $ConsumerContent) {
                    Set-Content -LiteralPath '.gitignore' -Value $ConsumerContent -NoNewline
                    git add -A | Out-Null
                    git commit -q -m "seed"
                }
                else {
                    Set-Content -LiteralPath 'README.md' -Value 'r' -NoNewline
                    git add -A | Out-Null
                    git commit -q -m "seed"
                }
                git remote add sdlc.ai $upstream
                git fetch sdlc.ai --quiet 2>$null | Out-Null
            } finally { Pop-Location }

            return @{ Upstream = $upstream; Consumer = $consumer }
        }
    }

    BeforeEach {
        $script:mergeRoot = Join-Path $TestDrive ("merge-" + [guid]::NewGuid().ToString('N'))
    }

    It 'creates .gitignore with full upstream content when absent locally' {
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent "# header`n.evidence/`n.worktrees/`n" `
            -ConsumerContent $null
        $changed = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $changed | Should -BeTrue
        $result = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $result | Should -Match '\.evidence/'
        $result | Should -Match '\.worktrees/'
    }

    It 'appends only missing entries when local .gitignore is present' {
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent "# upstream`n.evidence/`n.worktrees/`n" `
            -ConsumerContent "*.local`n.evidence/`n"
        $changed = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $changed | Should -BeTrue
        $result = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $result | Should -Match '\*\.local'
        $result | Should -Match '\.evidence/'
        $result | Should -Match '\.worktrees/'
        ([regex]::Matches($result, '\.evidence/')).Count | Should -Be 1
    }

    It 'is idempotent -- second run produces no change' {
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent "# upstream`n.evidence/`n.worktrees/`n" `
            -ConsumerContent "*.local`n"
        $null = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $afterFirst = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $changed = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $changed | Should -BeFalse
        $afterSecond = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $afterSecond | Should -BeExactly $afterFirst
    }

    It 'skips chunks where every entry is already local' {
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent "# OS cruft.`n.DS_Store`nThumbs.db`n" `
            -ConsumerContent ".DS_Store`nThumbs.db`n"
        $changed = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $changed | Should -BeFalse
        $result = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $result | Should -Not -Match 'OS cruft'
    }

    It 'preserves CRLF line endings when local file uses CRLF' {
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent "# upstream`n.worktrees/`n" `
            -ConsumerContent "*.local`r`n"
        $null = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $fx.Consumer '.gitignore'))
        $crlfCount = 0
        for ($i = 0; $i -lt $bytes.Length - 1; $i++) {
            if ($bytes[$i] -eq 13 -and $bytes[$i + 1] -eq 10) { $crlfCount++ }
        }
        $crlfCount | Should -BeGreaterThan 0
    }

    It 'strips an upstream-only marker block so its entries never reach the consumer' {
        $upstream = @(
            '# shared header',
            '.evidence/',
            '',
            '# >>> upstream-only >>>',
            '# Upstream-only dogfood artifacts.',
            '.dogfood-output/',
            '# <<< upstream-only <<<',
            ''
        ) -join "`n"
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent $upstream `
            -ConsumerContent $null
        $null = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $result = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $result | Should -Match '\.evidence/'
        $result | Should -Not -Match '\.dogfood-output/'
        $result | Should -Not -Match 'upstream-only'
    }

    It 'treats an unterminated upstream-only marker as "rest of file is upstream-only"' {
        $upstream = @(
            '.evidence/',
            '',
            '# >>> upstream-only >>>',
            '.dogfood-output/',
            'secret-internal/'
        ) -join "`n"
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent $upstream `
            -ConsumerContent $null
        $null = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $result = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $result | Should -Match '\.evidence/'
        $result | Should -Not -Match '\.dogfood-output/'
        $result | Should -Not -Match 'secret-internal/'
    }

    It 'strips multiple non-contiguous upstream-only marker blocks' {
        $upstream = @(
            '# >>> upstream-only >>>',
            'first-private/',
            '# <<< upstream-only <<<',
            '',
            '# shared',
            '.evidence/',
            '',
            '# >>> upstream-only >>>',
            'second-private/',
            '# <<< upstream-only <<<',
            '',
            '.worktrees/'
        ) -join "`n"
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent $upstream `
            -ConsumerContent $null
        $null = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $result = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $result | Should -Match '\.evidence/'
        $result | Should -Match '\.worktrees/'
        $result | Should -Not -Match 'first-private/'
        $result | Should -Not -Match 'second-private/'
    }

    It 'matches the upstream-only marker case-insensitively' {
        $upstream = @(
            '.evidence/',
            '',
            '# >>> UPSTREAM-ONLY >>>',
            'sneaky/',
            '# <<< Upstream-Only <<<'
        ) -join "`n"
        $fx = New-MergeFixture -Root $script:mergeRoot `
            -UpstreamContent $upstream `
            -ConsumerContent $null
        $null = Merge-FileFromUpstream -Path '.gitignore' -Ref 'sdlc.ai/main' -RepoRoot $fx.Consumer
        $result = Get-Content -LiteralPath (Join-Path $fx.Consumer '.gitignore') -Raw
        $result | Should -Not -Match 'sneaky/'
    }
}

Describe 'Invoke-MainTreeCleanup' {

    BeforeAll {
        function New-CleanupFixture {
            param([string]$Root)
            $upstream = Join-Path $Root 'upstream'
            $consumer = Join-Path $Root 'consumer'
            New-Item -ItemType Directory -Path $upstream -Force | Out-Null
            New-Item -ItemType Directory -Path $consumer -Force | Out-Null

            $upstreamScript = "# upstream Pull-SDLC.ai.ps1 content`nWrite-Host 'hi'`n"

            Push-Location $upstream
            try {
                git init -q -b main
                git config user.email u@u.u
                git config user.name u
                Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $upstreamScript -NoNewline
                git add -A | Out-Null
                git commit -q -m "upstream"
            } finally { Pop-Location }

            Push-Location $consumer
            try {
                git init -q -b main
                git config user.email c@c.c
                git config user.name c
                Set-Content -LiteralPath 'README.md' -Value 'r' -NoNewline
                git add -A | Out-Null
                git commit -q -m "seed"
                git remote add sdlc.ai $upstream
                git fetch sdlc.ai --quiet 2>$null | Out-Null
            } finally { Pop-Location }

            return @{
                Upstream         = $upstream
                Consumer         = $consumer
                UpstreamScript   = $upstreamScript
            }
        }
    }

    BeforeEach {
        $script:cleanupRoot = Join-Path $TestDrive ("cleanup-" + [guid]::NewGuid().ToString('N'))
    }

    It 'deletes an untracked-and-identical bootstrap file' {
        $fx = New-CleanupFixture -Root $script:cleanupRoot
        $target = Join-Path $fx.Consumer 'Pull-SDLC.ai.ps1'
        Set-Content -LiteralPath $target -Value $fx.UpstreamScript -NoNewline
        Test-Path -LiteralPath $target | Should -BeTrue
        Invoke-MainTreeCleanup -RepoRoot $fx.Consumer -UpstreamRef 'sdlc.ai/main' | Out-Null
        Test-Path -LiteralPath $target | Should -BeFalse
    }

    It 'preserves an untracked-modified copy and emits a warning' {
        $fx = New-CleanupFixture -Root $script:cleanupRoot
        $target = Join-Path $fx.Consumer 'Pull-SDLC.ai.ps1'
        Set-Content -LiteralPath $target -Value "# my local edits`n" -NoNewline
        Invoke-MainTreeCleanup -RepoRoot $fx.Consumer -UpstreamRef 'sdlc.ai/main' -WarningVariable warns -WarningAction SilentlyContinue | Out-Null
        Test-Path -LiteralPath $target | Should -BeTrue
        ($warns | Out-String) | Should -Match 'Pull-SDLC\.ai\.ps1'
    }

    It 'does not delete when -WhatIf is set' {
        $fx = New-CleanupFixture -Root $script:cleanupRoot
        $target = Join-Path $fx.Consumer 'Pull-SDLC.ai.ps1'
        Set-Content -LiteralPath $target -Value $fx.UpstreamScript -NoNewline
        Invoke-MainTreeCleanup -RepoRoot $fx.Consumer -UpstreamRef 'sdlc.ai/main' -WhatIf | Out-Null
        Test-Path -LiteralPath $target | Should -BeTrue
    }

    It 'reverts a tracked-modified file holding upstream tip content even when HEAD is behind (issue #135)' {
        # Scenario: the parent tree carries a redundant `modified:
        # Pull-SDLC.ai.ps1` -- its bytes ARE upstream's, HEAD is still behind.
        #
        # PR #134 made this case a silent no-op, on the theory that the working
        # tree might hold a newer self-refreshed version awaiting commit and
        # reverting would downgrade it. That premise no longer holds at this
        # function's only call site: issue #247 made self-refresh RESTORE the
        # original on the auto-worktree path rather than persist it, and the
        # sync run that just finished committed these exact bytes onto
        # chore/sdlc-sync. Nothing can be lost -- the content is byte-identical
        # to a blob already reachable at <UpstreamRef>:<path>.
        #
        # Leaving it is what costs: `main` stays dirty indefinitely, `git pull`
        # can refuse to fast-forward over it, and
        # Test-ScriptHasUncommittedEdits reads the dirt as local edits and
        # disables self-update permanently (issue #135).
        $fx = New-CleanupFixture -Root $script:cleanupRoot
        Push-Location $fx.Consumer
        try {
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# old tracked content`n" -NoNewline
            git add Pull-SDLC.ai.ps1 | Out-Null
            git commit -q -m "track stale script"
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $fx.UpstreamScript -NoNewline
        } finally { Pop-Location }
        $actions = @(Invoke-MainTreeCleanup -RepoRoot $fx.Consumer -UpstreamRef 'sdlc.ai/main' -WarningVariable warns -WarningAction SilentlyContinue)

        # The observable outcome a consumer checks: `git status` is clean.
        Push-Location $fx.Consumer
        try { $status = @(git status --porcelain) } finally { Pop-Location }
        $status | Should -BeNullOrEmpty
        # No false "differs" warning (working tree byte-matches upstream).
        ($warns | Out-String) | Should -Not -Match 'differ'
        # The run reports what it did rather than healing silently.
        ($actions -join "`n") | Should -Match 'Pull-SDLC\.ai\.ps1'
    }

    It 'leaves a tracked-modified file holding an OLDER upstream version in place, and says how to clear it (issue #135)' {
        # A tracked file holding an older upstream version is indistinguishable
        # from a deliberate pin -- a consumer who put a known-good older script
        # there to dodge a regression. Nothing else in the tool would overwrite
        # it (the diff-replay only runs against the scratch worktree, and the
        # #202 guard stops self-refresh touching a file with uncommitted edits),
        # so an automatic revert here would be the one thing that destroys it.
        #
        # But the old "differs from upstream" warning was wrong -- the content
        # IS upstream's -- and left the consumer with no way out. Say which case
        # it is and name the command that clears it.
        $fx = New-CleanupFixture -Root $script:cleanupRoot
        $intermediate = "# intermediate upstream content`n"
        Push-Location $fx.Upstream
        try {
            # Rewrite upstream history so $intermediate is an older version of
            # the path and $fx.UpstreamScript remains the tip.
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $intermediate -NoNewline
            git add -A | Out-Null
            git commit -q -m "upstream intermediate"
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $fx.UpstreamScript -NoNewline
            git add -A | Out-Null
            git commit -q -m "upstream tip"
        } finally { Pop-Location }
        Push-Location $fx.Consumer
        try {
            git fetch sdlc.ai --quiet 2>$null | Out-Null
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# old tracked content`n" -NoNewline
            git add Pull-SDLC.ai.ps1 | Out-Null
            git commit -q -m "track stale script"
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $intermediate -NoNewline
        } finally { Pop-Location }
        Invoke-MainTreeCleanup -RepoRoot $fx.Consumer -UpstreamRef 'sdlc.ai/main' -WarningVariable warns -WarningAction SilentlyContinue | Out-Null

        # The pinned content survives -- it is NOT reverted to HEAD.
        (Get-Content -Raw -LiteralPath (Join-Path $fx.Consumer 'Pull-SDLC.ai.ps1')) |
            Should -Match 'intermediate upstream content'
        $warnText = ($warns | Out-String)
        # Not the misleading "differs from upstream" claim: the content IS
        # upstream's, just not the tip.
        $warnText | Should -Not -Match 'differ'
        $warnText | Should -Match 'not the current tip'
        # And it names the escape, so the consumer is not stranded.
        $warnText | Should -Match 'git checkout -- Pull-SDLC\.ai\.ps1'
    }

    It 'leaves a tracked-modified file alone when its content is consumer-authored' {
        # The counterpart guard: content that is NOT upstream-sourced is real
        # work. It must survive cleanup and be reported.
        $fx = New-CleanupFixture -Root $script:cleanupRoot
        Push-Location $fx.Consumer
        try {
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# old tracked content`n" -NoNewline
            git add Pull-SDLC.ai.ps1 | Out-Null
            git commit -q -m "track stale script"
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# my hand-written edit`n" -NoNewline
        } finally { Pop-Location }
        Invoke-MainTreeCleanup -RepoRoot $fx.Consumer -UpstreamRef 'sdlc.ai/main' -WarningVariable warns -WarningAction SilentlyContinue | Out-Null
        (Get-Content -Raw -LiteralPath (Join-Path $fx.Consumer 'Pull-SDLC.ai.ps1')) | Should -Match 'my hand-written edit'
        ($warns | Out-String) | Should -Match 'differ'
    }

    It 'does not revert a tracked-modified file when -WhatIf is set' {
        $fx = New-CleanupFixture -Root $script:cleanupRoot
        Push-Location $fx.Consumer
        try {
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# old tracked content`n" -NoNewline
            git add Pull-SDLC.ai.ps1 | Out-Null
            git commit -q -m "track stale script"
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $fx.UpstreamScript -NoNewline
        } finally { Pop-Location }
        Invoke-MainTreeCleanup -RepoRoot $fx.Consumer -UpstreamRef 'sdlc.ai/main' -WhatIf | Out-Null
        (Get-Content -Raw -LiteralPath (Join-Path $fx.Consumer 'Pull-SDLC.ai.ps1')) | Should -Not -Match 'old tracked content'
    }

    It 'removes an untracked file holding an OLDER upstream version (issue #135)' {
        # Symmetric to the tracked case: an untracked bootstrap copy that is one
        # upstream revision stale would otherwise be left in place, and the sync
        # PR's merge then refuses to check the path out ("untracked working tree
        # file would be overwritten"). It is upstream-sourced, so remove it --
        # the merge restores it tracked.
        $fx = New-CleanupFixture -Root $script:cleanupRoot
        $intermediate = "# intermediate upstream content`n"
        Push-Location $fx.Upstream
        try {
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $intermediate -NoNewline
            git add -A | Out-Null
            git commit -q -m "upstream intermediate"
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $fx.UpstreamScript -NoNewline
            git add -A | Out-Null
            git commit -q -m "upstream tip"
        } finally { Pop-Location }
        Push-Location $fx.Consumer
        try {
            git fetch sdlc.ai --quiet 2>$null | Out-Null
            Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value $intermediate -NoNewline
        } finally { Pop-Location }
        Invoke-MainTreeCleanup -RepoRoot $fx.Consumer -UpstreamRef 'sdlc.ai/main' -WarningVariable warns -WarningAction SilentlyContinue | Out-Null
        Test-Path -LiteralPath (Join-Path $fx.Consumer 'Pull-SDLC.ai.ps1') | Should -BeFalse
    }

    It 'does not warn "differs from upstream" when working file is byte-identical to a CRLF-stored upstream blob under autocrlf=true' {
        # Reproduces the autocrlf false-negative: upstream blob is stored with
        # raw CRLF bytes (because upstream was committed with autocrlf=false).
        # Consumer has autocrlf=true. The working-tree file has CRLF bytes
        # byte-identical to the stored blob. Without --no-filters, hash-object
        # normalises CRLF -> LF before hashing and produces a different hash,
        # causing a false "differs from upstream" warning.
        $root = $script:cleanupRoot
        $upstream = Join-Path $root 'upstream'
        $consumer = Join-Path $root 'consumer'
        New-Item -ItemType Directory -Path $upstream -Force | Out-Null
        New-Item -ItemType Directory -Path $consumer -Force | Out-Null

        $crlfBytes = [byte[]](([System.Text.Encoding]::ASCII.GetBytes("# crlf upstream content`r`nWrite-Host 'hi'`r`n")))

        Push-Location $upstream
        try {
            git init -q -b main
            git config core.autocrlf false
            git config user.email u@u.u
            git config user.name u
            [System.IO.File]::WriteAllBytes((Join-Path $upstream 'Pull-SDLC.ai.ps1'), $crlfBytes)
            git add -A | Out-Null
            git commit -q -m "upstream crlf"
        } finally { Pop-Location }

        Push-Location $consumer
        try {
            git init -q -b main
            git config core.autocrlf true
            git config user.email c@c.c
            git config user.name c
            Set-Content -LiteralPath 'README.md' -Value 'r' -NoNewline
            git add -A | Out-Null
            git commit -q -m "seed"
            git remote add sdlc.ai $upstream
            git fetch sdlc.ai --quiet 2>$null | Out-Null
            # Write the CRLF working file (untracked) byte-identical to upstream blob.
            [System.IO.File]::WriteAllBytes((Join-Path $consumer 'Pull-SDLC.ai.ps1'), $crlfBytes)
        } finally { Pop-Location }

        Invoke-MainTreeCleanup -RepoRoot $consumer -UpstreamRef 'sdlc.ai/main' -WarningVariable warns -WarningAction SilentlyContinue | Out-Null

        # No "differs" warning, and the untracked-identical file was removed.
        ($warns | Out-String) | Should -Not -Match 'differ'
        Test-Path -LiteralPath (Join-Path $consumer 'Pull-SDLC.ai.ps1') | Should -BeFalse
    }
}

Describe 'Write-NextStepsBanner (issue #149)' {

    BeforeEach {
        $script:nbRoot = Join-Path $TestDrive ("nb-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:nbRoot -Force | Out-Null
        Push-Location $script:nbRoot
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
        } finally { Pop-Location }
    }

    It 'prints the banner on auto-bootstrap with a primary scaffolded file' {
        $out = Write-NextStepsBanner -RepoRoot $script:nbRoot -AnchorSource 'auto-bootstrap' -ScaffoldedFiles @('.github/instructions/project.instructions.md', 'README.md') 6>&1 | Out-String
        $out | Should -Match 'Next steps:'
        $out | Should -Match 'project\.instructions\.md'
        $out | Should -Match 'git add \.'
        $out | Should -Match 'git commit'
    }

    It 'prints the banner on explicit -Bootstrap as well' {
        $out = Write-NextStepsBanner -RepoRoot $script:nbRoot -AnchorSource 'bootstrap' -ScaffoldedFiles @() 6>&1 |
            Out-String
        $out | Should -Match 'Next steps:'
    }

    It 'is silent on steady-state sync (Source = state)' {
        $out = Write-NextStepsBanner -RepoRoot $script:nbRoot -AnchorSource 'state' -ScaffoldedFiles @() 6>&1 |
            Out-String
        $out | Should -BeNullOrEmpty
    }

    It 'is silent on grep-anchor sync (Source = grep)' {
        $out = Write-NextStepsBanner -RepoRoot $script:nbRoot -AnchorSource 'grep' -ScaffoldedFiles @() 6>&1 |
            Out-String
        $out | Should -BeNullOrEmpty
    }

    It 'shows the gh repo create hint when no origin is configured' {
        $out = Write-NextStepsBanner -RepoRoot $script:nbRoot -AnchorSource 'auto-bootstrap' -ScaffoldedFiles @() 6>&1 |
            Out-String
        $out | Should -Match 'gh repo create'
    }

    It 'hides the gh repo create hint when origin is configured' {
        Push-Location $script:nbRoot
        try { git remote add origin https://example.invalid/owner/repo.git } finally { Pop-Location }
        $out = Write-NextStepsBanner -RepoRoot $script:nbRoot -AnchorSource 'auto-bootstrap' -ScaffoldedFiles @() 6>&1 |
            Out-String
        $out | Should -Match 'Next steps:'
        $out | Should -Not -Match 'gh repo create'
    }

    It 'falls back to generic wording when project.instructions.md was not scaffolded' {
        $out = Write-NextStepsBanner -RepoRoot $script:nbRoot -AnchorSource 'auto-bootstrap' -ScaffoldedFiles @('README.md') 6>&1 | Out-String
        $out | Should -Match 'Review the scaffolded'
        $out | Should -Not -Match 'project\.instructions\.md'
    }
}

Describe 'Issue #148: bootstrap-on-main carve-out hygiene' {
    # End-to-end regression tests for the four findings raised by a user
    # who ran Pull-SDLC.ai.ps1 in a brand-new empty directory:
    #   F1: `.sdlc-ai-sync.json` could appear `modified` immediately after
    #       the sync commit (caused by CRLF newlines from ConvertTo-Json on
    #       Windows combined with a consumer `*.json text eol=lf` rule).
    #   F2: `Pull-SDLC.ai.ps1` and other meta scripts were left untracked
    #       (they were missing from $script:UpstreamManagedPaths).
    #   F3: `sync-manifest.json` was drift-prone documentation pretending
    #       to be the canonical source -- the script never read it.
    #   F4: Post-bootstrap message ("Open each file and fill in the
    #       sections, then commit them to your repo") was inaccurate and
    #       missing follow-up guidance for the fresh-init case.

    BeforeAll {
        function New-BootstrapOnMainFixture {
            <#
            .SYNOPSIS
                Builds a consumer in carve-out state (on main, no origin)
                next to a minimal upstream that ships the meta scripts that
                should be upstream-managed. Returns
                @{ Upstream; Consumer; UpstreamHead }.
            #>
            param([Parameter(Mandatory)][string]$Root)

            $upstream = Join-Path $Root 'upstream'
            $consumer = Join-Path $Root 'consumer'
            New-Item -ItemType Directory -Path $upstream -Force | Out-Null
            New-Item -ItemType Directory -Path $consumer -Force | Out-Null

            # Build the upstream repo with the bare minimum the bootstrap
            # exercises: CLAUDE.md plus the meta scripts.

            Push-Location $upstream
            try {
                git init -q -b main
                git config user.email u@u.u
                git config user.name u
                git config core.autocrlf false
                Set-Content -LiteralPath 'CLAUDE.md' -Value "upstream claude`n" -NoNewline
                # Meta scripts -- mirror real repo contents minimally.
                Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# upstream pull script`n" -NoNewline
                Set-Content -LiteralPath 'Cleanup-Worktree.ps1' -Value "# upstream cleanup`n" -NoNewline
                Set-Content -LiteralPath 'Consolidate-Specs.ps1' -Value "# upstream consolidate`n" -NoNewline
                Set-Content -LiteralPath 'Consolidate-Specs.Tests.ps1' -Value "# upstream consolidate tests`n" -NoNewline
                Set-Content -LiteralPath 'Pull-SDLC.ai.Tests.ps1' -Value "# upstream pull tests`n" -NoNewline
                Set-Content -LiteralPath 'run.ps1' -Value "# upstream runner`n" -NoNewline
                Set-Content -LiteralPath 'run.Tests.ps1' -Value "# upstream runner tests`n" -NoNewline
                git add -A | Out-Null
                git commit -q -m "upstream seed"
                $upstreamHead = (git rev-parse HEAD).Trim()
            } finally { Pop-Location }

            # Consumer: empty repo on main, no origin. The user's downloaded
            # copy of Pull-SDLC.ai.ps1 sits in the working tree untracked.
            Push-Location $consumer
            try {
                git init -q -b main
                git config user.email c@c.c
                git config user.name c
                # Force the autocrlf mode that caused F1 on the original
                # report so the regression repros cross-platform.
                git config core.autocrlf true
                Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# user-downloaded pull script`n" -NoNewline
                git remote add sdlc.ai $upstream
                git fetch sdlc.ai --quiet 2>$null | Out-Null
            } finally { Pop-Location }

            return @{
                Upstream     = $upstream
                Consumer     = $consumer
                UpstreamHead = $upstreamHead
            }
        }
    }

    BeforeEach {
        $script:carveRoot = Join-Path $TestDrive ("carve-" + [guid]::NewGuid().ToString('N'))
    }

    It 'F1: .sdlc-ai-sync.json is written with LF-only line endings (avoids phantom `modified` status under autocrlf=true + any downstream `*.json eol=lf` rule)' {
        # The user-reported symptom (`modified: .sdlc-ai-sync.json` after
        # commit) is autocrlf/env-dependent and not reliably reproducible in
        # CI. The root-cause cure -- and the one we CAN test deterministically
        # -- is: write the state file with LF-only endings so it matches any
        # `*.json text eol=lf` rule a consumer's `.gitattributes` may declare
        # (typically generated by `Initialize-GitDefaults.ps1`).
        # On Windows, ConvertTo-Json emits CRLF, which combined with
        # eol=lf produces a phantom "modified" status under some autocrlf
        # settings. LF-only output avoids the mismatch entirely.
        $probe = Join-Path $TestDrive ("f1-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $probe -Force | Out-Null
        Set-SdlcSyncState -RepoRoot $probe -Remote 'sdlc.ai' -Ref 'main' -Commit 'deadbeefcafe'
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $probe '.sdlc-ai-sync.json'))
        $crCount = @($bytes | Where-Object { $_ -eq 13 }).Count
        $crCount | Should -Be 0 -Because "the state file must be LF-only so consumer `.gitattributes` rules like `*.json text eol=lf` cannot mark it modified"
    }

    It 'F2: tracks the meta scripts but not their suites after fresh bootstrap' {
        $fx = New-BootstrapOnMainFixture -Root $script:carveRoot
        Push-Location $fx.Consumer
        try {
            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -CommitOnMain
            $rc | Should -Be 0
            $tracked = git ls-files
            $tracked | Should -Contain 'Pull-SDLC.ai.ps1' -Because 'the downloaded bootstrap script must end up tracked, not untracked'
            $tracked | Should -Contain 'Cleanup-Worktree.ps1'
            $tracked | Should -Contain 'Consolidate-Specs.ps1'
            # The suites are upstream-private as of issue #409 -- they test this
            # repo's own tooling, so a consumer never receives them.
            $tracked | Should -Not -Contain 'Pull-SDLC.ai.Tests.ps1'
            $tracked | Should -Not -Contain 'Consolidate-Specs.Tests.ps1'
            $tracked | Should -Not -Contain 'Cleanup-Worktree.Tests.ps1'
            $tracked | Should -Not -Contain 'Start-IssueAgent.Tests.ps1'
            $tracked | Should -Contain 'run.ps1' -Because 'run.ps1 is upstream-managed as of issue #462, so a fresh bootstrap delivers and commits it like any other managed script'
            $tracked | Should -Not -Contain 'run.Tests.ps1' -Because 'run.Tests.ps1 is consumer-owned (issue #222), scaffolded untracked like run.ps1'
            $tracked | Should -Not -Contain 'Consolidate-Tasks.ps1' -Because 'the legacy script name was renamed and must not be re-introduced'
            $tracked | Should -Not -Contain 'Consolidate-Tasks.Tests.ps1'
        } finally { Pop-Location }
    }

    It 'F2: drift guard catches local edits to managed meta scripts (regression: ensures Pull-SDLC.ai.ps1 is a managed path)' {
        Test-IsUpstreamManagedPath -Path 'Pull-SDLC.ai.ps1' | Should -BeTrue
        Test-IsUpstreamManagedPath -Path 'Cleanup-Worktree.ps1' | Should -BeTrue
        Test-IsUpstreamManagedPath -Path 'Consolidate-Specs.ps1' | Should -BeTrue
        # The suites are upstream-private as of issue #409, so they are neither
        # managed nor drift-gated -- they never reach a consumer to drift.
        Test-IsUpstreamManagedPath -Path 'Consolidate-Specs.Tests.ps1' | Should -BeFalse
        Test-IsUpstreamManagedPath -Path 'Pull-SDLC.ai.Tests.ps1' | Should -BeFalse
        Test-IsUpstreamPrivatePath -Path 'Consolidate-Specs.Tests.ps1' | Should -BeTrue
        Test-IsUpstreamPrivatePath -Path 'Pull-SDLC.ai.Tests.ps1' | Should -BeTrue
        # run.Tests.ps1 and copilot-setup-steps.yml stay consumer-owned
        # (issue #222): scaffolded once then always-local, never drift-gated.
        Test-IsUpstreamManagedPath -Path 'run.Tests.ps1' | Should -BeFalse
        Test-IsUpstreamManagedPath -Path '.github/workflows/copilot-setup-steps.yml' | Should -BeFalse
        Test-IsAlwaysLocalPath -Path 'run.Tests.ps1' | Should -BeTrue
        Test-IsAlwaysLocalPath -Path '.github/workflows/copilot-setup-steps.yml' | Should -BeTrue
        # run.ps1 moved to managed in issue #462 -- it IS drift-gated now, but
        # yields to a consumer's change rather than aborting the sync.
        Test-IsUpstreamManagedPath -Path 'run.ps1' | Should -BeTrue
        Test-IsAlwaysLocalPath -Path 'run.ps1' | Should -BeFalse
        # All other .github/workflows/* remain consumer-owned too.
        Test-IsUpstreamManagedPath -Path '.github/workflows/validate-instructions.yml' | Should -BeFalse
        Test-IsUpstreamManagedPath -Path '.github/workflows/ci.yml' | Should -BeFalse
        # The retired filename stays managed so the rename/delete replays into
        # consumer trees on their next sync (orphan cleanup). Dropping it would
        # leave every consumer with a stale Consolidate-Tasks.ps1.
        Test-IsUpstreamManagedPath -Path 'Consolidate-Tasks.ps1' | Should -BeTrue
        # The retired SUITE is private now, not managed (issue #409). It was
        # kept managed so the #184 rename's delete would replay; making it
        # private means a consumer that still holds it keeps it, because
        # Get-UpstreamPrivatePruneOps deliberately does not cover the repo root.
        # The one-time manual sweep is what removes it -- CopyToGooglePhotos
        # was already done by hand in a222d23. The retired SCRIPT above stays
        # managed, so its delete still replays.
        Test-IsUpstreamManagedPath -Path 'Consolidate-Tasks.Tests.ps1' | Should -BeFalse
        Test-IsUpstreamPrivatePath -Path 'Consolidate-Tasks.Tests.ps1' | Should -BeTrue
    }

    It 'F3: sync-manifest.json is not present in the upstream tree (deleted)' {
        $upstreamRoot = Resolve-Path (Join-Path $PSScriptRoot '.') | Select-Object -ExpandProperty Path
        Test-Path -LiteralPath (Join-Path $upstreamRoot 'sync-manifest.json') | Should -BeFalse -Because 'sync-manifest.json was drift-prone documentation and has been deleted in favor of the script-level lists.'
    }
}



# --- Issue #169: SSH-on-443 drift nudge removed -------------------------------

Describe 'Pull-SDLC.ai.ps1 post-sync output' {
    It 'does not invoke the SSH-on-443 drift nudge at the end of the script' {
        # Issue #169: a per-repo sync script must not lobby users to mutate
        # machine-wide SSH/git/gh configuration on every run. The opt-in
        # -SetupGitHubSsh switch remains for users who want it.
        $scriptPath = Join-Path $PSScriptRoot 'Pull-SDLC.ai.ps1'
        $scriptText = Get-Content -LiteralPath $scriptPath -Raw
        $scriptText | Should -Not -Match 'Write-GitHubSshNudge'
        $scriptText | Should -Not -Match 'Test-GitHubSshDrift'
    }
}

# --- Issue #164: GitHub SSH-on-443 setup --------------------------------------

Describe 'Test-IsCiEnvironment' {
    BeforeEach {
        Remove-Item Env:CI -ErrorAction SilentlyContinue
        Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue
        Remove-Item Env:TF_BUILD -ErrorAction SilentlyContinue
    }
    AfterEach {
        Remove-Item Env:CI -ErrorAction SilentlyContinue
        Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue
        Remove-Item Env:TF_BUILD -ErrorAction SilentlyContinue
    }
    It 'returns $false when no CI variables set' {
        Test-IsCiEnvironment | Should -BeFalse
    }
    It 'returns $true when $env:CI is set' {
        $env:CI = '1'
        Test-IsCiEnvironment | Should -BeTrue
    }
    It 'returns $true when $env:GITHUB_ACTIONS is set' {
        $env:GITHUB_ACTIONS = 'true'
        Test-IsCiEnvironment | Should -BeTrue
    }
}

Describe 'Add-GitConfigValueIfMissing' {
    It 'does not call git config --add when the value is already present' {
        Mock -CommandName Get-GitConfigAllValues -MockWith { @('https://github.com/') }
        Mock -CommandName git -MockWith { }
        $result = Add-GitConfigValueIfMissing -Key 'url.git@ssh.github.com:.insteadOf' -Value 'https://github.com/'
        $result | Should -BeFalse
        Should -Invoke -CommandName git -Times 0 -Exactly
    }
    It 'calls git config --add when the value is missing' {
        Mock -CommandName Get-GitConfigAllValues -MockWith { @() }
        Mock -CommandName git -MockWith { }
        $result = Add-GitConfigValueIfMissing -Key 'url.git@ssh.github.com:.insteadOf' -Value 'https://github.com/'
        $result | Should -BeTrue
        Should -Invoke -CommandName git -ParameterFilter {
            ($args -contains 'config') -and ($args -contains '--add')
        } -Times 1
    }
}

Describe 'Invoke-PullSDLC when upstream cannot be read (issue #697)' {
    # A sync that reads nothing must not say "Already up to date" and exit 0:
    # the caller would believe that the repository has the current rules.
    BeforeEach {
        $script:unreadRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:unreadConsumer = Join-Path $script:unreadRoot 'consumer'
        New-Item -ItemType Directory -Path $script:unreadConsumer -Force | Out-Null
        Push-Location $script:unreadConsumer
        try {
            git init -q -b feature .
            git config user.email c@c.c
            git config user.name c
            git commit -q --allow-empty -m 'consumer seed'
        }
        finally { Pop-Location }
        $script:unreadArgs = @{
            RepoRoot = $script:unreadConsumer; Bootstrap = $true; NoPrompt = $true; NoAutoWorktree = $true
            RemoteUrl = (Join-Path $script:unreadRoot 'missing.git')
            ErrorVariable = 'problems'; ErrorAction = 'SilentlyContinue'; WarningAction = 'SilentlyContinue'
        }
    }

    It 'fails, names the remote and writes no files when the fetch fails' {
        $syncArgs = $script:unreadArgs
        $rc = Invoke-PullSDLC @syncArgs

        $rc | Should -Be 8
        "$problems" | Should -Match 'could not fetch'
        "$problems" | Should -Match ([regex]::Escape($script:unreadArgs.RemoteUrl))
        git -C $script:unreadConsumer status --porcelain | Should -BeNullOrEmpty
    }

    It 'fails the same way from the protected branch, and leaves no scratch worktree' {
        # There the sync runs in .worktrees/sdlc-sync, with the same -RemoteUrl.
        $origin = Join-Path $script:unreadRoot 'origin.git'
        git init -q --bare -b main $origin
        git -C $script:unreadConsumer branch -m main
        git -C $script:unreadConsumer remote add origin $origin
        git -C $script:unreadConsumer push -q origin main
        $syncArgs = $script:unreadArgs
        $syncArgs.Remove('NoAutoWorktree')

        $rc = Invoke-PullSDLC @syncArgs -NoAutoPR

        $rc | Should -Be 8
        git -C $script:unreadConsumer remote get-url sdlc.ai | Should -Be $syncArgs.RemoteUrl
        Join-Path $script:unreadConsumer '.worktrees/sdlc-sync' | Should -Not -Exist
        git -C $script:unreadConsumer branch --list 'chore/sdlc-sync' | Should -BeNullOrEmpty
    }

    It 'fails when upstream has no branch of that name' {
        $upstream = Join-Path $script:unreadRoot 'upstream'
        git init -q -b other $upstream
        git -C $upstream -c user.email=u@u.u -c user.name=u commit -q --allow-empty -m 'upstream seed'
        $syncArgs = $script:unreadArgs
        $syncArgs.RemoteUrl = $upstream

        $rc = Invoke-PullSDLC @syncArgs

        $rc | Should -Be 8
        "$problems" | Should -Match 'sdlc\.ai/main'
    }

    It 'fails under -NoFetch when upstream was never fetched' {
        $syncArgs = $script:unreadArgs
        $rc = Invoke-PullSDLC @syncArgs -NoFetch

        $rc | Should -Be 8
        "$problems" | Should -Match 'sdlc\.ai/main'
    }
}

Describe 'The bootstrap prompt without console input (issue #697)' {
    It 'stops, names -Bootstrap and leaves the existing files alone' {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $upstream = Join-Path $root 'upstream'; $consumer = Join-Path $root 'consumer'
        foreach ($dir in $upstream, $consumer) {
            git init -q -b main $dir
            Set-Content -LiteralPath (Join-Path $dir 'CLAUDE.md') -Value "rules of $(Split-Path -Leaf $dir)"
            git -C $dir add -A
            git -C $dir -c user.email=t@t.t -c user.name=t commit -q -m seed
        }
        git -C $consumer checkout -q -b feature
        $sync = "Set-Location '$consumer'; & '$(Join-Path $PSScriptRoot 'Pull-SDLC.ai.ps1')' -RemoteUrl '$upstream' -NoAutoWorktree -NoSelfUpdate; exit `$LASTEXITCODE"

        $output = ($null | & pwsh -NoProfile -Command $sync 2>&1 | ForEach-Object { "$_" }) -join ' '

        $LASTEXITCODE | Should -Not -Be 0
        $output | Should -Match 'no console input'
        $output | Should -Match '-Bootstrap'
        Get-Content -LiteralPath (Join-Path $consumer 'CLAUDE.md') | Should -Be 'rules of consumer'
    }
}

Describe 'Invoke-SetupGitHubSsh' -Skip:(-not $IsWindows) {
    BeforeEach {
        $script:gitCalls = New-Object System.Collections.Generic.List[string]
        $script:ghCalls = New-Object System.Collections.Generic.List[string]
        $script:keyPath = Join-Path $TestDrive 'id_ed25519'
        Mock -CommandName Get-GitHubSshKeyPath -MockWith { $script:keyPath }
        # Pretend key already exists so ssh-keygen is not invoked.
        New-Item -ItemType File -Path $script:keyPath -Force | Out-Null
        Set-Content -LiteralPath "$script:keyPath.pub" -Value 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIabcdefghijklmnopqrstuvwxyz0123456789 user@host'
        Mock -CommandName Get-Service -MockWith {
            [pscustomobject]@{ Status = 'Running'; StartType = 'Automatic'; Name = 'ssh-agent' }
        } -ParameterFilter { $Name -eq 'ssh-agent' }
        Mock -CommandName Set-Service -MockWith { }
        Mock -CommandName Start-Service -MockWith { }
        Mock -CommandName ssh-add -MockWith { } -ErrorAction SilentlyContinue
        Mock -CommandName ssh-keygen -MockWith { } -ErrorAction SilentlyContinue
        Mock -CommandName Test-GhInstalled -MockWith { $true }
        Mock -CommandName Get-GhGitProtocol -MockWith { 'ssh' }
        Mock -CommandName Get-GitConfigAllValues -MockWith {
            param($Key)
            switch ($Key) {
                'url.git@ssh.github.com:.insteadOf' { return @('https://github.com/', 'git@github.com:') }
                'url.ssh://git@ssh.github.com:443/.insteadOf' { return @('ssh://git@github.com/') }
                'url.git@ssh.github.com:.pushInsteadOf' { return @() }
                default { return @() }
            }
        }
        Mock -CommandName git -MockWith { $script:gitCalls.Add(($args -join ' ')) }
        Mock -CommandName gh -MockWith { $script:ghCalls.Add(($args -join ' ')) }
    }

    It 'is idempotent: no git config --add or gh config set when everything is configured' {
        Invoke-SetupGitHubSsh -SkipKeyUpload | Out-Null
        ($script:gitCalls | Where-Object { $_ -match '--add' }) | Should -BeNullOrEmpty
        ($script:ghCalls  | Where-Object { $_ -match 'config set' }) | Should -BeNullOrEmpty
    }

    It '-SkipKeyUpload does NOT call gh ssh-key add' {
        Invoke-SetupGitHubSsh -SkipKeyUpload | Out-Null
        ($script:ghCalls | Where-Object { $_ -match 'ssh-key add' }) | Should -BeNullOrEmpty
    }

    It 'removes legacy pushInsteadOf https://github.com/ when present' {
        Mock -CommandName Get-GitConfigAllValues -MockWith {
            param($Key)
            switch ($Key) {
                'url.git@ssh.github.com:.insteadOf' { return @('https://github.com/', 'git@github.com:') }
                'url.ssh://git@ssh.github.com:443/.insteadOf' { return @('ssh://git@github.com/') }
                'url.git@ssh.github.com:.pushInsteadOf' { return @('https://github.com/') }
                default { return @() }
            }
        }
        Invoke-SetupGitHubSsh -SkipKeyUpload | Out-Null
        ($script:gitCalls | Where-Object { $_ -match 'unset-all.*pushInsteadOf' }) | Should -Not -BeNullOrEmpty
    }

    It 'removes only the legacy value and keeps other pushInsteadOf values' {
        Mock -CommandName Get-GitConfigAllValues -MockWith {
            param($Key)
            switch ($Key) {
                'url.git@ssh.github.com:.pushInsteadOf' { return @('https://github.com/', 'https://example.com/mine/') }
                default { return @() }
            }
        }
        Invoke-SetupGitHubSsh -SkipKeyUpload | Out-Null
        $unset = @($script:gitCalls | Where-Object { $_ -match 'unset-all' })
        $unset.Count | Should -Be 1
        $unset[0] | Should -Match ([regex]::Escape('pushInsteadOf ^https://github\.com/$') + '$')
    }

    It 'adds missing url.insteadOf entries without duplicating existing ones' {
        Mock -CommandName Get-GitConfigAllValues -MockWith {
            param($Key)
            switch ($Key) {
                # Only the https value present; git@ value is missing
                'url.git@ssh.github.com:.insteadOf' { return @('https://github.com/') }
                'url.ssh://git@ssh.github.com:443/.insteadOf' { return @('ssh://git@github.com/') }
                default { return @() }
            }
        }
        Invoke-SetupGitHubSsh -SkipKeyUpload | Out-Null
        $addCalls = @($script:gitCalls | Where-Object { $_ -match '--add' })
        # The missing 'git@github.com:' value MUST be added.
        ($addCalls | Where-Object { $_ -match '\bgit@github\.com:$' }) | Should -Not -BeNullOrEmpty
        # The already-present https value must NOT be re-added.
        ($addCalls | Where-Object { $_ -match '\bhttps://github\.com/$' }) | Should -BeNullOrEmpty
    }
}

Describe 'Test-LocalDriftOnManagedPaths (issue #178: EOL false positive)' {
    BeforeEach {
        $script:driftRepo = Join-Path ([System.IO.Path]::GetTempPath()) ("drift-eol-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:driftRepo | Out-Null
        Push-Location $script:driftRepo
        git init -q -b main
        git config user.email 't@t.t'
        git config user.name 't'
        # Disable autocrlf so the test controls blob bytes deterministically.
        git config core.autocrlf false
    }

    AfterEach {
        Pop-Location
        Remove-Item -Recurse -Force -LiteralPath $script:driftRepo -ErrorAction SilentlyContinue
    }

    It 'does NOT report drift when HEAD differs from the anchor only by CRLF/LF line endings' {
        # Anchor commit: managed file stored with LF (the upstream form).
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo 'CLAUDE.md'), "line one`nline two`n")
        git add -A | Out-Null
        git commit -q -m 'anchor (LF)'
        $anchor = (git rev-parse HEAD).Trim()
        # HEAD commit: identical content re-committed with CRLF (a Windows consumer).
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo 'CLAUDE.md'), "line one`r`nline two`r`n")
        git add -A | Out-Null
        git commit -q -m 'consumer sync (CRLF)'

        # Sanity: the raw blob SHAs really do differ (otherwise the test is vacuous).
        (git rev-parse "HEAD:CLAUDE.md").Trim() | Should -Not -Be (git rev-parse "${anchor}:CLAUDE.md").Trim()

        $drift = @(Test-LocalDriftOnManagedPaths -Anchor $anchor -ManagedPaths 'CLAUDE.md' -RepoRoot $script:driftRepo)
        $drift.Count | Should -Be 0
    }

    It 'reports drift when HEAD has a genuine content change beyond line endings' {
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo 'CLAUDE.md'), "line one`nline two`n")
        git add -A | Out-Null
        git commit -q -m 'anchor'
        $anchor = (git rev-parse HEAD).Trim()
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo 'CLAUDE.md'), "line one`nEDITED line two`n")
        git add -A | Out-Null
        git commit -q -m 'real local edit'

        $drift = @(Test-LocalDriftOnManagedPaths -Anchor $anchor -ManagedPaths 'CLAUDE.md' -RepoRoot $script:driftRepo)
        $drift.Count | Should -Be 1
        $drift[0].Path | Should -Be 'CLAUDE.md'
    }

    It 'reports drift for an upstream-deleted file the consumer still has committed' {
        # Anchor does NOT contain CLAUDE.md (simulates a file deleted upstream).
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo 'README.txt'), "seed`n")
        git add -A | Out-Null
        git commit -q -m 'anchor without managed file'
        $anchor = (git rev-parse HEAD).Trim()
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo 'CLAUDE.md'), "orphaned content`n")
        git add -A | Out-Null
        git commit -q -m 'consumer still carries deleted file'

        $drift = @(Test-LocalDriftOnManagedPaths -Anchor $anchor -ManagedPaths 'CLAUDE.md' -RepoRoot $script:driftRepo)
        $drift.Count | Should -Be 1
        $drift[0].Path | Should -Be 'CLAUDE.md'
    }

    It 'DOES report drift for a locally-customized run.ps1 (issue #462 reclassification)' {
        # Under #222 run.ps1 was always-local, so the scan skipped it. It is
        # upstream-managed now, so the scan sees it -- and Invoke-PullSDLC is
        # what keeps the consumer unblocked, by yielding on that path rather
        # than aborting. This test covers the SCAN; the yielding is covered in
        # 'run.ps1 yields to a consumer change (issue #462)'.
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo 'run.ps1'), "# upstream runner`n")
        git add -A | Out-Null
        git commit -q -m 'anchor'
        $anchor = (git rev-parse HEAD).Trim()
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo 'run.ps1'), "# CONSUMER-CUSTOMIZED runner with extra behavior`n")
        git add -A | Out-Null
        git commit -q -m 'consumer customizes run.ps1'

        # Sanity: a genuine content change (not just EOL) -- otherwise vacuous.
        (git rev-parse "HEAD:run.ps1").Trim() | Should -Not -Be (git rev-parse "${anchor}:run.ps1").Trim()

        $drift = @(Test-LocalDriftOnManagedPaths -Anchor $anchor -ManagedPaths 'run.ps1' -RepoRoot $script:driftRepo)
        $drift.Count | Should -Be 1 -Because 'run.ps1 is upstream-managed as of issue #462, so the scan no longer skips it'
    }

    It 'does NOT report drift for a locally-customized .github/workflows/copilot-setup-steps.yml (consumer-owned, issue #222)' {
        New-Item -ItemType Directory -Path (Join-Path $script:driftRepo '.github/workflows') -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo '.github/workflows/copilot-setup-steps.yml'), "name: upstream setup`n")
        git add -A | Out-Null
        git commit -q -m 'anchor'
        $anchor = (git rev-parse HEAD).Trim()
        [System.IO.File]::WriteAllText((Join-Path $script:driftRepo '.github/workflows/copilot-setup-steps.yml'), "name: consumer-customized setup`n")
        git add -A | Out-Null
        git commit -q -m 'consumer customizes setup workflow'

        $drift = @(Test-LocalDriftOnManagedPaths -Anchor $anchor -ManagedPaths '.github/workflows/copilot-setup-steps.yml' -RepoRoot $script:driftRepo)
        $drift.Count | Should -Be 0 -Because 'copilot-setup-steps.yml is consumer-owned (always-local) and must never trip the drift gate (issue #222)'
    }
}


Describe 'Output stream assignment (issue #194)' {

    BeforeEach {
        $script:streamRoot = Join-Path $TestDrive ("stream-" + [guid]::NewGuid().ToString('N'))
    }

    # --- Category 1: fatal messages land on the error stream (rc preserved) ---

    It 'POLICY VIOLATION lands on the error stream and still returns rc=2' {
        $fx = New-DiffReplayFixture -Root $script:streamRoot `
            -Seed { 'anchor body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'upstream new body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        'consumer override' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'CLAUDE.md') -NoNewline
        Push-Location $fx.Consumer
        try { git add CLAUDE.md; git commit -q -m 'local edit to managed file' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -ErrorVariable streamErr 2>$null
        $rc | Should -Be 2
        ($streamErr -join "`n") | Should -Match 'POLICY VIOLATION'
    }

    It 'ABORT commit-context lands on the error stream and still returns rc=3' {
        $fx = New-DiffReplayFixture -Root $script:streamRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'b' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        '{"remote":"sdlc.ai","ref":"main","lastSyncCommit":"abc","syncedAt":"2026-01-01T00:00:00Z"}' |
            Out-File -Encoding utf8 -LiteralPath (Join-Path $fx.Consumer '.sdlc-ai-sync.json') -NoNewline
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git remote add origin https://example.invalid/owner/repo.git
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -NoAutoWorktree -ErrorVariable streamErr 2>$null
        $rc | Should -Be 3
        ($streamErr -join "`n") | Should -Match 'ABORT: cannot create sync commit'
    }

    It 'no git repo with -NoAutoInit lands on the error stream and still returns rc=5' {
        $empty = Join-Path $TestDrive ("nogit-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $empty -Force | Out-Null
        Push-Location $empty
        try {
            $rc = Invoke-PullSDLC -NoAutoInit -NoFetch -ErrorVariable streamErr 2>$null
        } finally { Pop-Location }
        $rc | Should -Be 5
        ($streamErr -join "`n") | Should -Match 'not inside a git repository'
    }

    # --- Category 2: non-fatal advisories land on the warning stream ---

    It 'the -Force overwrite advisory lands on the warning stream' {
        $fx = New-DiffReplayFixture -Root $script:streamRoot `
            -Seed { 'anchor body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'upstream new body' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        'consumer override' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'CLAUDE.md') -NoNewline
        Push-Location $fx.Consumer
        try { git add CLAUDE.md; git commit -q -m 'local edit to managed file' } finally { Pop-Location }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -Force -WarningVariable streamWarn -WarningAction SilentlyContinue
        $rc | Should -Be 0
        ($streamWarn -join "`n") | Should -Match '-Force in effect'
    }

    It 'Bootstrap declined lands on the warning stream and returns rc=1' {
        $fx = New-DiffReplayFixture -Root $script:streamRoot `
            -Seed { 'a' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        Mock -CommandName Resolve-SyncAnchor -MockWith { $null }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -WarningVariable streamWarn -WarningAction SilentlyContinue
        $rc | Should -Be 1
        ($streamWarn -join "`n") | Should -Match 'Bootstrap declined'
    }

    # --- Category 3: status/progress flow through Write-Information (not Write-Host) ---

    It 'sync status messages flow through Write-Information, not Write-Host' {
        $fx = New-DiffReplayFixture -Root $script:streamRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'aaa' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
            }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch -InformationVariable streamInfo 6>$null
        $rc | Should -Be 0

        $commitRec = $streamInfo | Where-Object { "$($_.MessageData)" -match 'Created sync commit' } | Select-Object -First 1
        $commitRec | Should -Not -BeNullOrEmpty
        # Must be a genuine Write-Information record, NOT Write-Host (which tags PSHOST).
        $commitRec.Tags | Should -Not -Contain 'PSHOST'

        $appliedRec = $streamInfo | Where-Object { "$($_.MessageData)" -match 'Applied 2 ops' } | Select-Object -First 1
        $appliedRec | Should -Not -BeNullOrEmpty
        $appliedRec.Tags | Should -Not -Contain 'PSHOST'
    }

    # --- Regression #196: blank-line separators dropped by the stream refactor ---

    It 'emits a blank-line separator immediately before the -WhatIf footer' {
        $fx = New-DiffReplayFixture -Root $script:streamRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; 'one' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline } `
            -Tweak { 'TWO' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -WhatIf -InformationVariable streamInfo 6>$null
        $rc | Should -Be 0

        $msgs = @($streamInfo | ForEach-Object { "$($_.MessageData)" })
        $idx = [array]::IndexOf($msgs, '-WhatIf specified; no changes written.')
        $idx | Should -BeGreaterThan 0
        $msgs[$idx - 1] | Should -Be ''
    }

    It 'emits a blank-line separator immediately before the up-to-date footer' {
        $fx = New-DiffReplayFixture -Root $script:streamRoot `
            -Seed { 'same' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.UpstreamHead
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -InformationVariable streamInfo 6>$null
        $rc | Should -Be 0

        $msgs = @($streamInfo | ForEach-Object { "$($_.MessageData)" })
        $idx = [array]::IndexOf($msgs, 'Already up to date.')
        $idx | Should -BeGreaterThan 0
        $msgs[$idx - 1] | Should -Be ''
    }
}

Describe 'Test-IsUpstreamPrivatePath' {

    It 'is true for a Pester test file under .github/agents/tests/' {
        Test-IsUpstreamPrivatePath -Path '.github/agents/tests/dev-loop.Tests.ps1' | Should -BeTrue
    }

    It 'is true for a fixture under .github/agents/tests/fixtures/' {
        Test-IsUpstreamPrivatePath -Path '.github/agents/tests/fixtures/pii-planted.har' | Should -BeTrue
    }

    It 'is true for a tests directory nested under a named skill' {
        Test-IsUpstreamPrivatePath -Path '.github/skills/evidence-capture/tests/evidence.Tests.ps1' | Should -BeTrue
    }

    It 'is true for a fixtures directory nested under a named skill' {
        Test-IsUpstreamPrivatePath -Path '.github/skills/web-api-discovery/fixtures/bearer.har' | Should -BeTrue
    }

    It 'is false for a shipped agent definition' {
        Test-IsUpstreamPrivatePath -Path '.github/agents/dev-loop.agent.md' | Should -BeFalse
    }

    It 'is false for a shipped skill definition' {
        Test-IsUpstreamPrivatePath -Path '.github/skills/evidence-capture/SKILL.md' | Should -BeFalse
    }

    It 'is false for a managed instruction file' {
        Test-IsUpstreamPrivatePath -Path '.github/instructions/csharp.instructions.md' | Should -BeFalse
    }

    It 'is true for a tests directory under any .github subtree, not just agents/skills' {
        # Protection by omission from $script:UpstreamManagedPaths is not
        # enough: a maintainer who later adds a new .github subtree to the
        # manifest would silently start shipping this repo's own test files to
        # every consumer (issue #304).
        Test-IsUpstreamPrivatePath -Path '.github/ci/tests/PesterGate.Tests.ps1' | Should -BeTrue
    }

    It 'is true for a tests directory directly under .github/' {
        Test-IsUpstreamPrivatePath -Path '.github/tests/Something.Tests.ps1' | Should -BeTrue
    }

    It 'is true for a fixtures directory under any .github subtree' {
        Test-IsUpstreamPrivatePath -Path '.github/ci/fixtures/sample.json' | Should -BeTrue
    }

    It 'is true for a tests directory under .github/instructions/' {
        Test-IsUpstreamPrivatePath -Path '.github/instructions/tests/tdd-instructions-shape.Tests.ps1' |
            Should -BeTrue
    }

    It 'is false for a shipped script beside an upstream-private tests directory' {
        # The module ships nowhere, but only because it is absent from the
        # manifest -- the pattern itself must not claim it, or a future
        # deliberate decision to ship a .github subtree could not be expressed.
        Test-IsUpstreamPrivatePath -Path '.github/ci/PesterGate.psm1' | Should -BeFalse
    }

    It 'is false for a directory merely containing "tests" in its name' {
        Test-IsUpstreamPrivatePath -Path '.github/agents/mytests/foo.md' | Should -BeFalse
    }

    It 'is false for a consumer-owned project-* skill tests directory (always-local trumps)' {
        Test-IsUpstreamPrivatePath -Path '.github/skills/project-foo/tests/bar.Tests.ps1' | Should -BeFalse
    }

    It 'is false for a consumer-owned project-* skill fixtures directory (always-local trumps)' {
        Test-IsUpstreamPrivatePath -Path '.github/skills/project-foo/fixtures/sample.har' | Should -BeFalse
    }

    It 'tolerates a ./ prefix' {
        Test-IsUpstreamPrivatePath -Path './.github/agents/tests/foo.Tests.ps1' | Should -BeTrue
    }

    It 'is false for an empty path' {
        Test-IsUpstreamPrivatePath -Path '' | Should -BeFalse
    }
}

Describe 'Get-UpstreamOps upstream-private filtering' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("fxpriv-" + [guid]::NewGuid().ToString('N'))
    }

    It 'drops an A row for a newly added upstream-private test file but keeps a normal add' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/agents -Force | Out-Null; 'one' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline } `
            -Tweak {
                New-Item -ItemType Directory -Path .github/agents/tests -Force | Out-Null
                'normal' | Out-File -Encoding utf8 .github/agents/b.md -NoNewline
                'private test' | Out-File -Encoding utf8 .github/agents/tests/new.Tests.ps1 -NoNewline
            }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('.github/agents/','.github/skills/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -eq '.github/agents/b.md' }) | Should -Not -BeNullOrEmpty
        ($ops | Where-Object { $_.Path -eq '.github/agents/tests/new.Tests.ps1' }) | Should -BeNullOrEmpty
    }

    It 'drops an M row for a modified upstream-private fixture' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents/tests/fixtures -Force | Out-Null
                'v1 payload' | Out-File -Encoding utf8 .github/agents/tests/fixtures/bearer.har -NoNewline
            } `
            -Tweak { 'v2 payload with more content to sync' | Out-File -Encoding utf8 .github/agents/tests/fixtures/bearer.har -NoNewline }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('.github/agents/','.github/skills/') -RepoRoot $fx.Consumer
        ($ops | Where-Object { $_.Path -eq '.github/agents/tests/fixtures/bearer.har' }) | Should -BeNullOrEmpty
    }

    It 'keeps an add for a consumer-owned project-* skill tests file (never treated as upstream-private)' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path .github/skills -Force | Out-Null; 'anchor' | Out-File -Encoding utf8 .github/skills/keep.md -NoNewline } `
            -Tweak {
                New-Item -ItemType Directory -Path .github/skills/project-foo/tests -Force | Out-Null
                'proj test' | Out-File -Encoding utf8 .github/skills/project-foo/tests/bar.Tests.ps1 -NoNewline
            }
        $ops = Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('.github/agents/','.github/skills/') -RepoRoot $fx.Consumer
        # project-* is always-local, so Get-UpstreamOps drops it as always-local
        # (not because it is upstream-private). Assert it is not shipped either way.
        ($ops | Where-Object { $_.Path -eq '.github/skills/project-foo/tests/bar.Tests.ps1' }) | Should -BeNullOrEmpty
    }
}

Describe 'Get-UpstreamOps for a rename with one side that is not shipped (issue #697)' {
    # git reports one R row, so dropping the row also dropped the half that
    # consumers need: a new managed file never arrived, or an old one stayed.
    BeforeEach { $script:fixtureRoot = Join-Path $TestDrive ("fxhalf-" + [guid]::NewGuid().ToString('N')) }

    It 'renames <old> to <new>: only <op> <path>' -ForEach @(
        @{ old = '.github/skills/a/tests/guide.md'; new = '.github/skills/a/guide.md'; op = 'A'; path = '.github/skills/a/guide.md' }
        @{ old = '.github/skills/a/guide.md'; new = '.github/skills/a/tests/guide.md'; op = 'D'; path = '.github/skills/a/guide.md' }
        @{ old = '.github/skills/project-a/guide.md'; new = '.github/skills/a/guide.md'; op = 'A'; path = '.github/skills/a/guide.md' }
        @{ old = '.github/skills/a/guide.md'; new = '.github/skills/project-a/guide.md'; op = 'D'; path = '.github/skills/a/guide.md' }
    ) {
        $from = $old; $to = $new
        $body = "aaaaaaaa`nbbbbbbbb`ncccccccc`ndddddddd`neeeeeeee`n" * 4
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed { New-Item -ItemType Directory -Path (Split-Path $from) -Force | Out-Null; $body | Out-File -Encoding utf8 $from -NoNewline } `
            -Tweak { New-Item -ItemType Directory -Path (Split-Path $to) -Force | Out-Null; git mv $from $to }

        $ops = @(Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' -ManagedPaths @('.github/skills/') -RepoRoot $fx.Consumer)

        @($ops | ForEach-Object { "$($_.Op) $($_.Path)" }) | Should -Be @("$op $path")
    }
}

Describe 'Get-UpstreamPrivatePruneOps' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("fxprune-" + [guid]::NewGuid().ToString('N'))
    }

    It 'emits D ops for tracked upstream-private files and nothing else' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents/tests/fixtures -Force | Out-Null
                New-Item -ItemType Directory -Path .github/skills/evidence-capture/tests -Force | Out-Null
                New-Item -ItemType Directory -Path .github/skills/project-foo/tests -Force | Out-Null
                'agent' | Out-File -Encoding utf8 .github/agents/dev-loop.agent.md -NoNewline
                'test'  | Out-File -Encoding utf8 .github/agents/tests/foo.Tests.ps1 -NoNewline
                'har'   | Out-File -Encoding utf8 .github/agents/tests/fixtures/bar.har -NoNewline
                'skill' | Out-File -Encoding utf8 .github/skills/evidence-capture/SKILL.md -NoNewline
                'stest' | Out-File -Encoding utf8 .github/skills/evidence-capture/tests/baz.Tests.ps1 -NoNewline
                'keep'  | Out-File -Encoding utf8 .github/skills/project-foo/tests/keep.Tests.ps1 -NoNewline
            }
        $ops = @(Get-UpstreamPrivatePruneOps -RepoRoot $fx.Consumer)
        $pruned = $ops | ForEach-Object { $_.Path } | Sort-Object
        $ops | ForEach-Object { $_.Op } | Should -Not -Contain 'A'
        $pruned | Should -Be @(
            '.github/agents/tests/fixtures/bar.har',
            '.github/agents/tests/foo.Tests.ps1',
            '.github/skills/evidence-capture/tests/baz.Tests.ps1'
        )
    }

    It 'returns no ops when there are no upstream-private files present' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'agent' | Out-File -Encoding utf8 .github/agents/dev-loop.agent.md -NoNewline
            }
        @(Get-UpstreamPrivatePruneOps -RepoRoot $fx.Consumer).Count | Should -Be 0
    }

    It 'does not prune a consumer-owned project-* skill tests file' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/skills/project-foo/tests -Force | Out-Null
                'keep' | Out-File -Encoding utf8 .github/skills/project-foo/tests/keep.Tests.ps1 -NoNewline
            }
        @(Get-UpstreamPrivatePruneOps -RepoRoot $fx.Consumer).Count | Should -Be 0
    }

    It 'prunes an upstream-private file outside the agents and skills trees' {
        # The private-path rule spans all of .github/, but the inventory this
        # function walks was scoped to agents/ and skills/ only. A consumer that
        # received .github/instructions/tests/*.Tests.ps1 under the older rule
        # would keep it forever: never re-shipped, never deleted.
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/instructions/tests -Force | Out-Null
                New-Item -ItemType Directory -Path .github/ci/tests -Force | Out-Null
                'instr' | Out-File -Encoding utf8 .github/instructions/csharp.instructions.md -NoNewline
                'stale' | Out-File -Encoding utf8 .github/instructions/tests/shape.Tests.ps1 -NoNewline
                'gate'  | Out-File -Encoding utf8 .github/ci/tests/PesterGate.Tests.ps1 -NoNewline
            }

        $pruned = @(Get-UpstreamPrivatePruneOps -RepoRoot $fx.Consumer) |
            ForEach-Object { $_.Path } | Sort-Object

        $pruned | Should -Be @(
            '.github/ci/tests/PesterGate.Tests.ps1',
            '.github/instructions/tests/shape.Tests.ps1'
        )
    }

    It 'does not prune a shipped file that merely sits beside a private tests directory' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/instructions/tests -Force | Out-Null
                'instr' | Out-File -Encoding utf8 .github/instructions/csharp.instructions.md -NoNewline
                'stale' | Out-File -Encoding utf8 .github/instructions/tests/shape.Tests.ps1 -NoNewline
            }

        @(Get-UpstreamPrivatePruneOps -RepoRoot $fx.Consumer).Path |
            Should -Not -Contain '.github/instructions/csharp.instructions.md'
    }
}

Describe 'Invoke-PullSDLC prunes upstream-private paths from consumers' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("e2eprune-" + [guid]::NewGuid().ToString('N'))
    }

    It 'removes a stale upstream-private file from the consumer and never ships a new one' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents/tests -Force | Out-Null
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'agent one' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
                'stale private test' | Out-File -Encoding utf8 .github/agents/tests/stale.Tests.ps1 -NoNewline
            } `
            -Tweak {
                'agent one v2 with more content to sync downstream' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
                'brand new private test' | Out-File -Encoding utf8 .github/agents/tests/new.Tests.ps1 -NoNewline
            }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0
        # Stale upstream-private file pruned from the consumer working tree.
        Test-Path (Join-Path $fx.Consumer '.github/agents/tests/stale.Tests.ps1') | Should -BeFalse
        # New upstream-private file was never shipped.
        Test-Path (Join-Path $fx.Consumer '.github/agents/tests/new.Tests.ps1') | Should -BeFalse
        # Normal managed sync still applied.
        (Get-Content (Join-Path $fx.Consumer '.github/agents/a.md') -Raw).Trim() | Should -Match 'agent one v2'
        # The prune is committed (working tree clean under the managed path).
        Push-Location $fx.Consumer
        try {
            (git status --porcelain -- .github/agents) | Should -BeNullOrEmpty
        } finally { Pop-Location }
    }
}


Describe 'Invoke-PullSDLC syncs .githooks' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("githooks-" + [guid]::NewGuid().ToString('N'))
    }

    It 'replays a new upstream hook file into the consumer tree' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            } `
            -Tweak {
                New-Item -ItemType Directory -Path .githooks -Force | Out-Null
                'synced hook' | Out-File -Encoding utf8 .githooks/pre-commit -NoNewline
            }
        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0

        $hookPath = Join-Path $fx.Consumer '.githooks/pre-commit'
        Test-Path -LiteralPath $hookPath | Should -BeTrue
        (Get-Content -LiteralPath $hookPath -Raw).TrimEnd("`r", "`n") | Should -Be 'synced hook'

        Push-Location $fx.Consumer
        try {
            (git ls-tree -r --name-only HEAD) | Should -Contain '.githooks/pre-commit'
            (git status --porcelain -- .githooks) | Should -BeNullOrEmpty
        } finally { Pop-Location }
    }


    It 'does not block the sync commit when hooksPath is already active' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            } `
            -Tweak {
                New-Item -ItemType Directory -Path .githooks -Force | Out-Null
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot '.githooks/pre-commit') -Destination .githooks/pre-commit
                git add .githooks/pre-commit | Out-Null
                git update-index --chmod=+x .githooks/pre-commit
            }
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git branch -q -D chore/sdlc-sync 2>&1 | Out-Null
            Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
            git add .sdlc-ai-sync.json | Out-Null
            git commit -q -m 'seed state'
            git config core.hooksPath .githooks
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoAutoPR

        $rc | Should -Be 0
        Push-Location $fx.Consumer
        try {
            (git ls-tree -r --name-only chore/sdlc-sync) | Should -Contain '.githooks/pre-commit'
            $branch = (git -C (Join-Path $fx.Consumer '.worktrees/sdlc-sync') rev-parse --abbrev-ref HEAD).Trim()
            $branch | Should -Be 'chore/sdlc-sync'
        } finally { Pop-Location }
    }
}

Describe 'Invoke-PullSDLC no-op sync (issue #224)' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("noop-" + [guid]::NewGuid().ToString('N'))
    }

    It 'creates no commit and does not rewrite syncedAt when already at upstream head' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'aaa' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
            }

        # Consumer already sits on the upstream head. Stamp a deliberately stale
        # syncedAt so any gratuitous rewrite is detectable without sleeping.
        $statePath = Join-Path $fx.Consumer '.sdlc-ai-sync.json'
        $stale = '2000-01-01T00:00:00Z'
        $json = @"
{
  "remote": "sdlc.ai",
  "ref": "main",
  "lastSyncCommit": "$($fx.UpstreamHead)",
  "syncedAt": "$stale"
}
"@
        [System.IO.File]::WriteAllText($statePath, (($json -replace "`r`n", "`n") + "`n"), (New-Object System.Text.UTF8Encoding $false))
        Push-Location $fx.Consumer
        try {
            git add -A | Out-Null
            git commit -q -m 'seed state at upstream head'
            $before = (git rev-parse HEAD).Trim()
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0

        Push-Location $fx.Consumer
        try { $after = (git rev-parse HEAD).Trim() } finally { Pop-Location }
        $after | Should -Be $before -Because 'a zero-op sync must not manufacture a commit'

        (Get-Content $statePath -Raw) | Should -Match ([regex]::Escape($stale)) -Because 'syncedAt must not churn when nothing was synced'
    }
}

Describe 'Invoke-PullSDLC anchor-only sync (issue #235)' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("anchoronly-" + [guid]::NewGuid().ToString('N'))
    }

    It 'creates no commit when upstream moved but touched only carved-out paths' {
        # Upstream advances by one commit that edits ONLY consumer-owned files,
        # so the managed-path diff is empty even though anchor != head.
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'aaa' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
                # run.Tests.ps1, not run.ps1: run.ps1 became upstream-managed
                # in issue #462, so editing it upstream now DOES produce an op
                # and this fixture would no longer model a carved-out path.
                'runner tests v1' | Out-File -Encoding utf8 run.Tests.ps1 -NoNewline
            } `
            -Tweak {
                'runner tests v2' | Out-File -Encoding utf8 run.Tests.ps1 -NoNewline
            }

        $fx.AnchorSha | Should -Not -Be $fx.UpstreamHead -Because 'the fixture must model a moved upstream'

        $statePath = Join-Path $fx.Consumer '.sdlc-ai-sync.json'
        $stale = '2000-01-01T00:00:00Z'
        $json = @"
{
  "remote": "sdlc.ai",
  "ref": "main",
  "lastSyncCommit": "$($fx.AnchorSha)",
  "syncedAt": "$stale"
}
"@
        [System.IO.File]::WriteAllText($statePath, (($json -replace "`r`n", "`n") + "`n"), (New-Object System.Text.UTF8Encoding $false))
        Push-Location $fx.Consumer
        try {
            git add -A | Out-Null
            git commit -q -m 'seed state behind upstream head'
            $before = (git rev-parse HEAD).Trim()
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0

        Push-Location $fx.Consumer
        try { $after = (git rev-parse HEAD).Trim() } finally { Pop-Location }
        $after | Should -Be $before -Because 'an anchor-only bump must not manufacture a commit or PR'

        (Get-Content $statePath -Raw) | Should -Match ([regex]::Escape($stale)) -Because 'syncedAt must not churn when no managed file changed'
    }

    It 'still advances the anchor when real managed ops are replayed' {
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            } `
            -Tweak {
                'updated-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            }

        $statePath = Join-Path $fx.Consumer '.sdlc-ai-sync.json'
        $json = @"
{
  "remote": "sdlc.ai",
  "ref": "main",
  "lastSyncCommit": "$($fx.AnchorSha)",
  "syncedAt": "2000-01-01T00:00:00Z"
}
"@
        [System.IO.File]::WriteAllText($statePath, (($json -replace "`r`n", "`n") + "`n"), (New-Object System.Text.UTF8Encoding $false))
        Push-Location $fx.Consumer
        try {
            git add -A | Out-Null
            git commit -q -m 'seed state behind upstream head'
        } finally { Pop-Location }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
        $rc | Should -Be 0

        $state = Get-Content $statePath -Raw | ConvertFrom-Json
        $state.lastSyncCommit | Should -Be $fx.UpstreamHead -Because 'a real sync must record the new upstream head'
    }
}

Describe 'Invoke-PullSDLC scaffolds into the real checkout (issue #237)' {
    BeforeAll {
        $script:fixtureRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("sdlc-scaffold-root-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:fixtureRoot -Force | Out-Null
    }
    AfterAll {
        if ($script:fixtureRoot -and (Test-Path $script:fixtureRoot)) {
            Remove-Item -LiteralPath $script:fixtureRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # Builds an upstream that gains a consumer-owned same-name scaffold file
    # (docs/README.md) plus a real managed change, and a consumer sitting on
    # the protected branch so the auto-worktree path is taken.
    function global:New-ScaffoldFixture {
        param([Parameter(Mandatory)][string]$Base)
        $root = Join-Path $Base ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $fx = New-DiffReplayFixture -Root $root `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            } `
            -Tweak {
                New-Item -ItemType Directory -Path docs -Force | Out-Null
                'consumer first draft' | Out-File -Encoding utf8 docs/README.md -NoNewline
                'updated-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            }
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git branch -q -D chore/sdlc-sync 2>&1 | Out-Null
            $json = '{"remote":"sdlc.ai","ref":"main","lastSyncCommit":"' + $fx.AnchorSha + '","syncedAt":"2000-01-01T00:00:00Z"}'
            [System.IO.File]::WriteAllText((Join-Path $fx.Consumer '.sdlc-ai-sync.json'), $json + "`n", (New-Object System.Text.UTF8Encoding $false))
            git add -A | Out-Null
            git commit -q -m 'seed sync anchor'
        } finally { Pop-Location }
        return $fx
    }

    It 'writes scaffolded consumer-owned files into the checkout, not the sync worktree' {
        $fx = New-ScaffoldFixture -Base $script:fixtureRoot

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoAutoPR
        $rc | Should -Be 0

        $inCheckout = Join-Path $fx.Consumer 'docs/README.md'
        Test-Path -LiteralPath $inCheckout | Should -BeTrue -Because 'scaffolded files must reach the tree the user actually works in'
        (Get-Content -LiteralPath $inCheckout -Raw).TrimEnd("`r", "`n") | Should -Be 'consumer first draft'
    }

    It 'does not add scaffolded consumer-owned files to the sync commit' {
        $fx = New-ScaffoldFixture -Base $script:fixtureRoot

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoAutoPR
        $rc | Should -Be 0

        Push-Location $fx.Consumer
        try {
            $tracked = @(git ls-tree -r --name-only chore/sdlc-sync)
        } finally { Pop-Location }
        $tracked | Should -Not -Contain 'docs/README.md' -Because 'consumer-owned files stay out of the upstream sync commit'
    }
}


Describe 'Invoke-PullSDLC cleans up the scratch sync worktree (issue #240)' {
    BeforeAll {
        $script:fixtureRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("sdlc-scratch-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:fixtureRoot -Force | Out-Null
    }
    AfterAll {
        if ($script:fixtureRoot -and (Test-Path $script:fixtureRoot)) {
            Remove-Item -LiteralPath $script:fixtureRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # Consumer sits on the protected branch (so the auto-worktree path runs)
    # with its anchor already at upstream HEAD, so the sync is a pure no-op.
    function global:New-NoOpWorktreeFixture {
        param([Parameter(Mandatory)][string]$Base, [switch]$WithPendingOps)
        $root = Join-Path $Base ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $fx = New-DiffReplayFixture -Root $root `
            -Seed { 'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak { 'updated-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }

        # An anchor at UpstreamHead yields zero ops; at AnchorSha yields real ops.
        $anchor = if ($WithPendingOps) { $fx.AnchorSha } else { $fx.UpstreamHead }
        Push-Location $fx.Consumer
        try {
            git checkout -q main
            git branch -q -D chore/sdlc-sync 2>&1 | Out-Null
            if (-not $WithPendingOps) { 'updated-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline }
            $json = '{"remote":"sdlc.ai","ref":"main","lastSyncCommit":"' + $anchor + '","syncedAt":"2000-01-01T00:00:00Z"}'
            [System.IO.File]::WriteAllText((Join-Path $fx.Consumer '.sdlc-ai-sync.json'), $json + "`n", (New-Object System.Text.UTF8Encoding $false))
            git add -A | Out-Null
            git commit -q -m 'seed sync anchor'
        } finally { Pop-Location }
        return $fx
    }

    It 'removes the scratch worktree when the run produces no commit and no PR' {
        $fx = New-NoOpWorktreeFixture -Base $script:fixtureRoot

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoAutoPR
        $rc | Should -Be 0

        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        Test-Path -LiteralPath $wt | Should -BeFalse -Because 'a run that produced nothing must leave the repo as it found it'
    }

    It 'removes the local scratch branch when the run produces no commit and no PR' {
        $fx = New-NoOpWorktreeFixture -Base $script:fixtureRoot

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoAutoPR
        $rc | Should -Be 0

        Push-Location $fx.Consumer
        try { $branches = @(git branch --list chore/sdlc-sync) } finally { Pop-Location }
        $branches.Count | Should -Be 0 -Because 'the scratch branch has no reason to survive a no-op run'
    }

    It 'keeps the scratch worktree when the run actually commits' {
        $fx = New-NoOpWorktreeFixture -Base $script:fixtureRoot -WithPendingOps

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoAutoPR
        $rc | Should -Be 0

        $wt = Join-Path $fx.Consumer '.worktrees/sdlc-sync'
        Test-Path -LiteralPath $wt | Should -BeTrue -Because 'a productive run keeps the worktree so repeat syncs skip the full checkout'
    }
}


Describe 'Issue #263: Start-IssueAgent launcher reaches consumers' {
    # The launcher scripts were added to the upstream repo root in #256 but
    # never reached consuming projects: Get-UpstreamOps filters the upstream
    # diff by $script:UpstreamManagedPaths, so a root-level file absent from
    # that list is invisible to the sync. Same failure class as #148/F2.

    # start-issue-agent.sh was retired in issue #324. It stays on the managed
    # path list (see the Issue #324 Describe below) so its delete replays, but
    # it is no longer a file that must REACH consumers, so it is not listed here.
    # Start-IssueAgent.Tests.ps1 is NOT here as of issue #409: root-level
    # suites are upstream-private and deliberately reach no consumer. That it
    # is private is asserted by the 'Root-level *.Tests.ps1 are
    # upstream-private' Describe, not here.
    $script:launcherPaths = @(
        'Start-IssueAgent.ps1'
    )

    It 'treats <_> as upstream-managed' -ForEach $script:launcherPaths {
        Test-IsUpstreamManagedPath -Path $_ |
            Should -BeTrue -Because 'the sync only replays paths on the managed list'
    }

    It 'does not treat <_> as consumer-owned' -ForEach $script:launcherPaths {
        Test-IsAlwaysLocalPath -Path $_ |
            Should -BeFalse -Because 'the launcher is upstream-owned, unlike run.ps1 (issue #222)'
    }

    It 'keeps the launcher off the bootstrap meta-script list' {
        # $script:MetaScriptPaths is only for scripts the user downloads via
        # `iwr` to PERFORM the bootstrap; their presence must not be read as
        # "consumer already has managed content" (issue #152). The launcher is
        # not part of bootstrap, so it stays off that list.
        # Listed literally: the discovery-time $launcherPaths above is not in
        # scope during the run phase.
        $script:MetaScriptPaths | Should -Not -Contain 'Start-IssueAgent.ps1'
        $script:MetaScriptPaths | Should -Not -Contain 'Start-IssueAgent.Tests.ps1'
    }

    It 'keeps every bootstrap meta-script UNpaired with a test file (issues #399, #409)' {
        # The inverse of the #399 pairing rule, which #409 supersedes.
        #
        # #399 required each meta-script's suite to be on
        # $script:MetaScriptPaths, so a from-zero bootstrap would not read the
        # suite as "consumer already has managed content" and trip issue #152's
        # protective-overwrite prompt. #409 removes the suites from the shipping
        # lists entirely, which settles that concern more directly: a file that
        # never reaches a consumer cannot be present to be misread.
        #
        # The invariant that remains is the SUBSET one -- MetaScriptPaths must
        # contain only managed paths -- so a suite reappearing here would now be
        # a bug in the opposite direction.
        foreach ($meta in $script:MetaScriptPaths) {
            $meta | Should -Not -BeLike '*.Tests.ps1' -Because 'root suites are upstream-private and never reach a consumer (issue #409)'
            Test-IsUpstreamManagedPath -Path $meta |
                Should -BeTrue -Because 'MetaScriptPaths must stay a subset of UpstreamManagedPaths'
        }
    }

    It 'leaves every root-level script either upstream-managed or explicitly consumer-owned' {
        # Skipped pending the owner decision in issue #577: Install-GlobalSkills.ps1
        # is on neither list, and which list (or a third category) it belongs on
        # is that issue's call, not a test fix. Un-skipping this test is part of
        # #577's done criteria. Remove these two lines when #577 lands.
        Set-ItResult -Skipped -Because 'Install-GlobalSkills.ps1 is on neither list pending the owner decision in issue #577; un-skipping is part of #577''s done criteria'
        return

        # The generic regression net: any *.ps1 / *.sh added to the upstream
        # repo root must be a deliberate choice on one list or the other.
        # Without this, the next root script slips downstream unnoticed the
        # same way Start-IssueAgent.ps1 did.
        #
        # Upstream-only. This test file is itself upstream-managed, so it also
        # runs from a CONSUMER's repo root, where $PSScriptRoot holds that
        # project's own scripts (build.ps1, deploy.sh, ...). Those are on
        # neither list and correctly so -- asserting there would fail every
        # consumer that runs the suite. The check is meaningful only where the
        # manifest is authored. Test-IsUpstreamRepo matches on repo name, so it
        # holds across org renames, the ssh.github.com alias, and CI clones.
        # Evaluated in the body rather than a discovery-time -Skip: because the
        # script under test is dot-sourced in BeforeAll (run phase).
        $originUrl = (& git -C $PSScriptRoot remote get-url origin 2>$null)
        if (-not (Test-IsUpstreamRepo -RemoteUrl $originUrl)) {
            Set-ItResult -Skipped -Because 'this invariant only applies in the upstream repo, where the manifest is authored'
            return
        }

        # *.Tests.ps1 is excluded from the subject set (issue #409). This
        # guard's job is "no root script silently FAILS to reach consumers".
        # Root suites now deliberately do not reach them -- a third, legitimate
        # answer -- so folding them in would muddy what this asserts and weaken
        # it for the scripts it actually protects. That they are all private is
        # asserted separately, by the Describe below.
        $rootScripts = Get-ChildItem -LiteralPath $PSScriptRoot -File |
            Where-Object { $_.Extension -in '.ps1', '.sh' } |
            Where-Object { $_.Name -notlike '*.Tests.ps1' } |
            Select-Object -ExpandProperty Name

        $rootScripts | Should -Not -BeNullOrEmpty -Because 'the upstream repo root ships scripts'

        $orphans = @($rootScripts | Where-Object {
                -not (Test-IsUpstreamManagedPath -Path $_) -and
                -not (Test-IsAlwaysLocalPath -Path $_)
            })

        $orphans | Should -BeNullOrEmpty -Because @'
every root-level script must be on $script:UpstreamManagedPaths (replayed to
consumers) or $script:AlwaysLocalPaths (consumer-owned, e.g. run.ps1). A script
on neither list silently never reaches any consuming project.
'@
    }
}

Describe 'Issue #263: launcher reaches a consumer already anchored past its introduction' {
    # The delivery case that actually matters: consumers synced past the commit
    # that introduced the launcher (9fefd70) while it was still unmanaged. Their
    # anchor->tip diff shows no change for the file, so the diff-replay alone
    # never emits an add. The HEAD->tip reconcile pass (Invoke-PullSDLC) is what
    # closes the gap -- this test pins that behavior so the fix is not merely
    # correct for fresh consumers.

    BeforeAll {
        function New-LauncherRetroFixture {
            <#
            .SYNOPSIS
                Upstream ships the launcher at commit 1 and an unrelated change
                at commit 2. The consumer is anchored at commit 1 but its tree
                never received the launcher. Returns
                @{ Upstream; Consumer; LauncherCommit }.
            #>
            param([Parameter(Mandatory)][string]$Root)

            $upstream = Join-Path $Root 'upstream'
            $consumer = Join-Path $Root 'consumer'
            New-Item -ItemType Directory -Path $upstream -Force | Out-Null
            New-Item -ItemType Directory -Path $consumer -Force | Out-Null

            Push-Location $upstream
            try {
                git init -q -b main
                git config user.email u@u.u
                git config user.name u
                git config core.autocrlf false
                Set-Content -LiteralPath 'CLAUDE.md' -Value "upstream claude`n" -NoNewline
                Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# upstream pull script`n" -NoNewline
                git add -A | Out-Null
                git commit -q -m "upstream seed"

                # Commit 1: the launcher lands upstream (mirrors #256).
                Set-Content -LiteralPath 'Start-IssueAgent.ps1' -Value "# upstream launcher`n" -NoNewline
                Set-Content -LiteralPath 'Start-IssueAgent.Tests.ps1' -Value "# upstream launcher tests`n" -NoNewline
                git add -A | Out-Null
                git commit -q -m "feat(start-issue-agent): add launcher"
                $launcherCommit = (git rev-parse HEAD).Trim()

                # Commit 2: unrelated upstream movement after the anchor.
                Set-Content -LiteralPath 'CLAUDE.md' -Value "upstream claude v2`n" -NoNewline
                git add -A | Out-Null
                git commit -q -m "docs: tweak"
            } finally { Pop-Location }

            Push-Location $consumer
            try {
                git init -q -b main
                git config user.email c@c.c
                git config user.name c
                git config core.autocrlf false
                # The consumer holds the managed files as of commit 1 -- except
                # the launcher, which the sync never delivered.
                Set-Content -LiteralPath 'CLAUDE.md' -Value "upstream claude`n" -NoNewline
                Set-Content -LiteralPath 'Pull-SDLC.ai.ps1' -Value "# upstream pull script`n" -NoNewline
                Set-Content -LiteralPath $script:SdlcSyncStateFile `
                    -Value ("{`n  `"lastSyncCommit`": `"$launcherCommit`"`n}`n") -NoNewline
                git add -A | Out-Null
                git commit -q -m "chore: sync IntelliSDLC.ai"
                git remote add sdlc.ai $upstream
                git fetch sdlc.ai --quiet 2>$null | Out-Null
            } finally { Pop-Location }

            return @{
                Upstream       = $upstream
                Consumer       = $consumer
                LauncherCommit = $launcherCommit
            }
        }
    }

    BeforeEach {
        $script:retroRoot = Join-Path $TestDrive ("retro-" + [guid]::NewGuid().ToString('N'))
    }

    It 'delivers the launcher even though it predates the recorded anchor' {
        $fx = New-LauncherRetroFixture -Root $script:retroRoot
        Push-Location $fx.Consumer
        try {
            # Sanity: the anchor->tip diff genuinely does NOT carry the launcher,
            # so a pass would be meaningless without the reconcile pass.
            $windowOps = @(Get-UpstreamOps -Anchor $fx.LauncherCommit -Ref 'sdlc.ai/main' `
                    -ManagedPaths $script:UpstreamManagedPaths -RepoRoot $fx.Consumer)
            $windowOps.Path | Should -Not -Contain 'Start-IssueAgent.ps1' `
                -Because 'the launcher was added at or before the anchor'

            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -CommitOnMain
            $rc | Should -Be 0

            $tracked = git ls-files
            $tracked | Should -Contain 'Start-IssueAgent.ps1'
            $tracked | Should -Not -Contain 'Start-IssueAgent.Tests.ps1' -Because 'root suites are upstream-private as of issue #409'
        } finally { Pop-Location }
    }
}

Describe 'Issue #324: retiring start-issue-agent.sh replays the delete into consumers' {
    # The bash forwarder was deleted upstream in issue #324. Its absence from
    # THIS tree is not the behavior that matters: every consumer that already
    # synced holds a copy, and the only thing that removes one is a `D` op from
    # the diff-replay. Get-UpstreamOps filters the upstream diff by
    # $script:UpstreamManagedPaths, so the retired path must STAY on that list
    # -- exactly the contract Consolidate-Tasks.ps1 has carried since #184.
    # Dropping the entry in the same change that deletes the file would emit no
    # op at all and strand the orphan in every consuming project, silently and
    # permanently.

    BeforeEach {
        $script:retiredShRoot = Join-Path $TestDrive ("retired-sh-" + [guid]::NewGuid().ToString('N'))
    }

    It 'keeps the retired path on the managed list so a delete has a pathspec to travel through' {
        Test-IsUpstreamManagedPath -Path 'start-issue-agent.sh' |
            Should -BeTrue -Because 'Get-UpstreamOps only emits ops for paths it still manages'
    }

    It 'emits a D op for start-issue-agent.sh under the real managed-path list' {
        $fx = New-DiffReplayFixture -Root $script:retiredShRoot `
            -Seed {
                'baseline claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                '# upstream launcher' | Out-File -Encoding utf8 Start-IssueAgent.ps1 -NoNewline
                '# upstream launcher sh' | Out-File -Encoding utf8 start-issue-agent.sh -NoNewline
            } `
            -Tweak { Remove-Item start-issue-agent.sh }

        # The REAL manifest, not a hand-written pathspec: this is the assertion
        # that fails the moment the entry leaves $script:UpstreamManagedPaths.
        $ops = @(Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' `
                -ManagedPaths $script:UpstreamManagedPaths -RepoRoot $fx.Consumer)

        ($ops | Where-Object { $_.Op -eq 'D' -and $_.Path -eq 'start-issue-agent.sh' }) |
            Should -Not -BeNullOrEmpty -Because 'a consumer holding the forwarder must be told to delete it'
    }

    It 'deletes start-issue-agent.sh from a consumer tree that still holds it' {
        # End to end, through the real sync: the op list above is only half the
        # story -- this is the assertion that the consumer's working tree and
        # index actually lose the file.
        $fx = New-DiffReplayFixture -Root $script:retiredShRoot `
            -Seed {
                'baseline claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                '# upstream launcher' | Out-File -Encoding utf8 Start-IssueAgent.ps1 -NoNewline
                '# upstream launcher sh' | Out-File -Encoding utf8 start-issue-agent.sh -NoNewline
            } `
            -Tweak { Remove-Item start-issue-agent.sh }

        Push-Location $fx.Consumer
        try {
            Test-Path -LiteralPath 'start-issue-agent.sh' |
                Should -BeTrue -Because 'the fixture consumer starts out holding the forwarder'

            Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
            git add -A | Out-Null
            git commit -q -m 'record anchor'

            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoAutoPR
            $rc | Should -Be 0

            Test-Path -LiteralPath 'start-issue-agent.sh' |
                Should -BeFalse -Because 'the sync must remove the retired forwarder from the consumer working tree'
            @(git ls-files) | Should -Not -Contain 'start-issue-agent.sh' `
                -Because 'the delete must be committed, not just applied to the working tree'
        } finally { Pop-Location }
    }

    It 'no longer ships start-issue-agent.sh from the upstream tree' {
        # Upstream-only, for the same reason as the root-script net above: a
        # consumer repo may legitimately have a file by any name at its root.
        $originUrl = (& git -C $PSScriptRoot remote get-url origin 2>$null)
        if (-not (Test-IsUpstreamRepo -RemoteUrl $originUrl)) {
            Set-ItResult -Skipped -Because 'this invariant only applies in the upstream repo, where the launcher is authored'
            return
        }

        Test-Path -LiteralPath (Join-Path $PSScriptRoot 'start-issue-agent.sh') |
            Should -BeFalse -Because 'the bash forwarder was retired in issue #324'
    }
}

Describe 'Issue #498: the /next-issue and /wrap-up skills reach consumers, and nothing else under .claude/ does' {
    # Claude Code only surfaces a skill as a slash command from .claude/skills/,
    # which the sync never delivered. The two queue commands are shipped by
    # naming EXACTLY their directories: the rest of .claude/ -- settings,
    # hooks, and any skill the consumer wrote itself -- belongs to the consumer,
    # so a '.claude/' or '.claude/skills/' prefix would overwrite (or delete)
    # content nobody upstream owns.

    BeforeEach {
        $script:queueRoot = Join-Path $TestDrive ("queue-skills-" + [guid]::NewGuid().ToString('N'))
    }

    It 'treats <_> as upstream-managed' -ForEach @(
        '.claude/skills/next-issue/SKILL.md',
        '.claude/skills/wrap-up/SKILL.md'
    ) {
        Test-IsUpstreamManagedPath -Path $_ |
            Should -BeTrue -Because 'the sync only replays paths on the managed list'
    }

    It 'leaves <_> to the consumer' -ForEach @(
        '.claude/settings.json',
        '.claude/settings.local.json',
        '.claude/hooks/session-start.sh',
        '.claude/commands/deploy.md',
        '.claude/skills/deploy/SKILL.md',
        # Prefix boundary: a sibling whose name merely STARTS with a managed
        # skill's name is a different skill.
        '.claude/skills/next-issue-extended/SKILL.md',
        '.claude/skills/wrap-up2/SKILL.md'
    ) {
        Test-IsUpstreamManagedPath -Path $_ |
            Should -BeFalse -Because 'only the two queue skills are upstream-owned; the rest of .claude/ is the consumer''s'
    }

    It 'emits an add op for both skills and none for the rest of .claude/' {
        $fx = New-DiffReplayFixture -Root $script:queueRoot `
            -Seed { 'baseline claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak {
                foreach ($d in '.claude/skills/next-issue', '.claude/skills/wrap-up', '.claude/skills/deploy', '.claude/hooks') {
                    New-Item -ItemType Directory -Path $d -Force | Out-Null
                }
                'next' | Out-File -Encoding utf8 .claude/skills/next-issue/SKILL.md -NoNewline
                'wrap' | Out-File -Encoding utf8 .claude/skills/wrap-up/SKILL.md -NoNewline
                'upstream-only skill' | Out-File -Encoding utf8 .claude/skills/deploy/SKILL.md -NoNewline
                '{}' | Out-File -Encoding utf8 .claude/settings.json -NoNewline
                'echo hi' | Out-File -Encoding utf8 .claude/hooks/session-start.sh -NoNewline
            }

        # The REAL manifest: fails the moment either entry leaves it, or the
        # moment someone widens it to a '.claude/' prefix.
        $ops = @(Get-UpstreamOps -Anchor $fx.AnchorSha -Ref 'sdlc.ai/main' `
                -ManagedPaths $script:UpstreamManagedPaths -RepoRoot $fx.Consumer)
        $paths = @($ops | Where-Object { $_.Op -eq 'A' } | ForEach-Object { $_.Path })

        $paths | Should -Contain '.claude/skills/next-issue/SKILL.md'
        $paths | Should -Contain '.claude/skills/wrap-up/SKILL.md'
        @($paths | Where-Object { $_ -like '.claude/*' -and $_ -notlike '.claude/skills/next-issue/*' -and $_ -notlike '.claude/skills/wrap-up/*' }) |
            Should -BeNullOrEmpty -Because 'settings, hooks and other skills under .claude/ must never be replayed into a consumer'
    }

    It 'delivers both skills into a consumer tree and leaves its own .claude/ content alone' {
        $fx = New-DiffReplayFixture -Root $script:queueRoot `
            -Seed { 'baseline claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline } `
            -Tweak {
                foreach ($d in '.claude/skills/next-issue', '.claude/skills/wrap-up') {
                    New-Item -ItemType Directory -Path $d -Force | Out-Null
                }
                'next' | Out-File -Encoding utf8 .claude/skills/next-issue/SKILL.md -NoNewline
                'wrap' | Out-File -Encoding utf8 .claude/skills/wrap-up/SKILL.md -NoNewline
                'upstream settings' | Out-File -Encoding utf8 .claude/settings.json -NoNewline
            }

        Push-Location $fx.Consumer
        try {
            New-Item -ItemType Directory -Path .claude -Force | Out-Null
            'consumer settings' | Out-File -Encoding utf8 .claude/settings.json -NoNewline
            Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
            git add -A | Out-Null
            git commit -q -m 'record anchor; consumer owns its settings'

            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -NoAutoPR
            $rc | Should -Be 0

            $tracked = @(git ls-files)
            $tracked | Should -Contain '.claude/skills/next-issue/SKILL.md'
            $tracked | Should -Contain '.claude/skills/wrap-up/SKILL.md'
            Get-Content -Raw -LiteralPath .claude/settings.json |
                Should -Be 'consumer settings' -Because 'the consumer''s own Claude Code settings are never overwritten'
        } finally { Pop-Location }
    }
}

Describe 'Line endings (issue #274)' {

    It 'stores every tracked file with LF in the object database' {
        # Consumers replay upstream blobs byte-for-byte (Invoke-UpstreamOp writes
        # `git show` output with WriteAllBytes), so a CRLF-stored blob here lands
        # verbatim in their working tree and trips their own `text eol=lf` rules
        # on `git add` -- emitting "CRLF will be replaced by LF" on every sync.
        # `git ls-files --eol` reports the index encoding directly.
        Push-Location $PSScriptRoot
        try {
            $offenders = @(git ls-files --eol | Where-Object { $_ -match '^i/(crlf|mixed)' })
        } finally { Pop-Location }
        $offenders | Should -BeNullOrEmpty -Because 'the root .gitattributes pins `* text=auto eol=lf`; run `git add --renormalize .` if this fails'
    }
}

Describe 'Sync commit suppresses CRLF round-trip notices (issue #274)' {

    BeforeEach {
        $script:fixtureRoot = Join-Path $TestDrive ("crlf-" + [guid]::NewGuid().ToString('N'))
    }

    It 'does not print "CRLF will be replaced by LF" when staging a CRLF working file' {
        # Upstream stores CRLF (autocrlf=false, no attributes) -- the historical
        # state this repo shipped for years, and still reachable via any managed
        # path a consumer normalizes but upstream does not.
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                git config core.autocrlf false
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $PWD 'CLAUDE.md'), "line one`r`nline two`r`n")
                [System.IO.File]::WriteAllText((Join-Path $PWD '.github/agents/a.md'), "alpha`r`nbeta`r`n")
            } `
            -Tweak {
                [System.IO.File]::WriteAllText((Join-Path $PWD 'CLAUDE.md'), "line one`r`nline two`r`nline three`r`n")
            }

        # The consumer normalizes all text to LF -- the exact configuration that
        # makes git emit the round-trip notice when a CRLF working file is staged.
        # Note `text`, not `text=auto`: auto-detection deliberately preserves CRLF
        # for a file already stored CRLF in the index, so it would never warn.
        Push-Location $fx.Consumer
        try {
            [System.IO.File]::WriteAllText((Join-Path $PWD '.gitattributes'), "* text eol=lf`n")
            git add .gitattributes | Out-Null
            git commit -q -m 'consumer normalizes to LF'
        } finally { Pop-Location }

        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json | Out-Null; git commit -q -m 'seed state' } finally { Pop-Location }

        $output = (Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch *>&1) | Out-String

        $output | Should -Not -Match 'CRLF will be replaced by LF' -Because 'the round-trip notice is cosmetic noise in the sync output'
        # The suppression must not hide the sync itself.
        Push-Location $fx.Consumer
        try { (git log -1 --pretty=%s).Trim() | Should -Match '^chore: sync IntelliSDLC\.ai to' } finally { Pop-Location }
    }

    It 'respects a consumer that explicitly opted into core.safecrlf' {
        # `core.safecrlf=true` is a deliberate opt-in to *reject* irreversible
        # conversions. Blanket-forcing it to false would silently stage a file
        # the consumer asked git to refuse, so the suppression must stand down
        # whenever the consumer has expressed any preference.
        $fx = New-DiffReplayFixture -Root $script:fixtureRoot `
            -Seed {
                git config core.autocrlf false
                [System.IO.File]::WriteAllText((Join-Path $PWD 'CLAUDE.md'), "line one`r`nline two`r`n")
            } `
            -Tweak {
                [System.IO.File]::WriteAllText((Join-Path $PWD 'CLAUDE.md'), "line one`r`nline two`r`nline three`r`n")
            }

        Push-Location $fx.Consumer
        try {
            [System.IO.File]::WriteAllText((Join-Path $PWD '.gitattributes'), "* text eol=lf`n")
            git config core.safecrlf true
            git add .gitattributes | Out-Null
            git commit -q -m 'consumer opts into strict safecrlf'
        } finally { Pop-Location }

        Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
        Push-Location $fx.Consumer
        try { git add .sdlc-ai-sync.json | Out-Null; git commit -q -m 'seed state' } finally { Pop-Location }

        @(Get-SafeCrlfArg -RepoRoot $fx.Consumer) |
            Should -BeNullOrEmpty -Because 'an explicit core.safecrlf must never be overridden by the sync'

        # The upstream fixture leaves core.safecrlf unset, so the suppression
        # still applies there -- proving the guard discriminates rather than
        # disabling the feature outright.
        @(Get-SafeCrlfArg -RepoRoot $fx.Upstream) |
            Should -Be @('-c', 'core.safecrlf=false') -Because 'the unconfigured default is the noisy case worth suppressing'
    }
}

function global:New-LfsConsumerFixture {
    <#
    .SYNOPSIS
        Builds an upstream/consumer pair where the consumer has run
        `git lfs install` against core.hooksPath=.githooks/ and COMMITTED the
        four resulting hooks. Upstream ships only .githooks/pre-commit, which
        changes between the anchor and the tip so the sync has real work to do.
    .DESCRIPTION
        The hooks must be committed, not merely present: the deletes reported in
        issue #301 originate in the HEAD->tip reconcile pass, which diffs the
        consumer's HEAD tree against the upstream tip. Untracked files never
        appear in that diff, so a fixture that only drops them on disk would
        pass even with the bug present.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Root)

    $fx = New-DiffReplayFixture -Root $Root `
        -Seed {
            New-Item -ItemType Directory -Path .githooks -Force | Out-Null
            'guard hook v1' | Out-File -Encoding utf8 .githooks/pre-commit -NoNewline
        } `
        -Tweak {
            'guard hook v2' | Out-File -Encoding utf8 .githooks/pre-commit -NoNewline
        }

    Push-Location $fx.Consumer
    try {
        foreach ($h in @('post-checkout', 'post-commit', 'post-merge', 'pre-push')) {
            "#!/bin/sh - git lfs $h" | Out-File -Encoding utf8 (Join-Path '.githooks' $h) -NoNewline
        }
        git add -A | Out-Null
        git commit -q -m 'chore: git lfs install'
    } finally { Pop-Location }

    Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
    Push-Location $fx.Consumer
    try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

    return $fx
}

# Defined at file scope as globals, not inside the Describe: a variable assigned
# during Pester's DISCOVERY phase is visible to -ForEach but NOT to an It body,
# which runs later in a different scope (same trap the #256 launcher tests note).
# Globals survive both phases, so the list stays single-sourced.
$global:Lfs301HookPaths = @(
    '.githooks/post-checkout'
    '.githooks/post-commit'
    '.githooks/post-merge'
    '.githooks/pre-push'
)

# Hooks upstream actually authors -- these must keep syncing, or CLAUDE.md's
# core.hooksPath guidance promises automation that never arrives.
$global:Lfs301UpstreamHookPaths = @(
    '.githooks/pre-commit'
    '.githooks/check-dirty-primary-checkout'
)

Describe 'Issue #301: Git LFS hooks in .githooks/ are consumer-owned' {
    # `git lfs install` writes four hooks into whatever core.hooksPath points at.
    # The shared instructions tell consumers to point it at .githooks/, which is
    # an upstream-managed prefix -- so the sync either refused to run (drift
    # guard) or, under -Force, deleted them. Deleting pre-push silently stops
    # `git push` uploading LFS objects, leaving dangling pointers in every other
    # clone. Upstream ships no blob at any of these paths, so exempting them
    # forfeits nothing.

    It 'treats <_> as consumer-owned' -ForEach $global:Lfs301HookPaths {
        Test-IsAlwaysLocalPath -Path $_ |
            Should -BeTrue -Because 'git lfs install authors this file; upstream has no version of it'
    }

    It 'does not treat <_> as upstream-managed' -ForEach $global:Lfs301HookPaths {
        Test-IsUpstreamManagedPath -Path $_ |
            Should -BeFalse -Because 'always-local trumps the .githooks/ managed prefix'
    }

    It 'keeps <_> upstream-managed' -ForEach $global:Lfs301UpstreamHookPaths {
        Test-IsUpstreamManagedPath -Path $_ |
            Should -BeTrue -Because 'the workflow guard hooks must still reach consumers'
    }

    It 'matches LFS hook names exactly, not as a directory prefix' {
        # A '.githooks/' trailing-slash entry would exempt the guard hooks too.
        Test-IsAlwaysLocalPath -Path '.githooks/pre-push-custom' | Should -BeFalse
        Test-IsAlwaysLocalPath -Path '.githooks/post-merge-extra' | Should -BeFalse
        Test-IsAlwaysLocalPath -Path '.githooks/nested/pre-push' | Should -BeFalse
    }

    It 'never scaffolds an LFS hook into a consumer that does not use LFS' {
        # The exemption must be purely subtractive: no consumer without LFS
        # should gain a file from this change.
        foreach ($p in $global:Lfs301HookPaths) {
            $script:TemplateScaffoldMap.Values | Should -Not -Contain $p
            $script:TemplateScaffoldMap.Keys | Should -Not -Contain $p
        }
    }

    It 'ships no LFS hook blob in the upstream repo itself' {
        $originUrl = (& git -C $PSScriptRoot remote get-url origin 2>$null)
        if (-not (Test-IsUpstreamRepo -RemoteUrl $originUrl)) {
            Set-ItResult -Skipped -Because 'only meaningful where the manifest is authored'
            return
        }
        foreach ($p in $global:Lfs301HookPaths) {
            Test-Path -LiteralPath (Join-Path $PSScriptRoot $p) |
                Should -BeFalse -Because 'upstream must not author a file it declares consumer-owned'
        }
    }

    Context 'end-to-end against a consumer that ran git lfs install' {

        BeforeEach {
            $script:lfsRoot = Join-Path $TestDrive ('lfs-' + [guid]::NewGuid().ToString('N'))
        }

        It 'does not report the LFS hooks as local drift' {
            $fx = New-LfsConsumerFixture -Root $script:lfsRoot
            $drift = @(Test-LocalDriftOnManagedPaths -Anchor $fx.AnchorSha `
                    -ManagedPaths $script:UpstreamManagedPaths `
                    -UpstreamRef 'sdlc.ai/main' -RepoRoot $fx.Consumer)
            $driftPaths = @($drift | ForEach-Object { $_.Path })
            foreach ($p in $global:Lfs301HookPaths) {
                $driftPaths | Should -Not -Contain $p -Because 'a consumer-owned hook is not a policy violation'
            }
        }

        It 'emits no delete op for an LFS hook on the HEAD->tip reconcile pass' {
            $fx = New-LfsConsumerFixture -Root $script:lfsRoot
            $ops = @(Get-UpstreamOps -Anchor 'HEAD' -Ref 'sdlc.ai/main' `
                    -ManagedPaths $script:UpstreamManagedPaths -RepoRoot $fx.Consumer)
            $deletes = @($ops | Where-Object { $_.Op -eq 'D' } | ForEach-Object { $_.Path })
            foreach ($p in $global:Lfs301HookPaths) {
                $deletes | Should -Not -Contain $p -Because 'upstream has no version to replace it with'
            }
        }

        It 'leaves every LFS hook byte-identical after a -Force sync' {
            $fx = New-LfsConsumerFixture -Root $script:lfsRoot
            $before = @{}
            foreach ($p in $global:Lfs301HookPaths) {
                $before[$p] = Get-Content -LiteralPath (Join-Path $fx.Consumer $p) -Raw
            }

            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -Force
            $rc | Should -Be 0

            foreach ($p in $global:Lfs301HookPaths) {
                $full = Join-Path $fx.Consumer $p
                Test-Path -LiteralPath $full |
                    Should -BeTrue -Because "$p must survive the sync or git push stops uploading LFS objects"
                (Get-Content -LiteralPath $full -Raw) | Should -Be $before[$p]
            }
            # ...and the upstream-authored guard hook still syncs.
            (Get-Content -LiteralPath (Join-Path $fx.Consumer '.githooks/pre-commit') -Raw) |
                Should -Be 'guard hook v2' -Because 'the upstream-authored hook must still sync'
        }
    }

    Context 'the sync commit does not sweep in consumer-owned files' {

        BeforeEach {
            $script:sweepRoot = Join-Path $TestDrive ('sweep-' + [guid]::NewGuid().ToString('N'))
        }

        It 'commits neither untracked LFS hooks nor project-* skills, but does commit the state file' {
            # Same failure class #222 fixed for run.ps1: `git add -A -- <managed>`
            # sweeps consumer files into the `chore: sync` commit. .githooks/ and
            # .github/skills/ must stay managed, so the fix is to unstage
            # consumer-owned paths rather than unmanage the directory.
            $fx = New-DiffReplayFixture -Root $script:sweepRoot `
                -Seed {
                    New-Item -ItemType Directory -Path .githooks -Force | Out-Null
                    New-Item -ItemType Directory -Path .github/skills/shared-skill -Force | Out-Null
                    'guard hook v1' | Out-File -Encoding utf8 .githooks/pre-commit -NoNewline
                    'shared v1' | Out-File -Encoding utf8 .github/skills/shared-skill/SKILL.md -NoNewline
                } `
                -Tweak {
                    'guard hook v2' | Out-File -Encoding utf8 .githooks/pre-commit -NoNewline
                }
            Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
            Push-Location $fx.Consumer
            try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

            # Consumer-owned files left UNTRACKED in the working tree.
            New-Item -ItemType Directory -Path (Join-Path $fx.Consumer '.github/skills/project-mine') -Force | Out-Null
            'my project skill' | Out-File -Encoding utf8 (Join-Path $fx.Consumer '.github/skills/project-mine/SKILL.md') -NoNewline
            foreach ($h in @('post-checkout', 'post-commit', 'post-merge', 'pre-push')) {
                "lfs $h" | Out-File -Encoding utf8 (Join-Path $fx.Consumer ".githooks/$h") -NoNewline
            }

            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
            $rc | Should -Be 0

            Push-Location $fx.Consumer
            try {
                (git log -1 --pretty=%s).Trim() | Should -Match '^chore: sync IntelliSDLC\.ai to'
                $committed = @(git show --pretty=format: --name-only HEAD | Where-Object { $_ })

                foreach ($p in $global:Lfs301HookPaths) {
                    $committed | Should -Not -Contain $p -Because 'an LFS hook is consumer-owned, not sync content'
                }
                $committed | Should -Not -Contain '.github/skills/project-mine/SKILL.md' `
                    -Because 'the project-* carve-out is consumer-owned'
                $committed | Should -Contain '.githooks/pre-commit' `
                    -Because 'the upstream-authored hook update is what the sync commit is for'
                $committed | Should -Contain '.sdlc-ai-sync.json' `
                    -Because 'the anchor must persist or every later sync re-bootstraps'

                # The consumer keeps its files -- unstaged, not deleted.
                foreach ($p in $global:Lfs301HookPaths) {
                    Test-Path -LiteralPath (Join-Path $fx.Consumer $p) | Should -BeTrue
                }
            } finally { Pop-Location }
        }

        It 'still records the anchor when the only other changes are consumer-owned' {
            # Regression net for the commit gate: `git status --porcelain` counts
            # UNTRACKED files, so once consumer-owned paths are unstaged a sync
            # could call `git commit` with an empty index -- HEAD would not
            # advance and Invoke-PullSDLC would return 4 blaming a pre-commit
            # hook. The gate must test the staged set, not the working tree.
            $fx = New-DiffReplayFixture -Root $script:sweepRoot `
                -Seed {
                    New-Item -ItemType Directory -Path .githooks -Force | Out-Null
                    'guard hook v1' | Out-File -Encoding utf8 .githooks/pre-commit -NoNewline
                }
            # No -Tweak: upstream tip == anchor, so there are zero upstream ops.
            New-Item -ItemType Directory -Path (Join-Path $fx.Consumer '.github/skills/project-mine') -Force | Out-Null
            'my project skill' | Out-File -Encoding utf8 (Join-Path $fx.Consumer '.github/skills/project-mine/SKILL.md') -NoNewline

            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -Bootstrap -NoFetch
            $rc | Should -Be 0 -Because 'an empty index must not be reported as a blocked commit'

            Push-Location $fx.Consumer
            try {
                $committed = @(git show --pretty=format: --name-only HEAD | Where-Object { $_ })
                $committed | Should -Not -Contain '.github/skills/project-mine/SKILL.md'
            } finally { Pop-Location }
            Test-Path (Join-Path $fx.Consumer '.github/skills/project-mine/SKILL.md') | Should -BeTrue
        }

        It 'does not commit LFS hooks on a first sync into a repo with no commits' {
            # Regression net for the unborn-HEAD case (found in independent review).
            # `git restore --staged` fails with `fatal: could not resolve 'HEAD'`
            # (exit 128) when the repo has no commits yet -- a state the script's
            # own auto-init/bootstrap flow produces. A consumer who runs
            # `git lfs install` before their very first sync hits exactly this.
            # Every other fixture here seeds an anchor commit, so this path needs
            # its own.
            $root = Join-Path $script:sweepRoot 'unborn'
            $upstream = Join-Path $root 'upstream'
            $consumer = Join-Path $root 'consumer'
            New-Item -ItemType Directory -Path $upstream, $consumer -Force | Out-Null

            Push-Location $upstream
            try {
                git init -q -b main; git config user.email u@u.u; git config user.name u
                New-Item -ItemType Directory -Path .githooks -Force | Out-Null
                'guard hook v1' | Out-File -Encoding utf8 .githooks/pre-commit -NoNewline
                git add -A | Out-Null; git commit -q -m 'upstream'
            } finally { Pop-Location }

            # Consumer has NO commits -- git init only -- but already ran git lfs install.
            Push-Location $consumer
            try {
                git init -q -b main; git config user.email c@c.c; git config user.name c
                New-Item -ItemType Directory -Path .githooks -Force | Out-Null
                foreach ($h in @('post-checkout', 'post-commit', 'post-merge', 'pre-push')) {
                    "lfs $h" | Out-File -Encoding utf8 (Join-Path '.githooks' $h) -NoNewline
                }
                git remote add sdlc.ai $upstream
                git fetch sdlc.ai --quiet 2>$null | Out-Null
                (git rev-parse --verify HEAD 2>$null) | Should -BeNullOrEmpty -Because 'the fixture must start with an unborn HEAD'
            } finally { Pop-Location }

            $rc = Invoke-PullSDLC -RepoRoot $consumer -RemoteName 'sdlc.ai' `
                -Bootstrap -NoPrompt -NoFetch -CommitOnMain -Force
            $rc | Should -Be 0

            Push-Location $consumer
            try {
                $committed = @(git show --pretty=format: --name-only HEAD | Where-Object { $_ })
                foreach ($p in $global:Lfs301HookPaths) {
                    $committed | Should -Not -Contain $p `
                        -Because 'an unstage that silently failed would sweep the hook into the first sync commit'
                }
                $committed | Should -Contain '.githooks/pre-commit' -Because 'upstream content still syncs'
            } finally { Pop-Location }

            # The hooks are still on disk -- unstaged, not destroyed.
            foreach ($p in $global:Lfs301HookPaths) {
                Test-Path -LiteralPath (Join-Path $consumer $p) | Should -BeTrue
            }
        }

        It 'leaves other consumer-owned files under managed prefixes uncommitted too' {
            # The unstage keys on Test-IsAlwaysLocalPath, so it covers every
            # consumer-owned path that sits under a managed add-path -- not just
            # the LFS hooks. docs/README.md and
            # .github/instructions/project.instructions.md are the other two
            # today. This is deliberate and is the whole point of #222: a
            # consumer's half-finished docs/README.md must not be swept into a
            # `chore: sync` commit. Pinned here so the widening is not mistaken
            # for an accident by a future reader.
            $fx = New-DiffReplayFixture -Root $script:sweepRoot `
                -Seed {
                    New-Item -ItemType Directory -Path .github/instructions -Force | Out-Null
                    'claude v1' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                } `
                -Tweak {
                    'claude v2' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                }
            Set-SdlcSyncState -RepoRoot $fx.Consumer -Remote 'sdlc.ai' -Ref 'main' -Commit $fx.AnchorSha
            Push-Location $fx.Consumer
            try { git add .sdlc-ai-sync.json; git commit -q -m 'seed state' } finally { Pop-Location }

            # Consumer-owned files under managed prefixes, still uncommitted.
            New-Item -ItemType Directory -Path (Join-Path $fx.Consumer 'docs') -Force | Out-Null
            'my half-written archive guide' | Out-File -Encoding utf8 (Join-Path $fx.Consumer 'docs/README.md') -NoNewline
            'my project conventions' | Out-File -Encoding utf8 `
                (Join-Path $fx.Consumer '.github/instructions/project.instructions.md') -NoNewline

            $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch
            $rc | Should -Be 0

            Push-Location $fx.Consumer
            try {
                $committed = @(git show --pretty=format: --name-only HEAD | Where-Object { $_ })
                $committed | Should -Contain 'CLAUDE.md' -Because 'upstream content is what the sync commit is for'
                $committed | Should -Not -Contain 'docs/README.md' `
                    -Because 'a consumer''s work-in-progress must not land in a chore: sync commit'
                $committed | Should -Not -Contain '.github/instructions/project.instructions.md' `
                    -Because 'project instructions are consumer-owned'
            } finally { Pop-Location }

            # Left in the working tree for the consumer to commit themselves.
            Test-Path (Join-Path $fx.Consumer 'docs/README.md') | Should -BeTrue
            Test-Path (Join-Path $fx.Consumer '.github/instructions/project.instructions.md') | Should -BeTrue
        }
    }
}

Describe 'Issue #412: refuse to sync the upstream repository from itself' {

    Context 'Test-IsSelfSyncTarget -- URL identity, not remote name' {

        It 'matches an ssh.github.com alias against the https form of the same repo' {
            Test-IsSelfSyncTarget `
                -OriginUrl 'git@ssh.github.com:IntelliTect-Samples/IntelliSDLC.ai.git' `
                -UpstreamUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git' |
                Should -BeTrue
        }

        It 'ignores a missing .git suffix and a trailing slash' {
            Test-IsSelfSyncTarget `
                -OriginUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai' `
                -UpstreamUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git/' |
                Should -BeTrue
        }

        It 'returns $false for a fork -- same repo name, different owner' {
            Test-IsSelfSyncTarget `
                -OriginUrl 'https://github.com/SomeOrg/IntelliSDLC.ai.git' `
                -UpstreamUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git' |
                Should -BeFalse
        }

        It 'returns $false for an ordinary consumer repo' {
            Test-IsSelfSyncTarget `
                -OriginUrl 'https://github.com/SomeOrg/SomeProject.git' `
                -UpstreamUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git' |
                Should -BeFalse
        }

        It 'returns $false when the repo has no origin' {
            Test-IsSelfSyncTarget -OriginUrl '' -UpstreamUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git' |
                Should -BeFalse
        }

        It 'returns $false when no upstream URL is known' {
            Test-IsSelfSyncTarget -OriginUrl 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git' -UpstreamUrl '' |
                Should -BeFalse
        }

        It 'matches two non-GitHub URLs that name the same repository' {
            Test-IsSelfSyncTarget -OriginUrl 'C:\Git\Thing' -UpstreamUrl 'C:/Git/Thing/' | Should -BeTrue
        }

        It 'returns $false for two different non-GitHub URLs' {
            Test-IsSelfSyncTarget -OriginUrl 'C:\Git\Thing' -UpstreamUrl 'C:\Git\Other' | Should -BeFalse
        }
    }

    Context 'Invoke-PullSDLC refuses before doing anything' {

        BeforeEach {
            $script:selfRepo = Join-Path $TestDrive ("self-sync-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $script:selfRepo -Force | Out-Null
            Push-Location $script:selfRepo
            try {
                git init -q -b main
                git config user.email u@u.u
                git config user.name u
                # Upstream-managed content is present, so the bootstrap path
                # would otherwise reach the interactive prompt.
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'agent'  | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
                git add -A | Out-Null
                git commit -q -m seed
                # Four remotes, several pointing at this same repository, plus an
                # unrelated one -- exactly the upstream checkout's shape. The
                # guard must not depend on which remote is called what.
                git remote add origin 'git@ssh.github.com:IntelliTect-Samples/IntelliSDLC.ai.git'
                git remote add instructions 'git@ssh.github.com:IntelliTect-Samples/IntelliSDLC.ai.git'
                git remote add sdlc.ai 'https://github.com/IntelliTect-Samples/IntelliSDLC.ai.git'
                git remote add hanselman-thing 'git@ssh.github.com:shanselman/some-other-repo.git'
            } finally { Pop-Location }
        }

        It 'returns the self-sync refusal code and never prompts' {
            Mock -CommandName Read-Host -MockWith { throw 'the bootstrap prompt must never be reached in the upstream repo' }

            $rc = Invoke-PullSDLC -RepoRoot $script:selfRepo -RemoteName 'sdlc.ai' -NoFetch

            $rc | Should -Be 7
            Should -Invoke -CommandName Read-Host -Times 0 -Exactly
        }

        It 'refuses under -WhatIf as well' {
            Mock -CommandName Read-Host -MockWith { throw 'the bootstrap prompt must never be reached in the upstream repo' }

            $rc = Invoke-PullSDLC -RepoRoot $script:selfRepo -RemoteName 'sdlc.ai' -NoFetch -WhatIf

            $rc | Should -Be 7
            Should -Invoke -CommandName Read-Host -Times 0 -Exactly
        }

        It 'leaves the working tree clean -- no ops applied, no state file written' {
            $null = Invoke-PullSDLC -RepoRoot $script:selfRepo -RemoteName 'sdlc.ai' -NoFetch 2>$null

            Test-Path (Join-Path $script:selfRepo '.sdlc-ai-sync.json') | Should -BeFalse
            Push-Location $script:selfRepo
            try { (git status --porcelain) | Should -BeNullOrEmpty }
            finally { Pop-Location }
        }

        It 'refuses even when the sdlc.ai remote does not exist yet -- the default URL is the upstream' {
            Push-Location $script:selfRepo
            try { git remote remove sdlc.ai } finally { Pop-Location }

            $rc = Invoke-PullSDLC -RepoRoot $script:selfRepo -RemoteName 'sdlc.ai' -NoFetch

            $rc | Should -Be 7
            Push-Location $script:selfRepo
            try { (git remote) | Should -Not -Contain 'sdlc.ai' -Because 'the guard runs before the remote is added' }
            finally { Pop-Location }
        }
    }
}

Describe 'Issue #114: -WhatIf must never block on the bootstrap prompt' {

    BeforeEach {
        # A repo in the ambiguous bootstrap state: upstream-managed files are
        # present, but there is no .sdlc-ai-sync.json and no prior
        # `chore: sync IntelliSDLC...` commit. This is the only path in
        # Resolve-SyncAnchor that reaches the interactive prompt.
        $script:ambiguousRepo = Join-Path $TestDrive ("whatif-anchor-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:ambiguousRepo -Force | Out-Null
        Push-Location $script:ambiguousRepo
        try {
            git init -q -b main
            git config user.email c@c.c
            git config user.name c
            New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
            'claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            'agent'  | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
            git add -A | Out-Null
            git commit -q -m seed
        } finally { Pop-Location }
    }

    It 'auto-selects the bootstrap anchor under $WhatIfPreference instead of prompting' {
        Mock -CommandName Read-Host -MockWith { throw 'Read-Host must not be invoked under -WhatIf' }

        $WhatIfPreference = $true
        $anchor = Resolve-SyncAnchor -RepoRoot $script:ambiguousRepo

        $anchor | Should -Not -BeNullOrEmpty
        $anchor.Source | Should -Be 'bootstrap'
        $anchor.Sha | Should -BeNullOrEmpty
        Should -Invoke -CommandName Read-Host -Times 0 -Exactly
    }

    It 'still prompts -- via ShouldContinue, not Read-Host -- when not dry-running' {
        Mock -CommandName Read-Host -MockWith { throw 'Read-Host is not preference-aware; use ShouldContinue' }
        Mock -CommandName Confirm-SyncBootstrap -MockWith { $true }

        $anchor = Resolve-SyncAnchor -RepoRoot $script:ambiguousRepo

        $anchor.Source | Should -Be 'bootstrap'
        Should -Invoke -CommandName Confirm-SyncBootstrap -Times 1 -Exactly
        Should -Invoke -CommandName Read-Host -Times 0 -Exactly
    }

    It 'returns $null when the user declines the prompt' {
        Mock -CommandName Confirm-SyncBootstrap -MockWith { $false }

        Resolve-SyncAnchor -RepoRoot $script:ambiguousRepo | Should -BeNullOrEmpty
        Should -Invoke -CommandName Confirm-SyncBootstrap -Times 1 -Exactly
    }

    It 'does not consult the prompt at all under $WhatIfPreference' {
        Mock -CommandName Confirm-SyncBootstrap -MockWith { throw 'the prompt must not be reached under -WhatIf' }

        $WhatIfPreference = $true
        (Resolve-SyncAnchor -RepoRoot $script:ambiguousRepo).Source | Should -Be 'bootstrap'
        Should -Invoke -CommandName Confirm-SyncBootstrap -Times 0 -Exactly
    }

    It 'Invoke-PullSDLC -WhatIf prints the would-be op list and exits 0 without prompting' {
        $fx = New-DiffReplayFixture -Root (Join-Path $TestDrive ("whatif-e2e-" + [guid]::NewGuid().ToString('N'))) `
            -Seed {
                New-Item -ItemType Directory -Path .github/agents -Force | Out-Null
                'baseline-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
                'aaa' | Out-File -Encoding utf8 .github/agents/a.md -NoNewline
            } `
            -Tweak {
                'changed-claude' | Out-File -Encoding utf8 CLAUDE.md -NoNewline
            }

        # The fixture consumer has no .sdlc-ai-sync.json and no sync commit, so
        # the ambiguous prompt path is the only way forward.
        Test-Path (Join-Path $fx.Consumer '.sdlc-ai-sync.json') | Should -BeFalse

        Mock -CommandName Read-Host -MockWith { throw 'Read-Host must not be invoked under -WhatIf' }

        $rc = Invoke-PullSDLC -RepoRoot $fx.Consumer -RemoteName 'sdlc.ai' -NoFetch -WhatIf -InformationVariable info

        $rc | Should -Be 0
        Should -Invoke -CommandName Read-Host -Times 0 -Exactly
        ($info | ForEach-Object { $_.ToString() }) -join "`n" |
            Should -Match 'Files to update' -Because 'the dry run must reach and print the would-be op list'
        Test-Path (Join-Path $fx.Consumer '.sdlc-ai-sync.json') | Should -BeFalse
        Push-Location $fx.Consumer
        try { (git status --porcelain) | Should -BeNullOrEmpty -Because '-WhatIf must not write anything' }
        finally { Pop-Location }
    }
}
