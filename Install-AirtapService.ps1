# Makes Airtap start with Windows, before anyone logs on. One UAC prompt.
#
#   .\Install-AirtapService.ps1 -Ssid MyLab -Passphrase 'at-least-8-chars'
#   .\Install-AirtapService.ps1 -Ssid MyLab -Capture     # also record pcapng files
#   .\Install-AirtapService.ps1 -AtLogon ...             # start when you log on instead of at boot
#   .\Install-AirtapService.ps1 -Remove
#
# It writes the settings to airtap.config.json (the passphrase is stored there in plain text;
# the file is git-ignored), applies the one-time adapter setup, and registers a scheduled task
# named "Airtap" that runs as you, without admin rights, and restarts itself if it fails.
# Output goes to logs\airtap.log.  Stop: Stop-ScheduledTask Airtap   Start: Start-ScheduledTask Airtap
param(
    [string]$Ssid = 'Airtap',
    [string]$Passphrase = '',     # empty = copy the one stored in Windows Mobile Hotspot settings
    [string]$Uplink = '',
    [switch]$Capture,
    [switch]$AtLogon,
    [switch]$Remove,
    [string]$TaskUser = ''        # internal: set when re-launching elevated
)
if ($PSVersionTable.PSVersion.Major -gt 5) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Ssid', $Ssid, '-Passphrase', $Passphrase, '-Uplink', $Uplink)
    if ($Capture) { $a += '-Capture' }; if ($AtLogon) { $a += '-AtLogon' }; if ($Remove) { $a += '-Remove' }
    & powershell.exe @a
    exit $LASTEXITCODE
}
$ErrorActionPreference = 'Stop'
$taskName = 'Airtap'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $TaskUser) {
    # Phase 1, as the normal user: write the config (never passed on a command line), then elevate.
    if (-not $Remove) {
        . (Join-Path $PSScriptRoot 'HotspotLib.ps1')
        if (-not $Passphrase) { $Passphrase = (Get-TetheringManager).GetCurrentAccessPointConfiguration().Passphrase }
        if ($Passphrase.Length -lt 8) { throw 'The passphrase must be at least 8 characters.' }
        [ordered]@{ Ssid = $Ssid; Passphrase = $Passphrase; Uplink = $Uplink; Capture = [bool]$Capture } |
            ConvertTo-Json | Out-File (Join-Path $PSScriptRoot 'airtap.config.json') -Encoding utf8
    }
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-TaskUser', "`"$me`"")
    if ($AtLogon) { $a += '-AtLogon' }; if ($Remove) { $a += '-Remove' }
    if ($isAdmin) { & powershell.exe @a } else { Start-Process powershell.exe -Verb RunAs -ArgumentList $a -Wait }
    $t = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($Remove) { Write-Host $(if ($t) { 'Airtap task is still registered (elevation declined?).' } else { 'Airtap service removed.' }) }
    else { Write-Host $(if ($t) { "Airtap task installed, state: $($t.State). Log: logs\airtap.log" } else { 'Airtap task was NOT installed (elevation declined?).' }) }
    exit
}

# Phase 2, elevated.
if (-not $isAdmin) { throw 'Phase 2 must run elevated.' }
$logDir = Join-Path $PSScriptRoot 'logs'; New-Item -ItemType Directory -Force $logDir | Out-Null
Start-Transcript (Join-Path $logDir 'install.log') -Force | Out-Null
try {
    if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
        Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
    }
    Get-Process L2Bridge -ErrorAction SilentlyContinue | Stop-Process -Force -Confirm:$false
    if ($Remove) { Write-Host 'Task removed.'; return }

    & (Join-Path $PSScriptRoot 'Setup-Airtap.ps1')      # adapter protocol unbinding

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -WorkingDirectory $PSScriptRoot `
        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $PSScriptRoot 'Run-AirtapService.ps1')`""
    if ($AtLogon) {
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $TaskUser
        $principal = New-ScheduledTaskPrincipal -UserId $TaskUser -LogonType Interactive -RunLevel Limited
    }
    else {
        $trigger = New-ScheduledTaskTrigger -AtStartup
        # S4U: runs whether or not the user is logged on, without storing a password
        $principal = New-ScheduledTaskPrincipal -UserId $TaskUser -LogonType S4U -RunLevel Limited
    }
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
        -Description 'Airtap: soft AP on the onboard WiFi card, layer 2 bridged to the wired LAN.' | Out-Null
    Start-ScheduledTask -TaskName $taskName
    Write-Host 'Task registered and started.'
}
finally { Stop-Transcript | Out-Null }
