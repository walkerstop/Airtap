// L2Bridge: a userspace layer 2 forwarder between a soft AP adapter and a wired Ethernet
// adapter, built on Npcap (libpcap). WiFi clients appear directly on the wired LAN: they get
// DHCP from the LAN's own server and are reachable by MAC from any LAN device.
//
//   L2Bridge <wifi-ap-adapter> <ethernet-adapter>
//   adapters are given by Windows name ("Local Area Connection* 2") or by {GUID}
//
// Forwarding rules (learning bridge with two ports):
//   WiFi -> LAN : every frame from a WiFi client, unless it is addressed to another WiFi client
//   LAN -> WiFi : broadcast/multicast, and unicast addressed to a learned WiFi client
// Limitation: this PC's own IP stack is not a bridge member, so WiFi clients cannot reach
// this PC's own addresses by unicast (everything else on the LAN is reachable).
using System.Collections.Concurrent;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text;

if (args.Length < 2)
{
    Console.Error.WriteLine("usage: L2Bridge <wifi-ap-adapter> <ethernet-adapter> [--stats <seconds>]");
    return 2;
}
int statsMs = 5000;
int si = Array.IndexOf(args, "--stats");
if (si >= 0 && si + 1 < args.Length && int.TryParse(args[si + 1], out int s) && s > 0) statsMs = s * 1000;

NativeLibrary.SetDllImportResolver(typeof(Pcap).Assembly, (name, _, _) =>
    name == "wpcap"
        ? NativeLibrary.Load(Path.Combine(Environment.SystemDirectory, "Npcap", "wpcap.dll"))
        : IntPtr.Zero);

var wifi = Port.Open("wifi", args[0]);
var lan = Port.Open("lan", args[1]);
Console.WriteLine($"wifi port: {wifi.Label}  mac {Mac.Format(wifi.OwnMac)}  promiscuous={wifi.Promiscuous}");
Console.WriteLine($"lan  port: {lan.Label}  mac {Mac.Format(lan.OwnMac)}  promiscuous={lan.Promiscuous}");

var wifiClients = new ConcurrentDictionary<ulong, long>();   // MAC -> last seen (ticks)
var lanHosts = new ConcurrentDictionary<ulong, long>();
var stats = new Stats();
using var stop = new CancellationTokenSource();
Console.CancelKeyPress += (_, e) => { e.Cancel = true; stop.Cancel(); };

var t1 = new Thread(() => Pump(wifi, lan, fromWifi: true)) { IsBackground = true, Name = "wifi->lan" };
var t2 = new Thread(() => Pump(lan, wifi, fromWifi: false)) { IsBackground = true, Name = "lan->wifi" };
t1.Start(); t2.Start();

var known = new HashSet<ulong>();
long nextStats = Environment.TickCount64 + statsMs;
while (!stop.IsCancellationRequested)
{
    stop.Token.WaitHandle.WaitOne(5000);
    long now = Environment.TickCount64;
    foreach (var kv in wifiClients)
    {
        if (now - kv.Value > 300_000) { wifiClients.TryRemove(kv.Key, out _); known.Remove(kv.Key); Console.WriteLine($"{DateTime.Now:HH:mm:ss} client aged out: {Mac.Format(kv.Key)}"); }
        else if (known.Add(kv.Key)) Console.WriteLine($"{DateTime.Now:HH:mm:ss} new wifi client: {Mac.Format(kv.Key)}");
    }
    foreach (var kv in lanHosts) if (now - kv.Value > 300_000) lanHosts.TryRemove(kv.Key, out _);
    if (now < nextStats) continue;
    nextStats = now + statsMs;
    Console.WriteLine($"{DateTime.Now:HH:mm:ss} clients={wifiClients.Count} wifi->lan={stats.WifiToLan} lan->wifi={stats.LanToWifi} " +
                      $"echo-dropped={stats.Echo} oversize={stats.Oversize} send-errors={stats.SendErr}");
}
return 0;

void Pump(Port rx, Port tx, bool fromWifi)
{
    while (!stop.IsCancellationRequested)
    {
        int r = Pcap.pcap_next_ex(rx.Handle, out IntPtr hdr, out IntPtr data);
        if (r == 0) continue;
        if (r < 0) { Console.Error.WriteLine($"{rx.Label}: capture error: {Pcap.Err(rx.Handle)}"); Thread.Sleep(500); continue; }
        int caplen = Marshal.ReadInt32(hdr, 8), len = Marshal.ReadInt32(hdr, 12);
        if (caplen < 14) continue;
        ulong dst = Mac.Read(data, 0), src = Mac.Read(data, 6);
        long now = Environment.TickCount64;

        if (fromWifi)
        {
            if (src == rx.OwnMac || src == tx.OwnMac) continue;        // this PC's own chatter
            if (dst == rx.OwnMac) continue;                            // addressed to the AP adapter itself
            // Injected frames are not captured back (NOCAPTURE_LOCAL), so anything else seen here
            // came over the air. A device that was on the LAN a moment ago and has now joined the
            // AP keeps its MAC, so "seen on the LAN" must not disqualify it.
            lanHosts.TryRemove(src, out _);
            wifiClients[src] = now;
            if (!Mac.IsGroup(dst) && wifiClients.ContainsKey(dst)) continue;   // client-to-client: AP handles it
        }
        else
        {
            if (wifiClients.ContainsKey(src)) { stats.Echo++; continue; }      // our own injection echoed back
            lanHosts[src] = now;
            if (!Mac.IsGroup(dst) && !wifiClients.ContainsKey(dst)) continue;  // not for the WiFi side
        }

        if (caplen != len || len > 1518) { stats.Oversize++; continue; }       // offload-coalesced frame
        if (Pcap.pcap_sendpacket(tx.Handle, data, len) != 0)
        {
            if (stats.SendErr++ % 500 == 0) Console.Error.WriteLine($"{tx.Label}: send error: {Pcap.Err(tx.Handle)}");
            continue;
        }
        if (fromWifi) stats.WifiToLan++; else stats.LanToWifi++;
    }
}

sealed class Stats { public long WifiToLan, LanToWifi, Echo, Oversize, SendErr; }

static class Mac
{
    public static ulong Read(IntPtr p, int off) =>
        (uint)Marshal.ReadInt32(p, off) | ((ulong)(ushort)Marshal.ReadInt16(p, off + 4) << 32);
    public static bool IsGroup(ulong m) => (m & 1) != 0;
    public static string Format(ulong m) =>
        string.Join(":", Enumerable.Range(0, 6).Select(i => ((m >> (8 * i)) & 0xFF).ToString("x2")));
    public static ulong FromBytes(byte[] b) { ulong m = 0; for (int i = 0; i < 6 && i < b.Length; i++) m |= (ulong)b[i] << (8 * i); return m; }
}

sealed class Port
{
    public IntPtr Handle; public string Label = ""; public ulong OwnMac; public bool Promiscuous;

    public static Port Open(string label, string nameOrGuid)
    {
        var nic = NetworkInterface.GetAllNetworkInterfaces().FirstOrDefault(n =>
            n.Name.Equals(nameOrGuid, StringComparison.OrdinalIgnoreCase) || n.Id.Equals(nameOrGuid, StringComparison.OrdinalIgnoreCase));
        if (nic == null) throw new InvalidOperationException($"Adapter '{nameOrGuid}' not found (is the soft AP running?)");
        string source = @"rpcap://\Device\NPF_" + nic.Id;
        var err = new StringBuilder(512);
        const int NoCaptureLocal = 8, MaxResponsiveness = 16, Promisc = 1;
        bool promisc = true;
        IntPtr h = Pcap.pcap_open(source, 65535, Promisc | NoCaptureLocal | MaxResponsiveness, 100, IntPtr.Zero, err);
        if (h == IntPtr.Zero)
        {
            promisc = false;   // many WiFi drivers refuse promiscuous mode
            h = Pcap.pcap_open(source, 65535, NoCaptureLocal | MaxResponsiveness, 100, IntPtr.Zero, err);
        }
        if (h == IntPtr.Zero) throw new InvalidOperationException($"Cannot open '{nic.Name}': {err}");
        Pcap.pcap_setbuff(h, 16 * 1024 * 1024);
        return new Port { Handle = h, Label = $"{label} '{nic.Name}'", OwnMac = Mac.FromBytes(nic.GetPhysicalAddress().GetAddressBytes()), Promiscuous = promisc };
    }
}

static class Pcap
{
    [DllImport("wpcap", CharSet = CharSet.Ansi)] public static extern IntPtr pcap_open(string source, int snaplen, int flags, int readTimeoutMs, IntPtr auth, StringBuilder errbuf);
    [DllImport("wpcap")] public static extern int pcap_next_ex(IntPtr p, out IntPtr header, out IntPtr data);
    [DllImport("wpcap")] public static extern int pcap_sendpacket(IntPtr p, IntPtr buf, int size);
    [DllImport("wpcap")] public static extern int pcap_setbuff(IntPtr p, int bytes);
    [DllImport("wpcap")] static extern IntPtr pcap_geterr(IntPtr p);
    public static string Err(IntPtr p) => Marshal.PtrToStringAnsi(pcap_geterr(p)) ?? "";
}
