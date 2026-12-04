#requires -Version 5.1
# Run in an STA Windows PowerShell process. The WPF window stays offscreen.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'launcher/Launcher.ps1')
$parent = [IO.Path]::GetTempPath().TrimEnd('\')
$scratch = Join-Path $parent ('cod2-launcher-test-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
try {
    $missions = @(Get-CoD2Missions)
    if ($missions.Count -ne 27 -or @($missions.Id | Select-Object -Unique).Count -ne 27) {
        throw 'Expected all 27 distinct campaign missions.'
    }
    $game = [pscustomobject]@{GamePath=$scratch; Name='Test'; Kind='Steam'}
    Select-Installation $game
    Select-StudioTab 'Missions'
    $ui.Search.Text = 'demolition'
    if ($ui.Library.Items.Count -ne 1 -or $ui.Library.Items[0].Data.Id -ne 'demolition') {
        throw 'Mission search failed.'
    }
    $ui.AutoMode.IsChecked = $true
    if ((Get-CameraChoice) -ne 'Automatic') { throw 'Automatic camera was not selected.' }
    # This fixture only exercises metadata and file operations.
    $header = New-Object byte[] 160
    [BitConverter]::GetBytes([uint32]153).CopyTo($header,0)
    [Text.Encoding]::ASCII.GetBytes('demolition').CopyTo($header,32)
    $inputFile = Join-Path $scratch 'source.svg'
    [IO.File]::WriteAllBytes($inputFile,$header)
    $saved = Import-CoD2Save -Installation $game -Path $inputFile -Profile 'Studio Test'
    $first = Copy-CoD2Save -Installation $game -Save $saved -Name 'Before the bridge'
    $next = Copy-CoD2Save -Installation $game -Save $saved -Name 'Before the bridge'
    if ($first.Path -eq $next.Path -or (Get-FileHash $next.Path).Hash -ne (Get-FileHash $inputFile).Hash) {
        throw 'Named checkpoint copy failed.'
    }
    Select-StudioTab 'Saves'
    if ($ui.Library.Items.Count -ne 3) { throw 'Save library did not find the imported file and its two copies.' }
    Write-Output 'Headless launcher checks passed for the mission library, camera selector, save import and named copies.'
} finally {
    $window.Close()
    $resolved = (Get-Item -LiteralPath $scratch).FullName
    if ([IO.Path]::GetDirectoryName($resolved) -eq $parent -and [IO.Path]::GetFileName($resolved) -match '^cod2-launcher-test-[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
