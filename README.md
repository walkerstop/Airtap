# Airtap

Turn a Windows 11 PC's onboard WiFi card into an access point whose clients are **layer 2
bridged onto the wired LAN**, so their traffic can be captured and analysed with Wireshark.
No spare access point, no second NIC, no Internet Connection Sharing, no NAT.

Built for network traffic research on wireless devices such as VR headsets and phones.

> Status: experimental. The AP and the forwarder start and forward LAN traffic to the WiFi
> side on a MediaTek MT7922, but two-way bridging with a real client is not yet confirmed.

## How it works

| Piece | What it does |
|---|---|
| `Start-SoftAP.ps1` | Starts a plain WPA2 soft AP on the onboard card (Wi-Fi Direct autonomous group owner in legacy mode). Windows attaches no sharing, NAT or DHCP to it. |
| `L2Bridge/` | A small .NET learning bridge on Npcap. Forwards Ethernet frames between the AP adapter and the wired adapter, so WiFi clients get DHCP from the LAN's own server. |
| Wireshark / dumpcap | Capture on the AP adapter to see every client frame with its real LAN addresses. |

Forwarding rules:

- WiFi to LAN: every frame from a WiFi client, unless addressed to another WiFi client.
- LAN to WiFi: broadcast and multicast, plus unicast addressed to a learned WiFi client.

## Requirements

- Windows 11 with a WiFi card whose driver supports Wi-Fi Direct
- A wired Ethernet connection to the LAN
- [Npcap](https://npcap.com/) (installed with Wireshark)
- .NET 10 SDK to build

## Usage

Build once:

```powershell
dotnet build L2Bridge\L2Bridge.csproj -c Release -o L2Bridge\bin
```

Start the AP (stays up while the script runs). With no `-Passphrase`, it reuses the one stored
in the Windows Mobile Hotspot settings:

```powershell
.\Start-SoftAP.ps1 -Ssid MyLab -Passphrase 'at-least-8-chars'
```

The script prints the AP adapter's name, for example `Local Area Connection* 2`. In a second
terminal, bridge it to the wired adapter:

```powershell
.\L2Bridge\bin\L2Bridge.exe "Local Area Connection* 2" "Ethernet"
```

Capture in Wireshark on the AP adapter.

## Known limits

- WiFi clients cannot reach the bridging PC's own IP addresses by unicast, because the PC's
  network stack is not a bridge member. Everything else on the LAN is reachable.
- Windows chooses the AP's channel and band in this mode.
- Frames larger than 1518 bytes (offload-coalesced) are dropped and counted as `oversize`.
- Whether bridged frames pass in both directions depends on the WiFi driver.
