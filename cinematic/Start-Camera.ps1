param(
    [Parameter(Mandatory)][int]$GameProcessId,
    [Parameter(Mandatory)][string]$GamePath,
    [Parameter(Mandatory)][ValidateSet('Cinematic','Automatic')][string]$Mode,
    [string]$SavePath = ''
)
$ErrorActionPreference = 'Stop'
$logDirectory = Join-Path $env:LOCALAPPDATA 'AMDDLSS5Cod2\Logs'
[void][IO.Directory]::CreateDirectory($logDirectory)
$log = Join-Path $logDirectory "camera-$GameProcessId.log"
try {
    Add-Type -Path (Join-Path $PSScriptRoot 'CampaignCamera.cs')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $enabledText = @('godmode ON')
    $disabledText = @('godmode OFF')
    $archives = Get-ChildItem -LiteralPath (Join-Path $GamePath 'main') -Filter 'localized_*.iwd' -File
    foreach ($archive in $archives) {
        $zip = [IO.Compression.ZipFile]::OpenRead($archive.FullName)
        try {
            $entry = $zip.GetEntry('localizedstrings/game.str')
            if (!$entry) { continue }
            $reader = [IO.StreamReader]::new($entry.Open(), [Text.Encoding]::Default, $true)
            try { $strings = $reader.ReadToEnd() } finally { $reader.Dispose() }
            foreach ($block in [regex]::Matches($strings, '(?ims)^REFERENCE[ \t]+GODMODE_(ON|OFF)\s*?\n(.*?)(?=^REFERENCE\b|\z)')) {
                foreach ($value in [regex]::Matches($block.Groups[2].Value, '(?im)^[ \t]*LANG_\w+[ \t]+"([^"\r\n]+)"')) {
                    if ($value.Groups[1].Value -match '^#') { continue }
                    if ($block.Groups[1].Value -eq 'ON') { $enabledText += $value.Groups[1].Value }
                    else { $disabledText += $value.Groups[1].Value }
                }
            }
        } finally { $zip.Dispose() }
    }
    [AMDDLSS5Cod2.CampaignCamera]::Run($GameProcessId, $GamePath, $Mode -eq 'Automatic', $log, $enabledText, $disabledText, $SavePath)
} catch {
    Add-Content -LiteralPath $log -Value ("Camera stopped. " + $_.Exception.GetBaseException().Message)
    exit 1
}
