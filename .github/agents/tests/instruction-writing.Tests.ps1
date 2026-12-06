#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for writing instructions to best practice (issue #631).
#
# Owner instruction updates were added close to word for word. The owner's
# words are the intent, not finished instruction text. In this repository each
# update is now rewritten to the practices in docs/instruction-writing.md, and
# the review checks every added or changed instruction against its checklist.

BeforeAll {
    $script:RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '..\..\..\') | Select-Object -ExpandProperty Path
    $script:Doc      = Get-Content -Raw (Join-Path $script:RepoRoot 'docs/instruction-writing.md')
    $script:RepoOnly = Get-Content -Raw (Join-Path $script:RepoRoot '.claude/CLAUDE.md')
}

Describe 'docs/instruction-writing.md lists the practices (issue #631)' {

    It 'names each practice' {
        foreach ($p in @(
            'Say what to do, in the imperative'
            'Give the reason'
            'Be specific and checkable'
            'Put the condition first, and cover every branch'
            'Keep emphasis calm'
            'Generalize from the request'
            'Keep one rule in one place'
            'State the scope'
            'Be concise'
            'Make examples match the rule exactly'
            'Write the prose for a reader'
            'Pin it with a test'
        )) {
            $script:Doc | Should -Match ([regex]::Escape("**$p"))
        }
    }

    It 'describes how to rewrite an owner''s request and keeps the owner''s decisions' {
        $script:Doc | Should -Match '(?m)^## Rewriting an owner''s request'
        $script:Doc | Should -Match '(?is)Keep\s+every\s+decision\s+the\s+owner\s+made'
        $script:Doc | Should -Match '(?is)Search\s+the\s+instruction\s+files\s+for\s+every\s+rule\s+on\s+the\s+same\s+subject'
        $script:Doc | Should -Match '(?is)request\s+leaves\s+one\s+open,\s+ask\s+the\s+owner'
        $script:Doc | Should -Match '(?is)Quote\s+the\s+owner''s\s+request\s+in\s+the\s+issue'
        $script:Doc | Should -Match '(?is)Find\s+what\s+the\s+owner\s+wants\s+to\s+change,\s+and\s+why'
        $script:Doc | Should -Match '(?is)Fit\s+it\s+into\s+the\s+existing\s+rule,\s+or\s+replace\s+that\s+rule'
        $script:Doc | Should -Match '(?is)Do\s+not\s+decide\s+it\s+silently'
    }

    It 'has a review checklist with one item per practice' {
        $checklist = ([regex]::Match($script:Doc, '(?ms)^## Review checklist.*?(?=^## )')).Value
        $checklist | Should -Not -BeNullOrEmpty
        ([regex]::Matches($checklist, '(?m)^- \[ \]')).Count | Should -Be 12
    }

    It 'cites its sources' {
        $script:Doc | Should -Match 'claude-prompting-best-practices'
        $script:Doc | Should -Match 'using-claude-md-files'
    }
}

Describe '.claude/CLAUDE.md requires the rewrite and the review check (issue #631)' {

    It 'rewrites every instruction update instead of adding it verbatim' {
        $script:RepoOnly | Should -Match '(?m)^## Instruction Updates From the Owner'
        $script:RepoOnly | Should -Match '(?is)rewrite\s+every\s+instruction\s+update\s+before\s+you\s+commit\s+it'
        $script:RepoOnly | Should -Match '(?is)Keep\s+every\s+decision\s+the\s+owner\s+made'
        $script:RepoOnly | Should -Match '(?is)Fit\s+the\s+rule\s+into\s+the\s+existing\s+rules'
        $script:RepoOnly | Should -Match '(?is)Ask\s+the\s+owner\s+when\s+the\s+rewrite\s+would\s+change\s+a\s+decision'
        $script:RepoOnly | Should -Match '(?is)Quote\s+the\s+owner''s\s+request\s+in\s+the\s+issue.*rewritten\s+rule\s+in\s+the\s+PR\s+body'
    }

    It 'reviews every added or edited instruction against the checklist' {
        $script:RepoOnly | Should -Match '(?is)Review\s+every\s+instruction\s+a\s+change\s+adds\s+or\s+edits'
        $script:RepoOnly | Should -Match '(?is)Give\s+the\s+checklist\s+to\s+the\s+independent\s+reviewer'
        $script:RepoOnly | Should -Match '(?is)failed\s+item\s+as\s+an\s+Important\s+finding'
    }
}
