#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
$backend = Join-Path $PSScriptRoot 'Backend.ps1'
. $backend

$reader = [System.Xml.XmlReader]::Create((Join-Path $PSScriptRoot 'Launcher.xaml'))
try { $window = [Windows.Markup.XamlReader]::Load($reader) } finally { $reader.Dispose() }
if (!('CampaignStudio.WindowFrame' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace CampaignStudio {
    public static class WindowFrame {
        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
        public static void SetDark(IntPtr window) {
            int enabled = 1;
            if (DwmSetWindowAttribute(window, 20, ref enabled, 4) != 0)
                DwmSetWindowAttribute(window, 19, ref enabled, 4);
        }
    }
}
'@
}
$window.Add_SourceInitialized({ [CampaignStudio.WindowFrame]::SetDark([Windows.Interop.WindowInteropHelper]::new($window).Handle) })
$names = @(
    'Surface','HeroArt','InstallButton','InstallDot','InstallLabel','InstallPopup','InstallOptions','BrowseInstall',
    'ImportSaves','RefreshButton','MissionsTab','SavesTab','SearchHint','Search','Library','EmptyLibrary',
    'SelectionName','SelectionDetail','PlayMode','ManualMode','AutoMode','CameraHelp','LaunchButton','LaunchText',
    'Status','CountLabel','Header','Workspace','KeepSave','CopyDialog','CopySource','CopyName','CopyError','CopyCancel','CopyConfirm'
)
$ui = @{}
foreach ($name in $names) { $ui[$name] = $window.FindName($name) }
$state = @{
    Tab='Missions'; Install=$null; Found=@(); Missions=@(); Saves=@(); Busy=$false; Rebinding=$false
    DesktopPath=$null; PreferredGame=$null; Job=$null; Pending=$null
}
$preferences = Join-Path $env:LOCALAPPDATA 'AMDDLSS5Cod2\launcher.json'
$cameraLogDirectory = Join-Path $env:LOCALAPPDATA 'AMDDLSS5Cod2\Logs'
if (Test-Path -LiteralPath $preferences -PathType Leaf) {
    try {
        $previous = Get-Content -LiteralPath $preferences -Raw | ConvertFrom-Json
        $state.DesktopPath = [string]$previous.SteamSearchPath
        $state.PreferredGame = [string]$previous.GamePath
    } catch { Write-Verbose $_.Exception.Message }
}

function Set-StudioStatus([string]$Message, [switch]$ErrorColor) {
    $ui.Status.Text = $Message
    $ui.Status.ToolTip = $Message
    $ui.Status.Foreground = if ($ErrorColor) { '#FFC6A1' } else { '#C3CABC' }
}

function Save-InstallationPreference {
    try {
        $dir = [IO.Path]::GetDirectoryName($preferences)
        [void][IO.Directory]::CreateDirectory($dir)
        $temporary = [IO.Path]::Combine($dir, [IO.Path]::GetRandomFileName())
        $backup = $temporary + '.bak'
        try {
            $json = [ordered]@{ SteamSearchPath=$state.DesktopPath; GamePath=$state.Install.GamePath } | ConvertTo-Json
            [IO.File]::WriteAllText($temporary, $json)
            if ([IO.File]::Exists($preferences)) { [IO.File]::Replace($temporary, $preferences, $backup) }
            else { [IO.File]::Move($temporary, $preferences) }
        } finally {
            if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
            if ([IO.File]::Exists($backup)) { [IO.File]::Delete($backup) }
        }
    } catch { Set-StudioStatus "Installation selected. Could not remember this location. $($_.Exception.Message)" -ErrorColor }
}

function Get-CameraChoice {
    if ($ui.ManualMode.IsChecked) { return 'Cinematic' }
    if ($ui.AutoMode.IsChecked) { return 'Automatic' }
    'Play'
}

function Update-SessionPanel {
    $item = $ui.Library.SelectedItem
    if ($state.CameraWatch -and ($state.CameraWatch.Key -ne $item.Key -or $state.CameraWatch.Mode -ne (Get-CameraChoice))) {
        Stop-StudioCameraMonitor
        Set-StudioStatus ("Ready to launch from {0}." -f $state.Install.Name)
    }
    if ($null -ne $item) {
        $ui.SelectionName.Text = $item.Title
        $ui.SelectionDetail.Text = $item.Detail
    } else {
        $ui.SelectionName.Text = 'No selection'
        $ui.SelectionDetail.Text = if ($state.Tab -eq 'Saves') { 'Choose a saved game from the library.' } else { 'Choose a mission from the library.' }
    }
    $ui.CameraHelp.Text = switch (Get-CameraChoice) {
        'Cinematic'  { 'After the briefing, god mode activates and the HUD and weapon disappear. Fly with your movement keys and look with the mouse.' }
        'Automatic'  { 'After the briefing, god mode activates and the camera pans 12 degrees per second with the HUD hidden. Use movement keys to reposition.' }
        default      { 'Play with the standard first-person camera and campaign controls.' }
    }
    $ui.LaunchText.Text = if ($state.Busy) { 'Starting session...' } elseif ($state.Tab -eq 'Saves') { 'Load saved game' } else { 'Launch mission' }
    $ui.LaunchButton.IsEnabled = [bool]($item -and $state.Install -and !$state.Busy)
    $ui.ImportSaves.IsEnabled = [bool]($state.Install -and !$state.Busy)
    $ui.KeepSave.IsEnabled = [bool]($item -and $state.Tab -eq 'Saves' -and $state.Install -and !$state.Busy)
}

function Update-Library([string]$SelectKey) {
    $saved = $state.Tab -eq 'Saves'
    $list = if ($saved) { $state.Saves } else { $state.Missions }
    $search = $ui.Search.Text.Trim()
    $visible = @($list | Where-Object {
        $_ -and (!$search -or ($_.Title + ' ' + $_.Detail + ' ' + $_.Key).IndexOf($search, [StringComparison]::OrdinalIgnoreCase) -ge 0)
    })
    if (!$SelectKey -and $ui.Library.SelectedItem) { $SelectKey = $ui.Library.SelectedItem.Key }
    $state.Rebinding = $true
    try {
        $ui.Library.ItemsSource = $visible
        $selected = $visible | Where-Object Key -eq $SelectKey | Select-Object -First 1
        if ($selected) { $ui.Library.SelectedItem = $selected }
        elseif ($visible.Count) { $ui.Library.SelectedIndex = 0 }
        if ($ui.Library.SelectedItem) { $ui.Library.ScrollIntoView($ui.Library.SelectedItem) }
    } finally { $state.Rebinding = $false }
    $ui.SearchHint.Text = if ($saved) { 'Find a saved game or profile' } else { 'Find a mission or campaign' }
    $ui.SearchHint.Visibility = if ($ui.Search.Text) { 'Collapsed' } else { 'Visible' }
    $ui.EmptyLibrary.Visibility = if ($visible.Count) { 'Collapsed' } else { 'Visible' }
    $ui.EmptyLibrary.Text = if ($search) { 'No results. Try another search.' }
        elseif ($saved -and $state.Install) { 'No saved games yet. Add a .svg save or play to a checkpoint.' }
        elseif (!$state.Install) { 'Choose a game installation to see its library.' }
        else { 'The campaign library is empty.' }
    $unit = if ($saved) { if ($visible.Count -eq 1) { 'saved game' } else { 'saved games' } }
        else { if ($visible.Count -eq 1) { 'mission' } else { 'missions' } }
    $ui.CountLabel.Text = "$($visible.Count) $unit"
    Update-SessionPanel
}

function Read-SaveLibrary {
    $state.Saves = @()
    if (!$state.Install) { return }
    $state.Saves = @(foreach ($s in (Get-CoD2Saves -Installation $state.Install)) {
        $missionName = $state.Missions | Where-Object Key -eq $s.Map | Select-Object -First 1 -ExpandProperty Title
        $detail = @($missionName,$s.Profile,('{0:g}' -f [datetime]$s.Modified)) | Where-Object { $_ }
        [pscustomobject]@{
            Key=$s.Path; Title=$s.Name; Data=$s; IndexLabel=[string][char]0x25C7
            Detail=($detail -join '   /   ')
        }
    })
}

function Select-StudioTab([string]$Tab) {
    $state.Tab = $Tab
    foreach ($pair in @(@('Missions', $ui.MissionsTab), @('Saves', $ui.SavesTab))) {
        $active = $pair[0] -eq $Tab
        $pair[1].Background = if ($active) { '#323C2D' } else { 'Transparent' }
        $pair[1].BorderBrush = if ($active) { '#56644B' } else { 'Transparent' }
        $pair[1].Foreground = if ($active) { '#E3EFCB' } else { '#A8AEA3' }
    }
    $ui.ImportSaves.Visibility = if ($Tab -eq 'Saves') { 'Visible' } else { 'Collapsed' }
    $ui.KeepSave.Visibility = $ui.ImportSaves.Visibility
    $ui.Search.Clear()
    if ($Tab -eq 'Saves') {
        try { Read-SaveLibrary } catch { Set-StudioStatus $_.Exception.Message -ErrorColor }
    }
    Update-Library
}

function Select-Installation($Install) {
    Stop-StudioCameraMonitor
    $state.Install = $Install
    if ($Install) {
        $state.PreferredGame = $Install.GamePath
        $ui.InstallLabel.Text = $Install.Name
        $ui.InstallButton.ToolTip = $Install.GamePath
        $ui.InstallDot.Fill = '#BBDB8F'
        Set-StudioStatus ("Ready to launch from {0}." -f $Install.Name)
    } else {
        $ui.InstallLabel.Text = 'Locate Call of Duty 2'
        $ui.InstallButton.ToolTip = 'Browse for a game or Steam library folder.'
        $ui.InstallDot.Fill = '#DCAB79'
        Set-StudioStatus 'Game installation not found. Use Locate Call of Duty 2 to browse.' -ErrorColor
    }
    try { Read-SaveLibrary } catch { Set-StudioStatus $_.Exception.Message -ErrorColor }
    Update-Library
}

function Find-Installations([string]$BrowsePath) {
    $found = @(Get-CoD2Installations)
    $custom = if ($BrowsePath) { $BrowsePath } else { $state.DesktopPath }
    $extra = @()
    if ($custom -and (Test-Path -LiteralPath $custom -PathType Container)) {
        $custom = (Get-Item -LiteralPath $custom).FullName.TrimEnd('\')
        $common = (Join-Path $custom 'steamapps\common') + '\'
        $isClient = [IO.File]::Exists((Join-Path $custom 'steam.exe'))
        $extra = @(Get-CoD2Installations -SteamPath $custom | Where-Object {
            $_.GamePath -eq $custom -or $_.GamePath.StartsWith($common,[StringComparison]::OrdinalIgnoreCase) -or
                ($isClient -and $_.SteamPath -eq $custom -and $_.Kind -eq 'Steam')
        })
        if ($BrowsePath -and !$extra.Count) { throw 'No Call of Duty 2 single-player installation was found in that location.' }
    }
    $seen = @{}
    $state.Found = @(foreach ($game in @($extra) + @($found)) {
        if ($null -ne $game -and !$seen.ContainsKey($game.GamePath)) {
            $seen[$game.GamePath] = $true
            $game
        }
    })
    $ui.InstallOptions.Children.Clear()
    foreach ($game in $state.Found) {
        $button = [System.Windows.Controls.Button]::new()
        $button.Content = $game.Name
        $button.HorizontalContentAlignment = 'Left'
        $button.Tag = $game
        $button.ToolTip = $game.GamePath
        $button.Margin = '0,2,0,2'
        $button.Add_Click({ param($sender,$eventArgs)
            $ui.InstallPopup.IsOpen = $false
            Select-Installation $sender.Tag
            Save-InstallationPreference
        })
        [void]$ui.InstallOptions.Children.Add($button)
    }
    $next = $null
    if ($BrowsePath -and $extra.Count) {
        $state.DesktopPath = $BrowsePath
        $next = $extra | Where-Object GamePath -eq $BrowsePath | Select-Object -First 1
        if (!$next) { $next = $extra | Select-Object -First 1 }
    } elseif ($state.PreferredGame) {
        $next = $state.Found | Where-Object GamePath -eq $state.PreferredGame | Select-Object -First 1
    }
    if (!$next) { $next = $state.Found | Where-Object Kind -eq 'Bridge' | Select-Object -First 1 }
    if (!$next) { $next = $state.Found | Select-Object -First 1 }
    Select-Installation $next
    if ($BrowsePath) { Save-InstallationPreference }
}

function Add-SavedGames {
    if (!$state.Install) { return }
    $dialog = [Microsoft.Win32.OpenFileDialog]::new()
    $dialog.Title = 'Add Call of Duty 2 saved games'
    $dialog.Filter = 'Call of Duty 2 saves (*.svg)|*.svg'
    $dialog.Multiselect = $true
    if (!$dialog.ShowDialog($window)) { return }
    $profile = if ($ui.Library.SelectedItem) { $ui.Library.SelectedItem.Data.Profile }
    $imported = @()
    $issues = @()
    foreach ($file in $dialog.FileNames) {
        try {
            $parameters = @{ Installation=$state.Install; Path=$file }
            if ($profile) { $parameters.Profile = $profile }
            $imported += Import-CoD2Save @parameters
        } catch { $issues += ([IO.Path]::GetFileName($file) + ' - ' + $_.Exception.Message) }
    }
    Read-SaveLibrary
    $ui.Search.Clear()
    $key = if ($imported.Count) { $imported[-1].Path }
    Update-Library $key
    if ($issues.Count) { Set-StudioStatus ("Added {0}. {1}" -f $imported.Count,($issues -join ' | ')) -ErrorColor }
    elseif ($imported.Count -eq 1) { Set-StudioStatus ("Added {0} to profile {1}." -f $imported[0].Name,$imported[0].Profile) }
    else { Set-StudioStatus ("Added {0} saved games to profile {1}." -f $imported.Count,$imported[0].Profile) }
}

function Open-CheckpointDialog {
    if (!$ui.KeepSave.IsEnabled) { return }
    $entry = $ui.Library.SelectedItem.Data
    $ui.CopySource.Text = ("Save a copy of {0} in profile {1}." -f $entry.Name,$entry.Profile)
    $ui.CopyName.Text = $entry.Name
    $ui.CopyName.SelectAll()
    $ui.CopyError.Visibility = 'Collapsed'
    $ui.CopyDialog.Visibility = 'Visible'
    $ui.Header.IsEnabled = $false
    $ui.Workspace.IsEnabled = $false
    if ($window.IsActive) { [void]$ui.CopyName.Focus() }
}

function Close-CheckpointDialog {
    $ui.CopyDialog.Visibility = 'Collapsed'
    $ui.Header.IsEnabled = $true
    $ui.Workspace.IsEnabled = $true
    if ($window.IsActive) { [void]$ui.KeepSave.Focus() }
}

function Save-CheckpointCopy {
    $name = $ui.CopyName.Text.Trim()
    if ($ui.CopyDialog.Visibility -ne 'Visible' -or !$name) { return }
    try {
        $copy = Copy-CoD2Save -Installation $state.Install -Save $ui.Library.SelectedItem.Data -Name $name
    } catch {
        $ui.CopyError.Text = $_.Exception.Message
        $ui.CopyError.Visibility = 'Visible'
        return
    }
    Close-CheckpointDialog
    try {
        Read-SaveLibrary
        $ui.Search.Clear()
        Update-Library $copy.Path
        Set-StudioStatus ("Kept {0} in profile {1}." -f $copy.Name,$copy.Profile)
    } catch { Set-StudioStatus ("Kept {0}. Library refresh failed. {1}" -f $copy.Name,$_.Exception.Message) -ErrorColor }
}

function Set-Launching([bool]$Busy) {
    $state.Busy = $Busy
    foreach ($key in @('Library','Search','MissionsTab','SavesTab','InstallButton','RefreshButton','PlayMode','ManualMode','AutoMode')) {
        $ui[$key].IsEnabled = !$Busy
    }
    Update-SessionPanel
}

function Stop-StudioCameraMonitor {
    if (!$state.CameraWatch) { return }
    $cameraTimer.Stop()
    $state.CameraWatch.Process.Dispose()
    $state.CameraWatch = $null
}

function Update-StudioCameraStatus {
    $watch = $state.CameraWatch
    if (!$watch) { return }
    $file = [IO.FileInfo]::new($watch.Log)
    try {
        if ($file.Exists -and $file.LastWriteTimeUtc -ge $watch.StartedUtc -and
            ($file.LastWriteTimeUtc -ne $watch.LastWrite -or $file.Length -ne $watch.LastLength)) {
            # A reused game PID can leave an older log on disk. A fresh worker
            # starts its log with "Waiting for a playable campaign scene."
            $lines = @(Get-Content -LiteralPath $file.FullName -Encoding UTF8 -Tail 12 -ErrorAction Stop)
            $watch.LastWrite = $file.LastWriteTimeUtc
            $watch.LastLength = $file.Length
            $record = $lines | Where-Object {
                $_ -match '^Camera stopped\.|God mode enabled\.$|^Reloading selected checkpoint|^Selected checkpoint ready'
            } | Select-Object -Last 1
            if ($record -match '^Camera stopped\.') {
                Stop-StudioCameraMonitor
                Set-StudioStatus $record -ErrorColor
                return
            } elseif ($record -match 'God mode enabled\.$') {
                $watch.Active = $true
                Set-StudioStatus ("{0} camera active. God mode enabled." -f $watch.Mode)
            } elseif ($record -match '^Reloading selected checkpoint') {
                Set-StudioStatus 'Restoring the checkpoint. Continue through the briefing when it appears.'
            } elseif ($record -match '^Selected checkpoint ready') {
                Set-StudioStatus 'Checkpoint restored. Continue through the mission briefing to activate the camera.'
            }
        }
    } catch [IO.IOException] {
        # A writer may have the log open for a moment. Retry on the next tick.
    } catch [UnauthorizedAccessException] {
        Stop-StudioCameraMonitor
        Set-StudioStatus 'Game started. The camera log could not be read.' -ErrorColor
        return
    }
    if ($watch.Process.HasExited) {
        Stop-StudioCameraMonitor
        if ($watch.Active) { Set-StudioStatus 'Game closed. Camera session ended.' }
        else { Set-StudioStatus 'Game closed before the camera confirmed activation.' }
    }
}

function Start-StudioCameraMonitor($Session) {
    try { $process = [Diagnostics.Process]::GetProcessById([int]$Session.ProcessId) }
    catch [ArgumentException] { Set-StudioStatus 'The game closed before camera activation.'; return }
    try {
        $started = $process.StartTime.ToUniversalTime()
        $expected = [IO.Path]::Combine($Session.GamePath,'CoD2SP_s.exe')
        if ($process.Path -ne $expected -or $started -lt $state.LaunchStartedUtc) {
            $process.Dispose()
            Set-StudioStatus 'The game session ended before the camera controller was ready.'
            return
        }
    } catch {
        $process.Dispose()
        Set-StudioStatus 'The game process is no longer available for camera status.'
        return
    }
    $state.CameraWatch = @{
        Process=$process; StartedUtc=$started; Key=$ui.Library.SelectedItem.Key; Mode=$Session.Mode
        Log=(Join-Path $cameraLogDirectory ("camera-{0}.log" -f $Session.ProcessId))
        Active=$false; LastWrite=[datetime]::MinValue; LastLength=-1
    }
    Set-StudioStatus 'Game started. Continue through the mission briefing to activate the camera.'
    $cameraTimer.Start()
    Update-StudioCameraStatus
}

$cameraTimer = [Windows.Threading.DispatcherTimer]::new()
$cameraTimer.Interval = [TimeSpan]::FromSeconds(1)
$cameraTimer.Add_Tick({ Update-StudioCameraStatus })
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds(200)
$timer.Add_Tick({
    if (!$state.Pending -or !$state.Pending.IsCompleted) { return }
    $timer.Stop()
    try {
        $result = @($state.Job.EndInvoke($state.Pending))
        if ($state.Job.HadErrors) { throw ($state.Job.Streams.Error | Select-Object -Last 1) }
        if (!$result.Count) { throw 'The game returned no launch confirmation.' }
        $session = $result[-1]
        if ($session.Mode -in 'Cinematic','Automatic') { Start-StudioCameraMonitor $session }
        else { Set-StudioStatus ("Session launched. Game process {0}." -f $session.ProcessId) }
    } catch { Set-StudioStatus $_.Exception.GetBaseException().Message -ErrorColor }
    finally {
        $state.Job.Dispose()
        $state.Job = $null; $state.Pending = $null
        Set-Launching $false
    }
})

function Start-SelectedSession {
    if (!$ui.LaunchButton.IsEnabled -or !$ui.Library.SelectedItem) { return }
    Stop-StudioCameraMonitor
    $state.LaunchStartedUtc = [datetime]::UtcNow
    $selected = $ui.Library.SelectedItem
    $params = @{ Installation=$state.Install; Mode=(Get-CameraChoice) }
    if ($state.Tab -eq 'Saves') { $params.Save = $selected.Data } else { $params.Mission = $selected.Data.Id }
    Set-Launching $true
    Set-StudioStatus ("Starting {0}..." -f $selected.Title)
    try {
        $state.Job = [PowerShell]::Create()
        $start = { param($BackendFile, $Arguments)
            $ErrorActionPreference = 'Stop'
            . $BackendFile
            Start-CoD2Session @Arguments
        }
        [void]$state.Job.AddScript($start.ToString()).AddArgument($backend).AddArgument($params)
        $state.Pending = $state.Job.BeginInvoke()
        $timer.Start()
    } catch {
        if ($state.Job) { $state.Job.Dispose(); $state.Job=$null }
        Set-Launching $false
        Set-StudioStatus $_.Exception.Message -ErrorColor
    }
}

$ui.MissionsTab.Add_Click({ Select-StudioTab 'Missions' })
$ui.SavesTab.Add_Click({ Select-StudioTab 'Saves' })
$ui.ImportSaves.Add_Click({ try { Add-SavedGames } catch { Set-StudioStatus $_.Exception.Message -ErrorColor } })
$ui.KeepSave.Add_Click({ Open-CheckpointDialog })
$ui.CopyCancel.Add_Click({ Close-CheckpointDialog })
$ui.CopyConfirm.Add_Click({ Save-CheckpointCopy })
$ui.CopyName.Add_TextChanged({
    $ui.CopyError.Visibility = 'Collapsed'
    $ui.CopyConfirm.IsEnabled = $ui.CopyName.Text.Trim().Length -gt 0
})
$ui.CopyName.Add_KeyDown({ param($sender,$eventArgs)
    if ($eventArgs.Key -eq 'Enter') { $eventArgs.Handled = $true; Save-CheckpointCopy }
})
$ui.CopyDialog.Add_KeyDown({ param($sender,$eventArgs)
    if ($eventArgs.Key -eq 'Escape') { $eventArgs.Handled = $true; Close-CheckpointDialog }
})
$ui.RefreshButton.Add_Click({ try { Find-Installations } catch { Set-StudioStatus $_.Exception.Message -ErrorColor } })
$ui.InstallButton.Add_Click({ $ui.InstallPopup.IsOpen = !$ui.InstallPopup.IsOpen })
$ui.BrowseInstall.Add_Click({
    $ui.InstallPopup.IsOpen = $false
    $chooser = [Windows.Forms.FolderBrowserDialog]::new()
    $owner = [Windows.Forms.NativeWindow]::new()
    try {
        $owner.AssignHandle([Windows.Interop.WindowInteropHelper]::new($window).Handle)
        $chooser.Description = 'Choose a Call of Duty 2, Steam, or Steam library folder.'
        $chooser.ShowNewFolderButton = $false
        if ($chooser.ShowDialog($owner) -eq 'OK') { Find-Installations $chooser.SelectedPath }
    } catch { Set-StudioStatus $_.Exception.Message -ErrorColor } finally { $owner.ReleaseHandle(); $chooser.Dispose() }
})
$ui.Search.Add_TextChanged({ Update-Library })
$ui.Library.Add_SelectionChanged({ if (!$state.Rebinding) { Update-SessionPanel } })
foreach ($key in @('PlayMode','ManualMode','AutoMode')) { $ui[$key].Add_Checked({ Update-SessionPanel }) }
$ui.LaunchButton.Add_Click({ Start-SelectedSession })
$window.Add_Closing({ param($sender,$eventArgs)
    if ($state.Busy) { $eventArgs.Cancel = $true; Set-StudioStatus 'Starting the game. The launcher can close when startup finishes.' }
    else { Stop-StudioCameraMonitor }
})

foreach ($image in @(@('HeroArt','field-camera.jpg'),@('WindowIcon','campaign-studio.ico'))) {
    $location = Join-Path $PSScriptRoot ('assets\' + $image[1])
    if (Test-Path -LiteralPath $location -PathType Leaf) {
        $bitmap = [Windows.Media.Imaging.BitmapImage]::new([Uri]::new($location))
        if ($image[0] -eq 'WindowIcon') { $window.Icon = $bitmap } else { $ui.HeroArt.Source = $bitmap }
    }
}
$state.Missions = @(foreach ($mission in (Get-CoD2Missions)) {
    [pscustomobject]@{
        Key=$mission.Id; Title=$mission.Name; Detail=($mission.Campaign + '   /   ' + $mission.Chapter)
        Data=$mission; IndexLabel=('{0:D2}' -f [int]$mission.Number)
    }
})
Select-StudioTab 'Missions'
try { Find-Installations } catch { Set-StudioStatus $_.Exception.Message -ErrorColor }
if ($MyInvocation.InvocationName -ne '.') { [void]$window.ShowDialog() }
