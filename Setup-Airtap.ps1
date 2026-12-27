# One-time setup for Airtap. Needs administrator rights and asks for them (one UAC prompt).
#
#   .\Setup-Airtap.ps1          # apply
#   .\Setup-Airtap.ps1 -Undo    # restore Windows defaults
#
# What it changes: on the hidden "Microsoft Wi-Fi Direct Virtual Adapter" devices only, it
# unbinds IPv4, IPv6, file sharing and discovery protocols. Without this, Windows gives the AP
# adapter a 192.168.137.x address and answers WiFi clients' DHCP itself, so clients never
# reach the LAN's DHCP server. Your normal WiFi and Ethernet adapters are not touched.
# Side effect: Windows Mobile Hotspot will not hand out addresses until you run -Undo.
param([switch]$Undo)

if ($PSVersionTable.PSVersion.Major -gt 5) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath); if ($Undo) { $a += '-Undo' }
    & powershell.exe @a
    exit $LASTEXITCODE
}
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`""); if ($Undo) { $a += '-Undo' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $a -Wait
    exit
}

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'HotspotLib.ps1')

# Prerequisites (reported, not installed)
$npcap = Test-Path (Join-Path $env:SystemRoot 'System32\Npcap\wpcap.dll')
$dotnet = [bool](Get-Command dotnet -ErrorAction SilentlyContinue)
Write-Host ("Npcap:      " + $(if ($npcap) { 'found' } else { 'MISSING - install Wireshark or Npcap from https://npcap.com' }))
Write-Host ("dotnet SDK: " + $(if ($dotnet) { 'found' } else { 'MISSING - needed to build L2Bridge (https://dot.net)' }))

$adapters = Get-NetAdapter -IncludeHidden | Where-Object { $_.InterfaceDescription -like 'Microsoft Wi-Fi Direct Virtual Adapter*' }
if (-not $adapters) {
    Write-Host 'No Wi-Fi Direct virtual adapter found. Turn WiFi on, run Start-Airtap.ps1 once so Windows creates it, then run setup again.' -ForegroundColor Yellow
}
foreach ($ad in $adapters) {
    if ($Undo) { Enable-NetAdapterBinding -Name $ad.Name -IncludeHidden -ComponentID $AirtapUnbind -Confirm:$false }
    else { Disable-NetAdapterBinding -Name $ad.Name -IncludeHidden -ComponentID $AirtapUnbind -Confirm:$false }
    Write-Host "$($ad.Name): protocols $(if ($Undo) { 'restored' } else { 'unbound' })"
}
Write-Host $(if ($Undo) { 'Airtap setup undone.' } else { 'Airtap setup complete.' }) -ForegroundColor Green
Start-Sleep 3
