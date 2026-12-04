$script:CoD2LauncherDirectory = $PSScriptRoot

function Test-CoD2GameDirectory([string]$Path) {
    $Path -and [IO.File]::Exists((Join-Path $Path 'CoD2SP_s.exe')) -and
        [IO.File]::Exists((Join-Path $Path 'main/iw_00.iwd'))
}

function Get-CoD2Installations {
    param([string]$SteamPath)
    $clients = @(
        if ($SteamPath -and [IO.File]::Exists((Join-Path $SteamPath 'steam.exe'))) { $SteamPath }
        foreach ($reg in 'HKCU:\Software\Valve\Steam','HKLM:\SOFTWARE\WOW6432Node\Valve\Steam','HKLM:\SOFTWARE\Valve\Steam') {
            $values = Get-ItemProperty -LiteralPath $reg -ErrorAction SilentlyContinue
            if ($values) { $values | Select-Object -ExpandProperty SteamPath -ErrorAction SilentlyContinue
                           $values | Select-Object -ExpandProperty InstallPath -ErrorAction SilentlyContinue }
        }
        if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} 'Steam' }
    ) | Where-Object { $_ -and [IO.File]::Exists((Join-Path $_ 'steam.exe')) } | Select-Object -Unique
    $client = $clients | Select-Object -First 1
    $libraries = @(
        if ($SteamPath) { $SteamPath }
        $libraryClients = if ($SteamPath) {
            if ([IO.File]::Exists((Join-Path $SteamPath 'steam.exe'))) { $SteamPath }
        } else { $clients }
        foreach ($root in $libraryClients) {
            $root
            $vdf = Join-Path $root 'steamapps/libraryfolders.vdf'
            if ([IO.File]::Exists($vdf)) {
                foreach ($match in [regex]::Matches([IO.File]::ReadAllText($vdf), '(?m)^\s*"(?:path|\d+)"\s*"([^"]+)"')) {
                    $match.Groups[1].Value.Replace('\\','\')
                }
            }
        }
    ) | Where-Object { [IO.Path]::IsPathRooted($_) } | Select-Object -Unique
    $bridge = Join-Path $env:LOCALAPPDATA 'AMDLSS5/CallOfDuty2/Game'
    $candidates = @(
        if ($SteamPath) { $SteamPath }
        if (!$SteamPath) { $bridge }
        foreach ($library in $libraries) {
            $manifest = Join-Path $library 'steamapps/appmanifest_2630.acf'
            if ([IO.File]::Exists($manifest)) {
                $entry = [regex]::Match([IO.File]::ReadAllText($manifest), '(?im)^\s*"installdir"\s*"([^"\\/]+)"')
                if ($entry.Success -and $entry.Groups[1].Value -notin '.', '..') {
                    Join-Path $library ('steamapps/common/' + $entry.Groups[1].Value)
                }
            }
            Join-Path $library 'steamapps/common/Call of Duty 2'
        }
    )
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in $candidates) {
        if (!(Test-CoD2GameDirectory $candidate)) { continue }
        $full = (Get-Item -LiteralPath $candidate).FullName
        if (!$seen.Add($full)) { continue }
        $isBridge = [IO.File]::Exists((Join-Path $full 'cod2-amdlss5.dll')) -and
                    [IO.File]::Exists((Join-Path $full 'AMDLSS5-CoD2/ponte/amdlss5_ponte64.exe'))
        [pscustomobject]@{
            Name = if ($isBridge) { 'AMDLSS5' } else { 'Steam' }
            Kind = if ($isBridge) { 'Bridge' } else { 'Steam' }
            GamePath = $full
            SteamPath = $client
        }
    }
}

function Get-CoD2Missions {
    Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $script:CoD2LauncherDirectory 'missions.json') |
        ConvertFrom-Json | ForEach-Object { $_ }
}

function Get-CoD2PlayerRoots($Installation) {
    $game = [IO.Path]::GetFullPath($Installation.GamePath)
    $programDirs = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ }
    foreach ($dir in $programDirs) {
        if ($game.StartsWith(($dir.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
            $relative = $game.Substring([IO.Path]::GetPathRoot($game).Length)
            $virtual = Join-Path (Join-Path $env:LOCALAPPDATA 'VirtualStore') (Join-Path $relative 'main/players')
            if ([IO.Directory]::Exists($virtual)) { $virtual }
            break
        }
    }
    Join-Path $game 'main/players'
}

function Test-CoD2Name([string]$Name) {
    $Name -match "^[\p{L}\p{N}_-][\p{L}\p{N} _.'()-]*$" -and
        !$Name.EndsWith('.') -and !$Name.EndsWith(' ') -and $Name -notmatch '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|$)'
}

function Get-CoD2Profiles {
    param([Parameter(Mandatory)]$Installation)
    $roots = @(Get-CoD2PlayerRoots $Installation)
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($players in $roots) {
        $active = Join-Path $players 'active.txt'
        if ([IO.File]::Exists($active)) {
            $name = [IO.File]::ReadAllText($active).Trim()
            if ((Test-CoD2Name $name) -and $seen.Add($name)) { $name }
            break
        }
    }
    foreach ($players in $roots) {
        if (![IO.Directory]::Exists($players)) { continue }
        foreach ($dir in Get-ChildItem -LiteralPath $players -Directory) {
            if ((Test-CoD2Name $dir.Name) -and $seen.Add($dir.Name)) { $dir.Name }
        }
    }
}

function Read-CoD2SaveMap([string]$Path) {
    # Version 153 and the zero-terminated map name identify Steam SP save files.
    # The .svg extension is also used by unrelated XML images.
    $header = New-Object byte[] 96
    $stream = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try {
        if ($stream.Length -le 96 -or $stream.Read($header,0,96) -ne 96 -or
            [BitConverter]::ToUInt32($header,0) -ne 153) { return }
        $end = [Array]::IndexOf($header, [byte]0, 32, 64)
        if ($end -le 32) { return }
        $map = [Text.Encoding]::ASCII.GetString($header,32,$end-32)
        if ($map -match '^[a-zA-Z0-9_-]+$') { $map }
    } finally { $stream.Dispose() }
}

function New-CoD2SaveRecord([IO.FileInfo]$File, [string]$Profile, [string]$Prefix, [string]$Map) {
    [pscustomobject]@{ Name=$File.BaseName; Id=($Prefix + $File.BaseName); Profile=$Profile
        Path=$File.FullName; Modified=$File.LastWriteTime; Map=$Map }
}

function Get-CoD2Saves {
    param([Parameter(Mandatory)]$Installation, [string]$Profile)
    $profiles = if ($Profile) {
        if (!(Test-CoD2Name $Profile)) { throw 'Invalid player profile.' }
        $Profile
    } else { Get-CoD2Profiles -Installation $Installation }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $items = foreach ($players in Get-CoD2PlayerRoots $Installation) {
        foreach ($player in $profiles) {
            $saveDir = Join-Path $players "$player/save"
            foreach ($prefix in '', 'autosave/') {
                $directory = if ($prefix) { Join-Path $saveDir 'autosave' } else { $saveDir }
                if (![IO.Directory]::Exists($directory)) { continue }
                foreach ($file in Get-ChildItem -LiteralPath $directory -File -Filter '*.svg') {
                    if (!(Test-CoD2Name $file.BaseName) -or !$seen.Add("$player/$prefix$($file.Name)")) { continue }
                    try { $map = Read-CoD2SaveMap $file.FullName } catch [IO.IOException] { continue }
                    if ($map) { New-CoD2SaveRecord $file $player $prefix $map }
                }
            }
        }
    }
    $items | Where-Object { $_ } | Sort-Object Modified -Descending
}

function Import-CoD2Save {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Installation, [Parameter(Mandatory)][string]$Path, [string]$Profile, [string]$Name)
    $source = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($source.Extension -ne '.svg' -or !(Read-CoD2SaveMap $source.FullName)) {
        throw 'Choose a Call of Duty 2 single-player .svg save (Steam version 1.3).'
    }
    if (!$Profile) { $Profile = Get-CoD2Profiles $Installation | Select-Object -First 1 }
    if (!$Profile) { $Profile = 'Player' }
    if (!(Test-CoD2Name $Profile)) { throw 'Invalid player profile.' }
    $players = Get-CoD2PlayerRoots $Installation | Select-Object -First 1
    $saveDir = Join-Path $players "$Profile/save"
    [void][IO.Directory]::CreateDirectory($saveDir)
    if ($Name -and (!(Test-CoD2Name $Name) -or $Name.Length -gt 40)) {
        throw 'Use a save name up to 40 characters, starting with a letter, digit, hyphen or underscore.'
    }
    $stem = if ($Name) { $Name } else { $source.BaseName -replace '[^a-zA-Z0-9_-]','_' }
    if ($stem.Length -gt 40) { $stem = $stem.Substring(0,40) }
    if (!(Test-CoD2Name $stem)) { $stem = 'imported_save' }
    $temp = Join-Path $saveDir (([guid]::NewGuid().ToString('N')) + '.tmp')
    $existing = @{}
    foreach ($root in Get-CoD2PlayerRoots $Installation) {
        $other = Join-Path $root "$Profile/save"
        if ([IO.Directory]::Exists($other)) {
            foreach ($f in [IO.Directory]::EnumerateFiles($other,'*.svg')) { $existing[[IO.Path]::GetFileName($f)] = $true }
        }
    }
    try {
        $inputStream = [IO.File]::Open($source.FullName,'Open','Read','Read')
        try {
            $outputStream = [IO.File]::Open($temp,'CreateNew','Write','None')
            try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose() }
        } finally { $inputStream.Dispose() }
        $map = Read-CoD2SaveMap $temp
        if (!$map) { throw 'The source save changed during import.' }
        for ($i=0; ; $i++) {
            $name = if ($i) { "${stem}_$i.svg" } else { "$stem.svg" }
            if ($existing.ContainsKey($name)) { continue }
            $target = Join-Path $saveDir $name
            try { [IO.File]::Move($temp,$target); break }
            catch [IO.IOException] { if (![IO.File]::Exists($target)) { throw } }
        }
        New-CoD2SaveRecord (Get-Item -LiteralPath $target) $Profile '' $map
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}

function Resolve-CoD2Save($Installation, $Save) {
    if (!$Save.Profile -or !$Save.Id -or !$Save.Path) { throw 'Select a saved game first.' }
    $entry = Get-CoD2Saves $Installation -Profile $Save.Profile | Where-Object {
        $_.Id -eq $Save.Id -and $_.Path -eq $Save.Path
    } | Select-Object -First 1
    if (!$entry) { throw 'This save is no longer available in the selected installation. Refresh the list.' }
    $entry
}

function Copy-CoD2Save {
    param([Parameter(Mandatory)]$Installation, [Parameter(Mandatory)]$Save, [Parameter(Mandatory)][string]$Name)
    $entry = Resolve-CoD2Save $Installation $Save
    Import-CoD2Save -Installation $Installation -Path $entry.Path -Profile $entry.Profile -Name $Name
}

function Get-CoD2SessionArguments($Mode, $Mission, $Save, $Profile) {
    if ($Mission -and $Save) { throw 'Select either a mission or a saved game.' }
    $camera = $Mode -in 'Cinematic', 'Automatic'
    if ($camera -and !$Mission -and !$Save) { throw 'Choose a mission or saved game before starting the camera.' }
    if ($Mission -and $Mission -notin (Get-CoD2Missions).Id) { throw 'Unknown campaign mission.' }
    if (!(Test-CoD2Name $Profile)) { throw 'Invalid player profile.' }
    '+set', 'com_playerProfile', $Profile
    if ($Mission -or $Save) { '+set','logfile','2' }
    if ($camera) {
        '+set','developer','1','+set','thereisacow','1337','+set','sv_cheats','1'
    }
    if ($Save) {
        # A cold devmap on a .svg can leave G_LoadGame's filename empty.
        # Load the actual save first. The camera controller enables the
        # developer map after the engine confirms this checkpoint is loaded.
        '+loadgame', $Save.Id
        '+set','cl_paused','0'
    } elseif ($Mission) {
        if ($camera) { '+devmap', $Mission } else { '+map', $Mission }
    }
}

function Wait-CoD2CampaignLoad([Diagnostics.Process]$GameProcess, [bool]$ExpectMap,
        [Diagnostics.Process]$CameraWorker, [datetime]$WorkerStarted, [string]$ExpectedMap) {
    if (!('AMDDLSS5Cod2.GameStartup' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
namespace AMDDLSS5Cod2 {
    public static class GameStartup {
        private delegate bool WindowVisitor(IntPtr h, IntPtr context);
        [DllImport("user32.dll")] private static extern bool EnumWindows(WindowVisitor visitor, IntPtr context);
        [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, WindowVisitor visitor, IntPtr context);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out int pid);
        [DllImport("user32.dll",CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr h,StringBuilder name,int max);
        [DllImport("user32.dll",CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr h,StringBuilder text,int max);
        [DllImport("user32.dll")] private static extern IntPtr GetDlgItem(IntPtr h,int id);
        [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="SendMessageTimeoutW")] private static extern IntPtr ReadText(
            IntPtr h, uint msg, UIntPtr max, StringBuilder buffer, uint flags, uint timeout, out UIntPtr result);
        [DllImport("user32.dll",EntryPoint="SendMessageTimeoutW")] private static extern IntPtr Send(
            IntPtr h, uint msg, UIntPtr wparam, IntPtr lparam, uint flags, uint timeout, out UIntPtr result);
        private static void Query(IntPtr input, string command) {
            if (input == IntPtr.Zero || String.IsNullOrEmpty(command)) return;
            var cls=new StringBuilder(32); GetClassName(input,cls,32);
            if (cls.ToString()!="Edit") return;
            UIntPtr result;
            // Leave any text the player is typing in the engine console intact.
            if (Send(input,14,UIntPtr.Zero,IntPtr.Zero,2,160,out result)==IntPtr.Zero || result!=UIntPtr.Zero) return;
            IntPtr text=Marshal.StringToHGlobalUni(command);
            try {
                if (Send(input,12,UIntPtr.Zero,text,2,160,out result)!=IntPtr.Zero && result!=UIntPtr.Zero)
                    Send(input,0x102,(UIntPtr)13,(IntPtr)1,2,160,out result);
            } finally { Marshal.FreeHGlobal(text); }
        }
        public static string Probe(int gamePid, string command) {
            string error = null, output = "";
            IntPtr input=IntPtr.Zero;
            EnumWindows(delegate(IntPtr h, IntPtr ignored) {
                int pid; GetWindowThreadProcessId(h,out pid);
                if (pid != gamePid) return true;
                var name=new StringBuilder(128); GetClassName(h,name,128);
                if (name.ToString()=="#32770") {
                    var caption=new StringBuilder(256); GetWindowText(h,caption,256);
                    if (caption.ToString().IndexOf("Error",StringComparison.OrdinalIgnoreCase)>=0) {
                        error=caption.ToString();
                        EnumChildWindows(h, delegate(IntPtr child,IntPtr unused) {
                            var cls=new StringBuilder(128); GetClassName(child,cls,128);
                            if(cls.ToString()=="Static") {
                                var msg=new StringBuilder(1024); UIntPtr size;
                                ReadText(child,13,(UIntPtr)1024,msg,2,100,out size);
                                if(msg.Length>0) error += " " + msg.ToString().Trim();
                            }
                            return true;
                        },IntPtr.Zero);
                        return false;
                    }
                } else if (name.ToString()=="Call of Duty 2 WinConsole") {
                    input=GetDlgItem(h,101);
                    var buf=new StringBuilder(65536); UIntPtr size;
                    if(ReadText(GetDlgItem(h,100),13,(UIntPtr)65536,buf,2,160,out size)!=IntPtr.Zero) output=buf.ToString();
                }
                return true;
            },IntPtr.Zero);
            if (error != null) return "GAME_ERROR: " + error;
            Query(input,command);
            return output;
        }
    }
}
'@
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $marker = 'cod2studio_ready_' + [guid]::NewGuid().ToString('N')
    $nextQuery = 1000
    $nextLogCheck = 0
    $gameLog = Join-Path (Split-Path $GameProcess.MainModule.FileName -Parent) 'main/console.log'
    $cameraLog = Join-Path $env:LOCALAPPDATA ("AMDDLSS5Cod2/Logs/camera-{0}.log" -f $GameProcess.Id)
    do {
        if ($GameProcess.HasExited) { throw 'Call of Duty 2 exited during startup.' }
        $command = ''
        if ($ExpectMap -and !$CameraWorker -and $ExpectedMap -and $timer.ElapsedMilliseconds -ge $nextQuery) {
            $command = "echo $marker;sv_running;mapname"
            $nextQuery = $timer.ElapsedMilliseconds + 2000
        }
        $state = [AMDDLSS5Cod2.GameStartup]::Probe($GameProcess.Id,$command)
        if ($state.StartsWith('GAME_ERROR: ')) { throw $state.Substring(12) }
        if ($CameraWorker) {
            # The first Load time belongs to the ordinary checkpoint. Only
            # acknowledge its developer-mode reload once the helper confirms it.
            if ([IO.File]::Exists($cameraLog) -and [IO.File]::GetLastWriteTimeUtc($cameraLog) -ge $WorkerStarted) {
                try { $report = [IO.File]::ReadAllText($cameraLog) } catch [IO.IOException] { $report = '' }
                if ($report -match '(?m)^Camera stopped\.\s*(.+)$') { throw $Matches[1] }
                if ($report -match '(?m)^Selected checkpoint ready for camera\.\s*$') { return }
            }
            if ($CameraWorker.HasExited) { throw 'The camera controller exited before confirming this checkpoint.' }
        } elseif (!$ExpectMap -or $state -match '(?im)^Load time:\s*\d+\s*msec') { return }
        elseif ($ExpectedMap) {
            # Some game builds clear their WinConsole when they publish the
            # working directory. The file log retains the completed map load.
            if ($timer.ElapsedMilliseconds -ge $nextLogCheck -and [IO.File]::Exists($gameLog)) {
                $nextLogCheck = $timer.ElapsedMilliseconds + 1000
                try {
                    if ([IO.File]::GetLastWriteTimeUtc($gameLog) -ge $GameProcess.StartTime.ToUniversalTime()) {
                        $stream = [IO.File]::Open($gameLog,'Open','Read','ReadWrite')
                        try {
                            $reader = [IO.StreamReader]::new($stream)
                            $header = $reader.ReadLine()
                            if ($header -match '^logfile opened on (.+)$') {
                                $opened = [datetime]::MinValue
                                $date = $Matches[1] -replace '\s+', ' '
                                $format = [Globalization.CultureInfo]::InvariantCulture
                                if ([datetime]::TryParseExact($date,'ddd MMM d HH:mm:ss yyyy',$format,'AllowWhiteSpaces',[ref]$opened) -and
                                    $opened -ge $GameProcess.StartTime.AddSeconds(-1)) {
                                    $record = $reader.ReadToEnd()
                                    $mapPattern = '(?ims)^Server: ' + [regex]::Escape($ExpectedMap) + '[ \t]*\r?$.*?^Load time:\s*\d+\s*msec'
                                    if ($record -match $mapPattern) { return }
                                }
                            }
                        } finally { $stream.Dispose() }
                    }
                } catch [IO.IOException] { }
            }
            # The stock console clears its text after loading. A response to
            # this launch's marker confirms both the server and the chosen map.
            $replies = [regex]::Matches($state,"(?m)^$marker[ \t]*\r?$")
            if ($replies.Count) {
                $reply = $state.Substring($replies[$replies.Count-1].Index)
                $map = [regex]::Escape($ExpectedMap)
                if ($reply -match '(?im)^"sv_running" is:\s*"1(?:\^\d)?"' -and
                    $reply -match ('(?im)^"mapname" is:\s*"' + $map + '(?:\^\d)?"')) { return }
            }
        }
        Start-Sleep -Milliseconds 250
    } while ($timer.Elapsed.TotalSeconds -lt 100)
    if ($CameraWorker) { throw 'The camera controller has not confirmed the selected checkpoint. Check the game window.' }
    throw 'The campaign has not confirmed that the level loaded. Check the game window.'
}

function Start-CoD2Session {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Installation, [string]$Mission, $Save,
        [ValidateSet('Play','Cinematic','Automatic')][string]$Mode='Play', [string]$Profile)
    $ErrorActionPreference = 'Stop'
    $game = $Installation.GamePath
    if (!(Test-CoD2GameDirectory $game)) { throw 'The selected Call of Duty 2 installation is no longer available.' }
    $cameraScript = Join-Path (Split-Path $script:CoD2LauncherDirectory) 'cinematic/Start-Camera.ps1'
    if ($Mode -ne 'Play' -and ![IO.File]::Exists($cameraScript)) { throw 'Camera controller is missing from this copy of the launcher.' }
    if ($Save) {
        $Save = Resolve-CoD2Save $Installation $Save
        $Profile = $Save.Profile
    }
    if (!$Profile) { $Profile = Get-CoD2Profiles $Installation | Select-Object -First 1 }
    if (!$Profile) { $Profile = 'Player' }
    $tokens = @(Get-CoD2SessionArguments $Mode $Mission $Save $Profile)
    $lock = [Threading.Mutex]::new($false,'Local\AMDDLSS5Cod2CampaignLaunch')
    $owned = $false
    try {
        try { $owned = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
        if (!$owned) { throw 'A campaign launch is already in progress.' }
        if (Get-Process CoD2SP_s,CoD2MP_s -ErrorAction SilentlyContinue) {
            throw 'Call of Duty 2 is already open. Exit the game before launching a different session.'
        }
        $players = Get-CoD2PlayerRoots $Installation | Select-Object -First 1
        [void][IO.Directory]::CreateDirectory((Join-Path $players $Profile))
        $active = Join-Path $players 'active.txt'
        $savedProfile = if ([IO.File]::Exists($active)) { ,([IO.File]::ReadAllBytes($active)) }
        $changeProfile = ![IO.File]::Exists($active) -or [IO.File]::ReadAllText($active).Trim() -cne $Profile
        $staging = Join-Path $players (([guid]::NewGuid().ToString('N')) + '.tmp')
        $process = $null
        try {
            if ($changeProfile) {
                [IO.File]::WriteAllText($staging,$Profile,[Text.UTF8Encoding]::new($false))
                if ([IO.File]::Exists($active)) { [IO.File]::Replace($staging,$active,$staging+'.old') }
                else { [IO.File]::Move($staging,$active) }
            }
            if ($Installation.SteamPath -and !(Get-Process steam -ErrorAction SilentlyContinue)) {
                $steam = Join-Path $Installation.SteamPath 'steam.exe'
                if ([IO.File]::Exists($steam)) {
                    Start-Process -FilePath $steam -ArgumentList '-silent' -WindowStyle Hidden
                    # The Steam bootstrap process can exist before SteamAPI is ready.
                    # Wait for the signed-in client so the game retains its launch arguments.
                    $deadline = [Diagnostics.Stopwatch]::StartNew()
                    do {
                        $client = Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam\ActiveProcess' -ErrorAction SilentlyContinue
                        if ($client -and $client.ActiveUser -and $client.pid -and
                            (Get-Process -Id $client.pid -ErrorAction SilentlyContinue | Where-Object ProcessName -eq 'steam')) { break }
                        if ($deadline.Elapsed.TotalSeconds -ge 60) { throw 'Steam is starting. Sign in to the Steam client, then launch the campaign again.' }
                        Start-Sleep -Milliseconds 250
                    } while ($true)
                }
            }
            if ($Installation.Kind -eq 'Bridge') {
                $launcher = Join-Path (Split-Path $script:CoD2LauncherDirectory) 'bridge/Start-BridgeGame.ps1'
                $process = & $launcher -GameDirectory $game -GameArguments $tokens -SteamDirectory $Installation.SteamPath
            } else {
                $start = [Diagnostics.ProcessStartInfo]::new((Join-Path $game 'CoD2SP_s.exe'))
                $start.WorkingDirectory = $game
                $start.UseShellExecute = $false
                # All user-selected tokens come from the validated mission, save and profile lists.
                $start.Arguments = ($tokens | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
                $start.EnvironmentVariables['SteamAppId'] = '2630'
                $start.EnvironmentVariables['SteamGameId'] = '2630'
                if ($Installation.SteamPath) {
                    $start.EnvironmentVariables['PATH'] = $Installation.SteamPath + ';' + $start.EnvironmentVariables['PATH']
                }
                $process = [Diagnostics.Process]::Start($start)
            }
            if (!$process -or $process.HasExited) { throw 'Call of Duty 2 exited during startup. Check the game and Steam client.' }
        } catch {
            if ($changeProfile -and (!$process -or $process.HasExited) -and [IO.File]::Exists($active) -and
                [IO.File]::ReadAllText($active) -ceq $Profile) {
                if ($null -ne $savedProfile) { [IO.File]::WriteAllBytes($active,$savedProfile) }
                else { [IO.File]::Delete($active) }
            }
            throw
        } finally {
            foreach ($path in $staging, ($staging+'.old')) {
                if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
            }
        }
        $expectedMap = if ($Save) { $Save.Map } else { $Mission }
        Wait-CoD2CampaignLoad $process ([bool]$expectedMap) -ExpectedMap $expectedMap
        if ($Mode -ne 'Play') {
            $worker = [Diagnostics.ProcessStartInfo]::new("$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe")
            $worker.UseShellExecute = $false
            $worker.CreateNoWindow = $true
            $worker.WindowStyle = 'Hidden'
            $worker.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$cameraScript`" -GameProcessId $($process.Id) -GamePath `"$game`" -Mode $Mode"
            if ($Save) { $worker.Arguments += " -SavePath `"players/$Profile/save/$($Save.Id).svg`"" }
            $workerStarted = [datetime]::UtcNow
            $controller = [Diagnostics.Process]::Start($worker)
            if ($Save) { Wait-CoD2CampaignLoad $process $true $controller $workerStarted }
        }
        [pscustomobject]@{ ProcessId=$process.Id; GamePath=$game; Mode=$Mode }
    } finally {
        if ($owned) { $lock.ReleaseMutex() }
        $lock.Dispose()
    }
}
