# Shared helpers for the Mobile Hotspot scripts. Windows PowerShell 5.1 only (WinRT projection).
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[void][Windows.Devices.Radios.Radio, Windows.System.Devices, ContentType = WindowsRuntime]
[void][Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
[void][Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]

$script:AsTaskOp = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]

function Wait-WinRT($op, [Type]$resultType) {
    $task = $script:AsTaskOp.MakeGenericMethod($resultType).Invoke($null, @($op))
    $task.Wait(-1) | Out-Null
    $task.Result
}

function Get-TetheringManager {
    $prof = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
    if (-not $prof) { throw 'No internet-connected network profile (is Ethernet up?).' }
    [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($prof)
}

function Enable-WiFiRadio {
    [void](Wait-WinRT ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) ([Windows.Devices.Radios.RadioAccessStatus]))
    $radios = Wait-WinRT ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) ([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]])
    foreach ($r in $radios) {
        if ($r.Kind -eq 'WiFi' -and $r.State -ne 'On') {
            [void](Wait-WinRT ($r.SetStateAsync('On')) ([Windows.Devices.Radios.RadioAccessStatus]))
            Start-Sleep 3
        }
    }
}

# Starts a plain WPA2 soft AP (Wi-Fi Direct autonomous group owner, legacy mode) and returns
# the publisher object. The AP lives until .Stop() is called on it or the process exits.
function New-SoftAP([string]$Ssid, [string]$Passphrase) {
    [void][Windows.Devices.WiFiDirect.WiFiDirectAdvertisementPublisher, Windows.Devices.WiFiDirect, ContentType = WindowsRuntime]
    [void][Windows.Security.Credentials.PasswordCredential, Windows.Security.Credentials, ContentType = WindowsRuntime]
    # The hotspot and radio APIs can be unavailable when running as a boot task with nobody
    # logged on, so neither is allowed to stop the AP from starting.
    $tm = $null
    try {
        $tm = Get-TetheringManager
        if ($tm.TetheringOperationalState -ne 'Off') { [void](Stop-Hotspot $tm); Start-Sleep 3 }   # never run both
    } catch { Write-Warning "Mobile Hotspot state not checked: $($_.Exception.Message)" }
    if (-not $Passphrase) {
        if (-not $tm) { throw 'No passphrase given and the Windows hotspot settings are not readable.' }
        $Passphrase = $tm.GetCurrentAccessPointConfiguration().Passphrase
    }
    try { Enable-WiFiRadio } catch { Write-Warning "WiFi radio state not checked: $($_.Exception.Message)" }

    $pub = New-Object Windows.Devices.WiFiDirect.WiFiDirectAdvertisementPublisher
    $pub.Advertisement.IsAutonomousGroupOwnerEnabled = $true
    $legacy = $pub.Advertisement.LegacySettings
    $legacy.IsEnabled = $true
    $legacy.Ssid = $Ssid
    $cred = New-Object Windows.Security.Credentials.PasswordCredential
    $cred.Password = $Passphrase
    $legacy.Passphrase = $cred
    $pub.Start()
    Start-Sleep 3
    if ($pub.Status -ne 'Started') { throw "Soft AP did not start: $($pub.Status)" }
    $pub
}

# The AP side is whichever Wi-Fi Direct virtual adapter is currently up.
function Get-SoftAPAdapter {
    Get-NetAdapter -IncludeHidden |
        Where-Object { $_.InterfaceDescription -like 'Microsoft Wi-Fi Direct Virtual Adapter*' -and $_.Status -eq 'Up' } |
        Select-Object -First 1
}

# Protocols Windows must NOT run on the AP adapter. With IPv4 bound, Windows gives the adapter
# a 192.168.137.x address and answers the clients' DHCP itself, hijacking them off the LAN.
$script:AirtapUnbind = 'ms_tcpip', 'ms_tcpip6', 'ms_msclient', 'ms_server', 'ms_lltdio', 'ms_rspndr', 'ms_lldp'

function Test-AirtapSetup {
    $bad = Get-NetAdapter -IncludeHidden |
        Where-Object { $_.InterfaceDescription -like 'Microsoft Wi-Fi Direct Virtual Adapter*' } |
        ForEach-Object { Get-NetAdapterBinding -Name $_.Name -IncludeHidden -ComponentID ms_tcpip, ms_tcpip6 -ErrorAction SilentlyContinue } |
        Where-Object Enabled
    -not $bad
}

function Start-Hotspot($tm) {
    Wait-WinRT ($tm.StartTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
}

function Stop-Hotspot($tm) {
    Wait-WinRT ($tm.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
}
