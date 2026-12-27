<p align="center">
  <img src="docs/assets/mikeybox-airtap-logo.png" alt="Mikeybox Airtap — a gray gorilla in sunglasses with Wi-Fi and Ethernet symbols" width="720">
</p>

# Airtap

Turn a Windows 11 PC's onboard WiFi card into an access point whose clients are **layer 2
bridged onto the wired LAN**, so their traffic can be captured and analysed with Wireshark.
No spare access point, no second NIC, no Internet Connection Sharing, no NAT.

Built for network traffic research on wireless devices such as VR headsets and phones.
WiFi clients get their address from the LAN's own DHCP server and sit on the LAN like any
wired device.

> Status: working on a MediaTek MT7922 (RZ616) with a Meta Quest client. Other WiFi chipsets
> are untested; it depends on the driver passing bridged frames in AP mode.

## Quick start

1. Install [Wireshark](https://www.wireshark.org/) (which installs [Npcap](https://npcap.com/))
   and the [.NET 10 SDK](https://dot.net).
2. One-time setup, one UAC prompt:

   ```powershell
   .\Setup-Airtap.ps1
   ```

3. Start the AP and bridge (Ctrl+C stops both):

   ```powershell
   .\Start-Airtap.ps1 -Ssid MyLab -Passphrase 'at-least-8-chars'
   ```

   Add `-Wireshark` to open a live capture on the AP adapter, or `-Capture` to record
   rotating pcapng files into `captures\`.

With no `-Passphrase`, the one stored in Windows Mobile Hotspot settings is reused. The wired
uplink defaults to the adapter holding the default route; override with `-Uplink <name>`.

## Run at boot

To have Airtap start with Windows, before anyone logs on (this also does the one-time setup,
so it is the only command a new machine needs):

```powershell
.\Install-AirtapService.ps1 -Ssid MyLab -Passphrase 'at-least-8-chars'
```

It registers a scheduled task named `Airtap` that runs as you without admin rights and
restarts itself if it fails. Output goes to `logs\airtap.log`.

- Settings live in `airtap.config.json` next to the scripts. The passphrase is stored there
  in plain text; the file is git-ignored.
- `-Capture` records rotating pcapng files, `-AtLogon` starts at logon instead of at boot,
  `-Remove` uninstalls the task.
- Stop and start by hand with `Stop-ScheduledTask Airtap` and `Start-ScheduledTask Airtap`.

## What setup changes

`Setup-Airtap.ps1` touches only the hidden "Microsoft Wi-Fi Direct Virtual Adapter" devices.
It unbinds IPv4, IPv6, file sharing and discovery protocols from them.

This is required. With IPv4 bound, Windows gives the AP adapter a `192.168.137.x` address and
answers WiFi clients' DHCP itself, so clients never reach the LAN's DHCP server.

Side effect: Windows Mobile Hotspot will not hand out addresses while this is applied.
`.\Setup-Airtap.ps1 -Undo` restores the Windows defaults.

## How it works

| Piece | What it does |
|---|---|
| `Setup-Airtap.ps1` | One-time admin setup described above. |
| `Start-Airtap.ps1` | Starts the soft AP, the bridge, and optionally a capture. |
| `Install-AirtapService.ps1` | Registers (or removes) the boot-time scheduled task. |
| `Run-AirtapService.ps1` | The task's entry point; runs the launcher and writes the log. |
| `HotspotLib.ps1` | Soft AP helpers: a plain WPA2 AP via Wi-Fi Direct autonomous group owner in legacy mode, with no Windows sharing or NAT. |
| `L2Bridge/` | A small .NET learning bridge on Npcap that forwards Ethernet frames between the AP adapter and the wired adapter. |
| `Start-SoftAP.ps1` | Runs only the AP, for debugging. |

Forwarding rules:

- WiFi to LAN: every frame from a WiFi client, unless addressed to another WiFi client.
- LAN to WiFi: broadcast and multicast, plus unicast addressed to a learned WiFi client.

## Known limits

- WiFi clients cannot reach the bridging PC's own IP addresses by unicast, because the PC's
  network stack is not a bridge member. Everything else on the LAN is reachable.
- Windows chooses the AP's channel and band in this mode.
- Frames larger than 1518 bytes (offload-coalesced) are dropped and counted as `oversize`.
- Npcap's free licence is for personal use and does not allow redistribution, so each user
  installs it themselves.
