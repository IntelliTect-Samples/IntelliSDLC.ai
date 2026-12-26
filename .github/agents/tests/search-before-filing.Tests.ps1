#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

# Structural tests for searching the existing issues before filing or suggesting
# a new one (issue #710).

BeforeAll {
    $repoRoot = Resolve-Path (Join-Path $PSScriptRoot '..\..\..\') | Select-Object -ExpandProperty Path
    $text = (Get-Content -Raw (Join-Path $repoRoot 'GLOBAL-INSTRUCTIONS.md')) -replace "`r`n", "`n"
    $script:Flat = $text -replace '\s+', ' '
    $match = [regex]::Match($text, '(?ms)^## Filing an Issue\n.*?(?=^## )')
    $script:Rule = ($match.Value -replace '\s+', ' ').Trim()
}

Describe 'the global floor: search before filing an issue (issue #710)' {

    It 'covers a filed and a suggested issue, everywhere, and says why' {
        $script:Rule | Should -Match 'Search the existing issues before you file one or suggest one\*\*, because a duplicate splits the discussion'
        $script:Rule | Should -Match 'This covers every repository and every kind of issue\.'
    }

    It 'searches open and closed issues with two wordings, and names the fallback' {
        $script:Rule | Should -Match 'Search open and closed issues, with at least two wordings: one for the subject and one for the symptom\. On GitHub, use'
        $script:Rule | Should -Match ([regex]::Escape('`gh api -X GET search/issues -f q=''repo:<owner>/<repo> is:issue <words>''`'))
        $script:Rule | Should -Match 'If the session cannot reach that repository: use a web search\.'
    }

    It 'has an action for <Case>' -ForEach @(
        @{ Case = 'an open match'; Text = 'If an open issue covers it: use that issue, and add only what is new. In a repository the user does not own or maintain: ask before you comment there, or give the user the link and the text to add.' }
        @{ Case = 'a closed match'; Text = 'If only a closed issue covers it: read why it was closed. File or suggest a new issue only when that reason no longer holds, or when the user asked for the work, and link the closed one. Otherwise, give the user the link and the reason.' }
        @{ Case = 'no match'; Text = 'If no issue covers it: file or suggest the issue, as you intended.' }
        @{ Case = 'a search that cannot run'; Text = 'If you cannot search: say so when you file or suggest the issue.' }
    ) {
        $script:Rule | Should -Match ([regex]::Escape($Text))
    }

    It 'reports what the search found' {
        $script:Rule | Should -Match 'Report what the search found, with links'
    }

    It 'the commit guard and the instruction request point to it' {
        $script:Flat | Should -Match 'An issue exists for the work\.\*\* Search for one, and create it if there is none, as \*\*Filing an Issue\*\* below says\.'
        $script:Flat | Should -Match 'Search first, as \*\*Filing an Issue\*\* says: if an open issue covers it, comment there instead\.'
    }
}
