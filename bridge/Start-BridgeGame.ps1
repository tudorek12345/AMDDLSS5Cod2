param(
    [Parameter(Mandatory)][string]$GameDirectory,
    [string[]]$GameArguments = @(),
    [string]$SteamDirectory
)
$ErrorActionPreference = 'Stop'
function Set-CoD2NeuralOnly([Diagnostics.Process]$GameProcess) {
    # The 2.5.0 x86 bridge must start enabled for the neural renderer to work.
    # Send the End menu's explicit FG-Off command once per launch.
    $name = "Local\AMDLSS5_FG_$($GameProcess.Id)_Canal"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $channel = $null
    $state = $null
    $sentAt = $null
    try {
        while (!$GameProcess.HasExited -and $clock.Elapsed.TotalSeconds -lt 60) {
            if (!$channel) {
                try {
                    $channel = [IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($name, [IO.MemoryMappedFiles.MemoryMappedFileRights]::ReadWrite)
                } catch [IO.FileNotFoundException] {
                    Start-Sleep -Milliseconds 100
                    continue
                }
                $state = $channel.CreateViewAccessor(0, 0, [IO.MemoryMappedFiles.MemoryMappedFileAccess]::ReadWrite)
            }
            # The mapping is initially zero until the bridge publishes its header.
            if ($state.Capacity -ge 0x1A8 -and $state.ReadUInt32(0x70) -eq 0x3946524E -and
                $state.ReadUInt32(0x74) -eq 0x1A8 -and $state.ReadUInt32(0x78) -eq $GameProcess.Id -and
                $state.ReadUInt32(0xE0) -eq 1) {
                $submitted = $state.ReadUInt32(0xE8)
                if ($submitted -gt 0) {
                    if ($null -eq $sentAt) {
                        $sequence = [uint32](2147483648 + (($state.ReadUInt32(0x144) + 1L) -band 0x7FFFFFFF))
                        $state.Write(0x140, [uint32]2)
                        [Threading.Thread]::MemoryBarrier()
                        $state.Write(0x144, $sequence)
                        $sentAt = $submitted
                    } elseif ($submitted -ne $sentAt -and $state.ReadUInt32(0x100) -eq 4) {
                        return $true
                    }
                }
            }
            Start-Sleep -Milliseconds 100
        }
        return $false
    } finally {
        if ($state) { $state.Dispose() }
        if ($channel) { $channel.Dispose() }
    }
}

& {
    $game = (Resolve-Path -LiteralPath $GameDirectory -ErrorAction Stop).Path
    if (Get-Process CoD2SP_s,CoD2MP_s -ErrorAction SilentlyContinue) {
        throw 'Close the running Call of Duty 2 window before starting this copy.'
    }
    $launch = [Diagnostics.ProcessStartInfo]::new((Join-Path $game 'CoD2SP_s.exe'))
    $launch.WorkingDirectory = $game
    $launch.UseShellExecute = $false
    $launch.Arguments = '+set r_fullscreen 0 +set r_rendererPreference dx9 +set r_aaSamples 1 +set in_mouse 1 +set com_maxfps 30 +set logfile 2'
    foreach ($arg in $GameArguments) {
        if ($arg -match '[";\x00-\x1F]' -or $arg.EndsWith('\')) { throw 'Invalid CoD2 argument.' }
        if ($arg -match '\s') { $launch.Arguments += ' "' + $arg + '"' }
        else { $launch.Arguments += ' ' + $arg }
    }
    $launch.EnvironmentVariables['SteamAppId'] = '2630'
    $launch.EnvironmentVariables['SteamGameId'] = '2630'
    if (!$SteamDirectory) { $SteamDirectory = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath }
    if ($SteamDirectory) { $launch.EnvironmentVariables['PATH'] = $SteamDirectory + ';' + $launch.EnvironmentVariables['PATH'] }
    $launch.EnvironmentVariables['__COMPAT_LAYER'] = 'HIGHDPIAWARE'
    if (!('CoD2Borderless' -as [type])) { Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class CoD2Borderless {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll", EntryPoint="GetWindowLongW")] static extern int GetWindowLong(IntPtr window, int index);
    [DllImport("user32.dll", EntryPoint="SetWindowLongW")] static extern int SetWindowLong(IntPtr window, int index, int value);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
    public static bool Fit(IntPtr window, int x, int y, int width, int height) {
        Rect client;
        if (window == IntPtr.Zero || !GetClientRect(window, out client) || client.Right < width - 32) return false;
        int style = GetWindowLong(window, -16);
        SetWindowLong(window, -16, (style & ~0x00C40000) | unchecked((int)0x80000000));
        return SetWindowPos(window, IntPtr.Zero, x, y, width, height, 0x0034);
    }
}
'@
    }
    [void][CoD2Borderless]::SetProcessDPIAware()
    Add-Type -AssemblyName System.Windows.Forms
    $display = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $desiredMode = "$($display.Width)x$($display.Height)"
    $launch.Arguments = "+set r_mode $desiredMode +set vid_xpos $($display.X) +set vid_ypos $($display.Y) " + $launch.Arguments
    $process = [Diagnostics.Process]::Start($launch)
    if ($process) {
        for ($attempt = 0; $attempt -lt 100; $attempt++) {
            Start-Sleep -Milliseconds 200
            $process.Refresh()
            if ($process.HasExited) { break }
            if ([CoD2Borderless]::Fit($process.MainWindowHandle, $display.X, $display.Y, $display.Width, $display.Height)) { break }
        }
    }
    if (!$process.HasExited) {
        $shim = Join-Path $game 'cod2-amdlss5.dll'
        $routeLog = Join-Path $game 'bridge-route.log'
        try {
            if ((Get-FileHash -LiteralPath $shim).Hash -eq '36F1E82B8E46D79773557B4421F6E3F8443C4D8ACF3B2001267F5253226C5C1F') {
                $paused = Set-CoD2NeuralOnly $process
                if (!$paused -and !$process.HasExited) { Add-Content -LiteralPath $routeLog -Value 'The bridge did not confirm the startup frame-generation preference.' }
            }
        } catch {
            Write-Warning "Frame-generation preference could not be applied. $($_.Exception.Message)"
        }
    }
    $process
}
