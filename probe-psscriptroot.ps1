# Which change, if any, makes an advanced test file's $PSScriptRoot based parameter default
# resolve to the file's own folder on Windows PowerShell 5.1 (#3130).
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$runtime = Join-Path $root 'src/Pester.Runtime.ps1'
$original = Get-Content -LiteralPath $runtime -Raw

$anchor = @'
        foreach ($private:setupFile in $private:setupFiles) {
            . $private:setupFile
        }
        . $private:p @d
'@

$candidates = [ordered]@{
    'baseline, no change' = $null

    'assign $PSScriptRoot in the wrapper' = @'
        foreach ($private:setupFile in $private:setupFiles) {
            . $private:setupFile
        }
        $PSCommandPath = $private:p
        $PSScriptRoot = [System.IO.Path]::GetDirectoryName($private:p)
        . $private:p @d
'@

    'PSVariable.Set on the session state' = @'
        foreach ($private:setupFile in $private:setupFiles) {
            . $private:setupFile
        }
        $ExecutionContext.SessionState.PSVariable.Set('PSCommandPath', $private:p)
        $ExecutionContext.SessionState.PSVariable.Set('PSScriptRoot', [System.IO.Path]::GetDirectoryName($private:p))
        . $private:p @d
'@

    'assign, provider path resolved' = @'
        foreach ($private:setupFile in $private:setupFiles) {
            . $private:setupFile
        }
        $private:resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($private:p)
        $PSCommandPath = $private:resolved
        $PSScriptRoot = [System.IO.Path]::GetDirectoryName($private:resolved)
        . $private:p @d
'@

    'Set-Variable in the parent scope' = @'
        foreach ($private:setupFile in $private:setupFiles) {
            . $private:setupFile
        }
        Set-Variable -Name PSScriptRoot -Value ([System.IO.Path]::GetDirectoryName($private:p)) -Scope 0
        Set-Variable -Name PSCommandPath -Value $private:p -Scope 0
        . $private:p @d
'@
}

# a test file that is an advanced script and builds a default from $PSScriptRoot
$probeDir = Join-Path ([System.IO.Path]::GetTempPath()) ([Guid]::NewGuid().Guid)
$null = New-Item -ItemType Directory -Path $probeDir
$probeFile = Join-Path $probeDir 'Advanced.Tests.ps1'
Set-Content -LiteralPath $probeFile -Value @'
[CmdletBinding()]
Param (
    [string] $DefaultPath = "$PSScriptRoot\data.ps1"
)
Write-Host "PARAM-DEFAULT: $DefaultPath"
Write-Host "FILE-LEVEL   : $PSScriptRoot"
Describe 'probe' { It 'runs' { $true | Should -Be $true } }
'@

$expected = Join-Path $probeDir 'data.ps1'
Write-Host "expected default: $expected"
Write-Host ("PowerShell: " + $PSVersionTable.PSVersion)
Write-Host ''

foreach ($name in $candidates.Keys) {
    Set-Content -LiteralPath $runtime -Value $original -NoNewline
    if ($null -ne $candidates[$name]) {
        $patched = $original.Replace($anchor, $candidates[$name])
        if ($patched -eq $original) { Write-Host "[$name] PATCH DID NOT APPLY"; continue }
        Set-Content -LiteralPath $runtime -Value $patched -NoNewline
    }

    & powershell.exe -NoProfile -Command "& '$root/build.ps1'" > $null 2>&1

    $out = & powershell.exe -NoProfile -Command @"
Import-Module '$root/bin/Pester.psd1' -Force
`$null = Invoke-Pester -Path '$probeFile' -Output None
"@ 2>&1

    $line = @($out | Where-Object { "$_" -like 'PARAM-DEFAULT:*' })
    $got = if ($line.Count -gt 0) { ("$($line[0])" -replace '^PARAM-DEFAULT:\s*') } else { '<no output>' }
    $verdict = if ($got -eq $expected) { 'CORRECT' } else { 'wrong' }
    Write-Host ("{0,-40} {1,-8} {2}" -f $name, $verdict, $got)
}

Set-Content -LiteralPath $runtime -Value $original -NoNewline
Remove-Item -Recurse -Force $probeDir
