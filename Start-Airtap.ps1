# Starts the whole thing: soft AP on the onboard WiFi card + layer 2 bridge to the wired LAN,
# optionally recording every client frame to pcapng. Ctrl+C stops the bridge and takes the AP down.
#
#   .\Start-Airtap.ps1 -Ssid MyLab -Passphrase 'at-least-8-chars'
#   .\Start-Airtap.ps1 -Ssid MyLab -Capture          # also write rotating pcapng files
#   .\Start-Airtap.ps1 -Ssid MyLab -Wireshark        # also open Wireshark live on the AP adapter
#
# Settings not given on the command line are read from airtap.config.json next to this script
# (written by Install-AirtapService.ps1): Ssid, Passphrase, Uplink, Capture.
param(
    [string]$Ssid = '',
    [string]$Passphrase = '',          # empty = config file, else the one stored in Windows Mobile Hotspot settings
    [string]$Uplink = '',              # wired adapter name; empty = config file, else the adapter with the default route
    [switch]$Capture,
    [switch]$Wireshark,
    [int]$FileSizeMB = 200,
    [int]$MaxFiles = 50,
    [int]$StatsSeconds = 5,
    [string]$OutDir = (Join-Path $PSScriptRoot 'captures')
)
if ($PSVersionTable.PSVersion.Major -gt 5) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Ssid', $Ssid, '-Passphrase', $Passphrase,
        '-Uplink', $Uplink, '-FileSizeMB', $FileSizeMB, '-MaxFiles', $MaxFiles, '-StatsSeconds', $StatsSeconds, '-OutDir', $OutDir)
    if ($Capture) { $a += '-Capture' }
    if ($Wireshark) { $a += '-Wireshark' }
    & powershell.exe @a
    exit $LASTEXITCODE
}
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'HotspotLib.ps1')

$cfgPath = Join-Path $PSScriptRoot 'airtap.config.json'
if (Test-Path $cfgPath) {
    $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
    if (-not $Ssid -and $cfg.Ssid) { $Ssid = $cfg.Ssid }
    if (-not $Passphrase -and $cfg.Passphrase) { $Passphrase = $cfg.Passphrase }
    if (-not $Uplink -and $cfg.Uplink) { $Uplink = $cfg.Uplink }
    if (-not $Capture -and $cfg.Capture) { $Capture = $true }
}
if (-not $Ssid) { $Ssid = 'Airtap' }

if (-not (Test-AirtapSetup)) { throw 'Windows still has IP protocols bound to the AP adapter. Run .\Setup-Airtap.ps1 once first.' }

# Only one instance can own the AP adapter; clear a bridge left behind by a killed run.
Get-Process L2Bridge -ErrorAction SilentlyContinue | Stop-Process -Force -Confirm:$false

$bridge = Join-Path $PSScriptRoot 'L2Bridge\bin\L2Bridge.exe'
if (-not (Test-Path $bridge)) {
    Write-Host 'Building L2Bridge...'
    & dotnet build (Join-Path $PSScriptRoot 'L2Bridge\L2Bridge.csproj') -c Release -o (Join-Path $PSScriptRoot 'L2Bridge\bin') --nologo -v q
    if (-not (Test-Path $bridge)) { throw 'L2Bridge build failed.' }
}

if (-not $Uplink) {
    $Uplink = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object RouteMetric | Select-Object -First 1 | Get-NetAdapter).Name
}
if (-not $Uplink) { throw 'No wired uplink found; pass -Uplink <adapter name>.' }

$ws = Join-Path $env:ProgramFiles 'Wireshark'
$children = @()
$pub = New-SoftAP $Ssid $Passphrase
try {
    $ap = Get-SoftAPAdapter
    if (-not $ap) { throw 'Soft AP started but its adapter was not found.' }
    Write-Host "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') AP '$Ssid' up on '$($ap.Name)'; bridging to '$Uplink'. Ctrl+C to stop."

    if ($Capture) {
        New-Item -ItemType Directory -Force $OutDir | Out-Null
        $dargs = "-i `"$($ap.Name)`" -b filesize:$($FileSizeMB * 1000) -b files:$MaxFiles -w `"$(Join-Path $OutDir 'airtap.pcapng')`" -q"
        $children += Start-Process (Join-Path $ws 'dumpcap.exe') -ArgumentList $dargs -PassThru -WindowStyle Hidden
        Write-Host "Recording to $OutDir"
    }
    if ($Wireshark) { Start-Process (Join-Path $ws 'Wireshark.exe') -ArgumentList "-i `"$($ap.Name)`" -k" }

    & $bridge $ap.Name $Uplink --stats $StatsSeconds
    # The bridge only returns if it failed or was stopped; a non-zero exit lets the boot task retry.
    if ($LASTEXITCODE -ne 0) { throw "L2Bridge exited with code $LASTEXITCODE" }
}
finally {
    foreach ($c in $children) { if (-not $c.HasExited) { Stop-Process -Id $c.Id -Force -Confirm:$false } }
    if ($pub.Status -eq 'Started') { $pub.Stop() }
    Write-Host 'Airtap stopped.'
}
