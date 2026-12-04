$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$launcher = (Get-Item -LiteralPath (Join-Path $root 'launcher/Launcher.ps1')).FullName
$linkPath = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'Call of Duty 2 - Campaign Studio.lnk'
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($linkPath)
$target = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
$link.TargetPath = $target
$link.Arguments = '-NoLogo -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $launcher + '"'
$link.WorkingDirectory = $root
$link.Description = 'Missions, saves and cinematic cameras for Call of Duty 2'
$icon = Join-Path $root 'launcher/assets/campaign-studio.ico'
if (Test-Path -LiteralPath $icon) { $link.IconLocation = "$icon,0" }
$link.Save()
Get-Item -LiteralPath $linkPath
