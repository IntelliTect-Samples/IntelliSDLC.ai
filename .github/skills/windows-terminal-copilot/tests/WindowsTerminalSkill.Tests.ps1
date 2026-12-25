#Requires -Modules Pester

<#
    Behavior tests for WindowsTerminalSkill.psm1: the title and the color code
    that Windows Terminal receives, seen from a child process as in real use.
#>

BeforeAll {
    $script:Module = Join-Path $PSScriptRoot '../WindowsTerminalSkill.psm1'

    function Invoke-TabCommand {
        <# Runs a command with the module loaded; returns what it prints and its exit code. #>
        param([string]$Command)
        $code = "`$ErrorActionPreference = 'Stop'; Import-Module '$script:Module'; $Command"
        $out = (& pwsh -NoProfile -NonInteractive -Command $code 2>&1 | ForEach-Object { "$_" }) -join "`n"
        return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $out }
    }

    function Get-ColorCode {
        <# The escape sequence that colors the tab. #>
        param([string]$Hex)
        $pairs = $Hex.Substring(0, 2), $Hex.Substring(2, 2), $Hex.Substring(4, 2)
        return [regex]::Escape("$([char]27)]4;264;rgb:$($pairs -join '/')$([char]7)")
    }
}

Describe 'Set-Tab' {
    It 'colors the tab: <TitleAndColor>' -TestCases @(
        @{ TitleAndColor = 'Build|green'; Hex = '2ECC71' }
        @{ TitleAndColor = 'Build|BUG'; Hex = 'E74C3C' }
        @{ TitleAndColor = 'Build|00ff7F'; Hex = '00ff7F' }
        @{ TitleAndColor = 'Build'; Hex = '6C3BAA' }
        @{ TitleAndColor = 'Fix|a|b|red'; Hex = 'E74C3C' }
    ) {
        $r = Invoke-TabCommand "Set-Tab '$TitleAndColor'"
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match (Get-ColorCode $Hex)
    }

    It 'uses the default color for a color it does not know: <Color>' -TestCases @(
        @{ Color = 'mauve' }
        @{ Color = 'teal' }
        @{ Color = 'zzzzzz' }
    ) {
        $r = Invoke-TabCommand "Set-Tab 'Build|$Color'"
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match (Get-ColorCode '6C3BAA')
    }
}

Describe 'Set-TerminalDirect' {
    It 'accepts a color with a leading #' {
        $r = Invoke-TabCommand "Set-TerminalDirect -Title 'Build' -Color '#123456'"
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match (Get-ColorCode '123456')
    }
}

Describe 'tab' {
    It 'names the tab it set' {
        $r = Invoke-TabCommand "tab 'My work' orange"
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $r.Output | Should -Match (Get-ColorCode 'E67E22')
        $r.Output | Should -Match 'Tab: My work'
    }

    It 'does nothing without a title' {
        $r = Invoke-TabCommand 'tab'
        $r.ExitCode | Should -Be 0 -Because $r.Output
        $r.Output | Should -BeNullOrEmpty
    }
}
