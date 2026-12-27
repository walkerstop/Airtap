# Runs only the soft AP (no bridge). Most people want Start-Airtap.ps1 instead.
# The AP exists while this script runs; Ctrl+C takes the SSID down.
param(
    [string]$Ssid = 'Airtap',
    [string]$Passphrase = ''    # empty = reuse the passphrase stored in the Mobile Hotspot settings
)
if ($PSVersionTable.PSVersion.Major -gt 5) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Ssid $Ssid -Passphrase $Passphrase
    exit $LASTEXITCODE
}
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'HotspotLib.ps1')

$pub = New-SoftAP $Ssid $Passphrase
try {
    $ap = Get-SoftAPAdapter
    Write-Host "Soft AP '$Ssid' is up on adapter '$($ap.Name)' ($($ap.MacAddress)). Ctrl+C to stop."
    while ($pub.Status -eq 'Started') { Start-Sleep 5 }
    Write-Host "Soft AP stopped by Windows: $($pub.Status)"
}
finally {
    if ($pub.Status -eq 'Started') { $pub.Stop() }
}
