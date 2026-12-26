#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for reading the personal rules in a session that the machine
# updater does not reach, such as a cloud session (issue #708).

BeforeAll {
    $script:RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '..\..\..\') | Select-Object -ExpandProperty Path
    $text = (Get-Content -Raw (Join-Path $script:RepoRoot 'GLOBAL-INSTRUCTIONS.md')) -replace "`r`n", "`n"
    $match = [regex]::Match($text, '(?ms)^\*\*Read the personal rules when they are not loaded\.\*\*.*?(?=^\*\*|^## )')
    $script:Rule = ($match.Value -replace '\s+', ' ').Trim()
    $script:Readme = (Get-Content -Raw (Join-Path $script:RepoRoot 'README.md')) -replace '\s+', ' '
}

Describe 'the global floor: personal rules in a session without the updater (issue #708)' {

    It 'says why the file is missing, and when to read it' {
        $script:Rule | Should -Match 'The machine updater does not run in a cloud session or a chat, so that file does not load there\.'
        $script:Rule | Should -Match 'If its text is not in your context: read it before you start work, and again when its text is no longer in your context\.'
        $script:Rule | Should -Match 'The agent that owns the task reads it, and gives a subagent the parts it needs\.'
    }

    It 'gives the command, and how to find the login' {
        $script:Rule | Should -Match ([regex]::Escape('`gh api repos/<login>/personal-config/contents/agents/INSTRUCTIONS.md -H ''Accept: application/vnd.github.raw''`'))
        $script:Rule | Should -Match ([regex]::Escape('`gh api user --jq .login`'))
    }

    It 'attaches the repository when the session scope refuses it' {
        $script:Rule | Should -Match 'repository scope refuses it and a tool can attach a repository \(`add_repo` in a Claude cloud session\): attach it and retry once\.'
    }

    It 'carries on without the file, but asks before it chooses a computer' {
        $script:Rule | Should -Match 'If you still cannot read it: carry on without it\. Before you choose between the user''s computers, say that you could not read their order, and ask which one to use\.'
    }

    It 'keeps the private text out of public places' {
        $script:Rule | Should -Match 'Keep its text out of public places, because the repository is private\.'
    }

    It 'the README no longer asks the user to paste the rules' {
        $script:Readme | Should -Match 'The shared rules tell the session to read the file from your repository before it starts work'
        $script:Readme | Should -Not -Match 'Paste the rules into each app'
    }
}
