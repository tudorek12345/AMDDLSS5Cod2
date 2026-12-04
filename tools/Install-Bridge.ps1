[CmdletBinding()]
param(
    [string]$SteamGame,
    [Parameter(Mandatory)][string]$DgVoodooD3D9,
    [string]$AmdlssPayload = (Join-Path $env:LOCALAPPDATA 'Programs/AMDLSS5-2.5.0/payload'),
    [string]$Destination = (Join-Path $env:LOCALAPPDATA 'AMDLSS5/CallOfDuty2/Game')
)
$ErrorActionPreference = 'Stop'
$bridge = Join-Path (Split-Path $PSScriptRoot -Parent) 'bridge'
if (!$SteamGame) {
    . (Join-Path (Split-Path $PSScriptRoot -Parent) 'launcher/Backend.ps1')
    $installation = Get-CoD2Installations | Where-Object Kind -eq 'Steam' | Select-Object -First 1
    if (!$installation) { throw 'Steam app 2630 was not found. Supply the game folder with -SteamGame.' }
    $SteamGame = $installation.GamePath
}
$SteamGame = (Get-Item -LiteralPath $SteamGame).FullName
$Destination = [IO.Path]::GetFullPath($Destination).TrimEnd('\')
if (Test-Path -LiteralPath $Destination) { throw "A game copy already exists at $Destination. Open it from Campaign Studio." }
if ($Destination.StartsWith($SteamGame.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Choose a destination outside the Steam game.' }
function Assert-Build([string]$File, [string]$Hash) {
    if ((Get-FileHash -LiteralPath $File).Hash -ne $Hash) { throw "Unexpected version of $File." }
}
Assert-Build (Join-Path $SteamGame 'CoD2SP_s.exe') 'AB17A89CC3722AE80EDC1F4483CACBCAE08B0373B9128FE4EC053EBC79062281'
Assert-Build (Join-Path $SteamGame 'gfx_d3d_x86_s.dll') '5B364ADCA51D945E3AF2EC321BE0646B38CB61AD129849939ACA548D4EEFA584'
Assert-Build $DgVoodooD3D9 '060CB161EB7A0C608A520185F0B334DB325AD71D69016BC26060C9D5B9651F7D'
$shim = Join-Path $AmdlssPayload 'ponte32/x86/d3d9.dll'
Assert-Build $shim '36F1E82B8E46D79773557B4421F6E3F8443C4D8ACF3B2001267F5253226C5C1F'
& (Join-Path $bridge 'build.cmd')
if ($LASTEXITCODE) { throw 'The D3D9 bridge build failed.' }
& (Join-Path $bridge 'helper-2.5/build.cmd') (Join-Path $AmdlssPayload 'ponte32/x64/amdlss5_ponte64.exe')
if ($LASTEXITCODE) { throw 'The x64 helper build failed.' }

$parent = Split-Path $Destination -Parent
$stage = Join-Path $parent ('cod2-install-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($stage)
try {
    foreach ($directory in 'main','AMDLSS5-CoD2/profile','AMDLSS5-CoD2/rede','AMDLSS5-CoD2/ponte') {
        [void][IO.Directory]::CreateDirectory((Join-Path $stage $directory))
    }
    foreach ($file in 'CoD2SP_s.exe','gfx_d3d_x86_s.dll','mss32.dll','cod.bmp','codlogo.bmp','localization.txt','version.inf','miles') {
        Copy-Item -LiteralPath (Join-Path $SteamGame $file) -Destination (Join-Path $stage $file) -Recurse
    }
    $archives = @(Get-ChildItem -LiteralPath (Join-Path $SteamGame 'main') -File | Where-Object Name -Match '^(?:localized_[\w-]+_iw\d+|iw_\d+)\.iwd$')
    if (!$archives.Count) { throw 'The Steam game archives are missing.' }
    foreach ($archive in $archives) {
        $path = Join-Path "$stage/main" $archive.Name
        try { [void](New-Item -ItemType HardLink -Path $path -Target $archive.FullName -ErrorAction Stop) }
        catch { Copy-Item -LiteralPath $archive.FullName -Destination $path }
    }
    [IO.File]::WriteAllText((Join-Path $stage 'steam_appid.txt'), "2630")
    Copy-Item -LiteralPath $shim -Destination (Join-Path $stage 'cod2-amdlss5.dll')
    Copy-Item -LiteralPath $DgVoodooD3D9 -Destination (Join-Path $stage 'cod2-dgvoodoo.dll')
    Copy-Item -LiteralPath "$bridge/out/d3d9.dll","$bridge/profile/dgVoodoo.conf" -Destination $stage
    $profile = Join-Path $stage 'AMDLSS5-CoD2/profile'
    $helperDir = Join-Path $stage 'AMDLSS5-CoD2/ponte'
    $network = Join-Path $stage 'AMDLSS5-CoD2/rede'
    Copy-Item -LiteralPath "$bridge/profile/amdlss5.ini" -Destination $profile
    $ini = [IO.File]::ReadAllText("$bridge/profile/amdlss5_calco.ini").TrimEnd()
    $ini += [Environment]::NewLine + 'ponte=' + (Join-Path $Destination 'AMDLSS5-CoD2\ponte\amdlss5_ponte64.exe')
    $ini += [Environment]::NewLine + 'rede_pasta=' + (Join-Path $Destination 'AMDLSS5-CoD2\rede') + [Environment]::NewLine
    [IO.File]::WriteAllText((Join-Path $profile 'amdlss5_calco.ini'), $ini, [Text.UTF8Encoding]::new($false))
    Copy-Item -LiteralPath "$bridge/out/helper-2.5/amdlss5_ponte64.exe" -Destination $helperDir
    foreach ($item in 'nr_host.dll','nr_native_adapter.dll','nr_scrfd.bin','nr_vk_backend.dll','motor-0083','pesos') {
        Copy-Item -LiteralPath (Join-Path "$AmdlssPayload/mod" $item) -Destination $network -Recurse
    }
    Copy-Item -LiteralPath "$AmdlssPayload/mod/anr/dlssg" -Destination $helperDir -Recurse
    $systemFolder = if ([Environment]::Is64BitProcess) { 'System32' } else { 'Sysnative' }
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot "$systemFolder/vulkan-1.dll") -Destination "$helperDir/dlssg/anr-vkloader.dll"
    [IO.Directory]::Move($stage, $Destination)
    Write-Output "Campaign Studio can now use $Destination"
} finally {
    if ([IO.Directory]::Exists($stage)) {
        $resolved = (Get-Item -LiteralPath $stage).FullName
        if ([IO.Path]::GetDirectoryName($resolved) -eq $parent -and [IO.Path]::GetFileName($resolved) -match '^cod2-install-[a-f0-9]{32}$') {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
