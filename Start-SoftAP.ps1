# Runs the onboard WiFi card as a plain WPA2 soft AP with NO Windows Internet Connection
# Sharing, NAT or DHCP attached (Wi-Fi Direct autonomous group owner in "legacy" mode).
# The AP exists only while this script runs; Ctrl+C (or killing it) takes the SSID down.
# Layer 2 forwarding to the wired LAN is done separately by bridging the AP adapter.
param(
    [string]$Ssid = 'LEGACY',
    [string]$Passphrase = ''    # empty = reuse the passphrase stored in the Mobile Hotspot settings
)
if ($PSVersionTable.PSVersion.Major -gt 5) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Ssid $Ssid -Passphrase $Passphrase
    exit $LASTEXITCODE
}
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'HotspotLib.ps1')
[void][Windows.Devices.WiFiDirect.WiFiDirectAdvertisementPublisher, Windows.Devices.WiFiDirect, ContentType = WindowsRuntime]
[void][Windows.Security.Credentials.PasswordCredential, Windows.Security.Credentials, ContentType = WindowsRuntime]

$tm = Get-TetheringManager
if ($tm.TetheringOperationalState -ne 'Off') { [void](Stop-Hotspot $tm); Start-Sleep 3 }   # never run both
if (-not $Passphrase) { $Passphrase = $tm.GetCurrentAccessPointConfiguration().Passphrase }
Enable-WiFiRadio

$pub = New-Object Windows.Devices.WiFiDirect.WiFiDirectAdvertisementPublisher
$pub.Advertisement.IsAutonomousGroupOwnerEnabled = $true
$legacy = $pub.Advertisement.LegacySettings
$legacy.IsEnabled = $true
$legacy.Ssid = $Ssid
$cred = New-Object Windows.Security.Credentials.PasswordCredential
$cred.Password = $Passphrase
$legacy.Passphrase = $cred

try {
    $pub.Start()
    Start-Sleep 3
    if ($pub.Status -ne 'Started') { throw "Soft AP did not start: $($pub.Status)" }
    $ap = Get-NetAdapter -IncludeHidden |
        Where-Object { $_.InterfaceDescription -like 'Microsoft Wi-Fi Direct Virtual Adapter*' -and $_.Status -eq 'Up' } |
        Select-Object -First 1
    Write-Host "Soft AP '$Ssid' is up on adapter '$($ap.Name)' ($($ap.MacAddress)). Ctrl+C to stop."
    while ($pub.Status -eq 'Started') { Start-Sleep 5 }
    Write-Host "Soft AP stopped by Windows: $($pub.Status)"
}
finally {
    if ($pub.Status -eq 'Started') { $pub.Stop() }
}
