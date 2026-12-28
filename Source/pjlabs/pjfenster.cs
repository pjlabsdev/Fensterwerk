// Fensterwerk (PJ Labs): meldet der Mac-App die offenen Windows-Fenster und fuehrt ihre Befehle aus, fuer "Nur Windows-Programme" und abgekoppelte Fenster.
// Laeuft in der Sitzung des Benutzers, gestartet von der Aufgabe "Fensterwerk Fenster". Spricht nur mit Fensterwerk auf dem Mac: ueber den seriellen VirtIO-Anschluss der VM,
// sonst ueber 10.0.2.100:9844. Diese Adresse gibt es nur im Netz der VM, QEMU reicht sie an die App weiter. So braucht es keinen Treiber.
// Eine Nachricht ist eine Zeile JSON. C# 5, damit der Compiler genuegt, den Windows 10 und 11 mitbringen.
using System; using System.Collections.Generic; using System.Diagnostics; using System.Drawing; using System.Drawing.Imaging; using System.IO;
using System.Net; using System.Net.NetworkInformation; using System.Net.Sockets; using System.Runtime.InteropServices; using System.Text; using System.Threading; using System.Web.Script.Serialization; using System.Windows.Forms; using Microsoft.Win32;
class PjFenster : Form {
    const int Version = 3; const string Port = @"\\.\Global\dev.pjlabs.fensterwerk.fenster";
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] struct SIZE { public int W, H; }
    [StructLayout(LayoutKind.Sequential)] struct DIB { public int Type, Width, Height, WidthBytes; public short Planes, BitsPixel; public IntPtr Bits; public int HeaderSize, HeaderWidth, HeaderHeight; }
    delegate bool EnumProc(IntPtr h, IntPtr l);
    delegate void EventProc(IntPtr hook, uint e, IntPtr h, int obj, int child, uint thread, uint time);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int InternalGetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool GetLayeredWindowAttributes(IntPtr h, out uint key, out byte alpha, out uint flags);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int t, uint f);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int c);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr p, IntPtr a, string c, string t);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessage(string s);
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint w, ref RECT r, uint f);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, EventProc p, uint pid, uint tid, uint f);
    [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr c);
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr OpenInputDesktop(uint f, bool i, uint a);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr h);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT r, int n);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int n);
    [DllImport("gdi32.dll")] static extern int GetObject(IntPtr h, int n, IntPtr b);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateFile(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadFile(IntPtr h, IntPtr b, int n, IntPtr done, ref NativeOverlapped o);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool WriteFile(IntPtr h, IntPtr b, int n, IntPtr done, ref NativeOverlapped o);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetOverlappedResult(IntPtr h, ref NativeOverlapped o, out int n, bool wait);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IImageFactory { [PreserveSig] int GetImage(SIZE s, int f, out IntPtr bitmap); }
    [DllImport("iphlpapi.dll")] static extern int SendARP(uint to, uint from, byte[] mac, ref int length);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)] static extern void SHCreateItemFromParsingName(string n, IntPtr c, ref Guid g, [MarshalAs(UnmanagedType.Interface)] out IImageFactory o);

    // Der VirtIO-Anschluss. Lesen und Schreiben sind ueberlappt geoeffnet, sonst wartet das Schreiben auf die naechste Nachricht vom Mac.
    class Link {
        IntPtr handle = new IntPtr(-1); volatile TcpClient net; readonly object gate = new object(); readonly Queue<string> queue = new Queue<string>(); string windows; readonly AutoResetEvent ready = new AutoResetEvent(false);
        readonly Action<string> receive;
        public Link(Action<string> r) { receive = r; }
        public void Start() { foreach (ThreadStart s in new ThreadStart[] { Read, Write }) { var t = new Thread(s); t.IsBackground = true; t.Start(); } }
        public void Send(string line) { lock (queue) { if (queue.Count < 2000) queue.Enqueue(line); } ready.Set(); }
        // Von mehreren wartenden Fensterlisten zaehlt nur die neueste.
        public void SendWindows(string line) { lock (queue) windows = line; ready.Set(); }
        IntPtr Open() {
            lock (gate) {
                if (handle == new IntPtr(-1)) handle = CreateFile(Port, 0xC0000000, 0, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero);
                return handle;
            }
        }
        void Drop(IntPtr h) { lock (gate) if (h == handle && h != new IntPtr(-1)) { CloseHandle(h); handle = new IntPtr(-1); } }
        // o liegt auf dem Stapel und bleibt dort stehen, bis Windows fertig ist.
        static int Transfer(IntPtr h, IntPtr buffer, int length, bool write) {
            using (var done = new ManualResetEvent(false)) {
                var o = new NativeOverlapped(); o.EventHandle = done.SafeWaitHandle.DangerousGetHandle(); int n;
                bool ok = write ? WriteFile(h, buffer, length, IntPtr.Zero, ref o) : ReadFile(h, buffer, length, IntPtr.Zero, ref o);
                if (!ok && Marshal.GetLastWin32Error() != 997) return -1;
                return GetOverlappedResult(h, ref o, out n, true) ? n : -1;
            }
        }
        // In einem fremden Netz koennte 10.0.2.100 ein echter Rechner sein. Nur das Netz von QEMU antwortet mit dieser Hardwareadresse.
        static TcpClient Dial() {
            try {
                bool near = false;
                foreach (var n in NetworkInterface.GetAllNetworkInterfaces()) foreach (var a in n.GetIPProperties().UnicastAddresses) near |= a.Address.ToString().StartsWith("10.0.2.");
                var to = IPAddress.Parse("10.0.2.100"); var mac = new byte[8]; int length = mac.Length;
                if (!near || SendARP(BitConverter.ToUInt32(to.GetAddressBytes(), 0), 0, mac, ref length) != 0 || BitConverter.ToString(mac, 0, 6) != "52-55-0A-00-02-64") return null;
                var c = new TcpClient(); c.Connect(to, 9844); c.NoDelay = true; return c;
            } catch (Exception) { return null; }
        }
        void Read() {
            IntPtr buffer = Marshal.AllocHGlobal(65536); var line = new MemoryStream(); var part = new byte[65536];
            while (true) {
                IntPtr h = Open(); int n;
                if (h != new IntPtr(-1)) {
                    n = Transfer(h, buffer, 65536, false);
                    // Ohne Gegenstelle auf dem Mac liefert der Treiber sofort nichts.
                    if (n <= 0) { if (n < 0) Drop(h); line.SetLength(0); Thread.Sleep(500); continue; }
                    Marshal.Copy(buffer, part, 0, n);
                } else {
                    TcpClient c = net;
                    if (c == null) { c = net = Dial(); if (c == null) { Thread.Sleep(2000); continue; } }
                    try { n = c.GetStream().Read(part, 0, part.Length); } catch (Exception) { n = 0; }
                    if (n <= 0) { net = null; c.Close(); line.SetLength(0); Thread.Sleep(2000); continue; }
                }
                for (int i = 0; i < n; i++) {
                    if (part[i] != 10) { if (line.Length < 1 << 20) line.WriteByte(part[i]); continue; }
                    string s = Encoding.UTF8.GetString(line.ToArray()); line.SetLength(0);
                    try { receive(s); } catch (Exception) { }
                }
            }
        }
        void Write() {
            while (true) {
                string s = null;
                lock (queue) { if (queue.Count > 0) s = queue.Dequeue(); else if (windows != null) { s = windows; windows = null; } }
                if (s == null) { ready.WaitOne(); continue; }
                byte[] b = Encoding.UTF8.GetBytes(s + "\n"); TcpClient c = net;
                if (c != null) { try { c.GetStream().Write(b, 0, b.Length); } catch (Exception) { c.Close(); } continue; }
                IntPtr buffer = Marshal.AllocHGlobal(b.Length); Marshal.Copy(b, 0, buffer, b.Length);
                for (int at = 0; at < b.Length; ) {
                    IntPtr h = Open(); if (h == new IntPtr(-1)) break;
                    int n = Transfer(h, IntPtr.Add(buffer, at), Math.Min(32768, b.Length - at), true);
                    if (n <= 0) { Thread.Sleep(200); break; }
                    at += n;
                }
                Marshal.FreeHGlobal(buffer);
            }
        }
    }

    static readonly HashSet<string> Shell = new HashSet<string> { "Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", "NotifyIconOverflowWindow", "TopLevelWindowForOverflowXamlIsland",
        "Windows.UI.Core.CoreWindow", "XamlExplorerHostIslandWindow", "MultitaskingViewFrame", "ForegroundStaging", "EdgeUiInputTopWndClass", "SysShadow", "Shell_InputSwitchTopLevelWindow" };
    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 16 << 20 };
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 15 };
    readonly Dictionary<uint, string> names = new Dictionary<uint, string>(); readonly HashSet<string> programs = new HashSet<string>();
    readonly bool rounded = Environment.OSVersion.Version.Build >= 22000 || Build() >= 22000;
    Link link; EventProc proc; uint taskbarCreated; bool on, dirty, secure, listing; string sent = ""; int heard, checkedDesktop, scanned; long moving;
    // Abgekoppelt: Der Schirm ist nach oben verlaengert. In den obersten Zeilen (top) liegen die abgekoppelten Fenster (outs), darunter der gewohnte Desktop.
    bool split; int top, wantTop, wantHeight, seq; readonly HashSet<long> outs = new HashSet<long>(), centered = new HashSet<long>(); readonly Dictionary<long, int[]> tries = new Dictionary<long, int[]>();

    static int Build() { try { return int.Parse((string)Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "CurrentBuildNumber", "0")); } catch (Exception) { return 0; } }
    [STAThread] static void Main() {
        bool first;
        using (new Mutex(true, "PJFenster", out first)) {
            if (!first) return;
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch (EntryPointNotFoundException) { }
            Application.Run(new PjFenster());
        }
    }
    PjFenster() { ShowInTaskbar = false; FormBorderStyle = FormBorderStyle.None; WindowState = FormWindowState.Minimized; }
    protected override void SetVisibleCore(bool v) {
        if (!IsHandleCreated) {
            CreateHandle(); taskbarCreated = RegisterWindowMessage("TaskbarCreated"); proc = Changed;
            foreach (uint[] r in new[] { new uint[] { 3, 3 }, new uint[] { 0xA, 0xB }, new uint[] { 0x16, 0x17 }, new uint[] { 0x20, 0x20 }, new uint[] { 0x8000, 0x8004 }, new uint[] { 0x800B, 0x800C }, new uint[] { 0x8017, 0x8018 } })
                SetWinEventHook(r[0], r[1], IntPtr.Zero, proc, 0, 0, 0);
            timer.Tick += delegate { Tick(); };
            Taskbar(true);
            link = new Link(s => BeginInvoke((Action)(() => Receive(s)))); link.Start(); Hello();
        }
        base.SetVisibleCore(false);
    }
    // Beim Abmelden erfaehrt der Mac es gleich: Der Anmeldebildschirm braucht den ganzen Schirm.
    protected override void OnFormClosing(FormClosingEventArgs e) {
        bool was = on; End(); if (was) { Send(new Dictionary<string, object> { { "t", "left" } }); Thread.Sleep(200); }
        base.OnFormClosing(e);
    }
    protected override void WndProc(ref Message m) {
        if (taskbarCreated != 0 && m.Msg == (int)taskbarCreated && on && !split) Taskbar(false);
        base.WndProc(ref m);
    }
    void Send(Dictionary<string, object> d) { link.Send(json.Serialize(d)); }
    void Hello() { Send(new Dictionary<string, object> { { "t", "hello" }, { "v", Version }, { "build", Build() } }); }

    // Befehle vom Mac
    void Receive(string line) {
        var m = json.DeserializeObject(line) as Dictionary<string, object>; if (m == null || !m.ContainsKey("t")) return;
        heard = Environment.TickCount;
        switch (m["t"] as string) {
            case "hello": Hello(); break;
            case "mode": if (!Convert.ToBoolean(m["on"])) End(); else if (m.ContainsKey("top")) Split(m); else Begin(m.ContainsKey("fresh")); Send(new Dictionary<string, object> { { "t", "alive" } }); break;
            case "open": Open(); break;
            case "programs": Programs(); break;
            case "run": Run(m["id"] as string); break;
            case "quit": End(); Application.Exit(); break;
            default: if (on && m.ContainsKey("id")) Command(m["t"] as string, new IntPtr(Convert.ToInt64(m["id"])), m); break;
        }
    }
    void Command(string what, IntPtr h, Dictionary<string, object> m) {
        // Nur Fenster, die der Mac auch angezeigt bekommt.
        if (!IsWindowVisible(h) || Shell.Contains(ClassOf(h))) return;
        switch (what) {
            case "front": Front(h); break;
            case "restore": ShowWindowAsync(h, 9); Front(h); break;
            case "minimize": ShowWindowAsync(h, 6); break;
            case "close": PostMessage(h, 0x10, IntPtr.Zero, IntPtr.Zero); break;
            case "move":
                if (IsIconic(h)) return; if (IsZoomed(h)) ShowWindow(h, 9);
                Fit(h, Convert.ToInt32(m["x"]), Convert.ToInt32(m["y"]), Convert.ToInt32(m["w"]), Convert.ToInt32(m["h"]));
                break;
        }
        dirty = true;
    }
    static void Front(IntPtr h) {
        // Windows laesst nur den Prozess mit der letzten Eingabe ein Fenster nach vorn holen.
        keybd_event(0, 0, 0, UIntPtr.Zero); SetForegroundWindow(h);
    }
    void Begin(bool fresh) {
        if (split) End();
        if (fresh) { sent = ""; dirty = true; }
        if (on) return;
        on = true; sent = ""; dirty = true; Taskbar(false); timer.Start();
    }
    void End() {
        if (!on) return; on = false; timer.Stop();
        if (split) { Shift(0); int i = 1; foreach (long h in outs) Place(new IntPtr(h), 40 * i, 40 * i++); outs.Clear(); split = false; seq = 0; }
        Taskbar(true);
    }

    // Einzelne Fenster abkoppeln
    void Split(Dictionary<string, object> m) {
        if (on && !split) End();
        if (!on) { on = split = true; top = 0; sent = ""; timer.Start(); }
        int next = Convert.ToInt32(m["seq"]); if (next != seq || m.ContainsKey("fresh")) { sent = ""; tries.Clear(); }
        seq = next; wantTop = Convert.ToInt32(m["top"]); wantHeight = Convert.ToInt32(m["h"]);
        var now = new HashSet<long>(); foreach (object o in (object[])m["out"]) now.Add(Convert.ToInt64(o));
        foreach (long h in outs) if (!now.Contains(h)) Place(new IntPtr(h), 60, top + 60);
        outs.Clear(); outs.UnionWith(now); dirty = true;
    }
    // 0x4015: Groesse, Reihenfolge und Fokus bleiben, nicht warten.
    static void Place(IntPtr h, int x, int y) {
        if (!IsWindowVisible(h) || IsIconic(h)) return;
        RECT o, v; GetWindowRect(h, out o); v = Bounds(h); SetWindowPos(h, IntPtr.Zero, x + o.L - v.L, y + o.T - v.T, 0, 0, 0x4015);
    }
    static void Fit(IntPtr h, int x, int y, int w, int t) {
        // Der sichtbare Rand liegt innerhalb des Fensterrechtecks. SWP: ohne Aktivieren, ohne Reihenfolge, nicht warten.
        RECT o, v; GetWindowRect(h, out o); v = Bounds(h);
        SetWindowPos(h, IntPtr.Zero, x + o.L - v.L, y + o.T - v.T, w + (o.R - o.L) - (v.R - v.L), t + (o.B - o.T) - (v.B - v.T), 0x4014);
    }
    // Der Desktop rutscht mit der neuen Oberkante. Minimierte Fenster rechnet Windows selbst um, ihr Platz zaehlt ab dem Arbeitsbereich.
    void Shift(int next) {
        int by = next - top; top = next; if (by == 0) return;
        EnumWindows((h, l) => {
            uint pid; if (!IsWindowVisible(h) || IsIconic(h) || IsZoomed(h) || Shell.Contains(ClassOf(h)) || !IsMain(h) || Belongs(h, 0) != 0) return true;
            GetWindowThreadProcessId(h, out pid); if (pid == (uint)Process.GetCurrentProcess().Id) return true;
            RECT r = Bounds(h); Place(h, r.L, Math.Max(next, r.T + by)); return true;
        }, IntPtr.Zero);
    }
    // Haelt den Arbeitsbereich unter dem Streifen. Windows setzt ihn nach jeder neuen Aufloesung zurueck.
    bool Arrange(Rectangle screen) {
        if (screen.Height != wantHeight) return false;
        if (top != wantTop) Shift(wantTop);
        var want = new RECT { L = screen.Left, T = top, R = screen.Right, B = screen.Bottom }; var now = new RECT();
        IntPtr bar = FindWindowEx(IntPtr.Zero, IntPtr.Zero, "Shell_TrayWnd", null); RECT b;
        if (bar != IntPtr.Zero && GetWindowRect(bar, out b) && b.T > top && b.T > screen.Bottom - screen.Height / 4) want.B = b.T;
        SystemParametersInfo(0x30, 0, ref now, 0);
        if ((now.L != want.L || now.T != want.T || now.R != want.R || now.B != want.B) && Try(0)) SystemParametersInfo(0x2F, 0, ref want, 2);
        return true;
    }
    // Ein Fenster, das sich nicht setzen laesst, bleibt nach vier Versuchen, wo es ist. Mit Pausen, damit der Helfer nicht gegen ein Programm ankaempft.
    bool Try(long h) {
        int[] t; int now = Environment.TickCount; if (!tries.TryGetValue(h, out t)) tries[h] = t = new[] { 0, now - 10000 };
        if (now - t[1] > 60000) t[0] = 0; if (t[0] >= 4 || now - t[1] < 300) return false;
        t[0]++; t[1] = now; return true;
    }
    // Zu welchem abgekoppelten Fenster ein Fenster gehoert: es selbst, seine Dialoge und die Menues und Listen, die es im Streifen aufklappt.
    long Belongs(IntPtr h, uint pid) {
        IntPtr o = h; for (int i = 0; i < 10 && o != IntPtr.Zero; i++, o = GetWindow(o, 4)) if (outs.Contains(o.ToInt64())) return o.ToInt64();
        if (pid == 0 || IsMain(h) || Bounds(h).T >= top) return 0;
        IntPtr f = GetForegroundWindow(); uint p; long found = 0;
        foreach (long x in outs) { GetWindowThreadProcessId(new IntPtr(x), out p); if (p == pid && (found == 0 || x == f.ToInt64())) found = x; }
        return found;
    }
    // Was kein abgekoppeltes Fenster ist, bleibt unter dem Streifen.
    void Keep(IntPtr h, RECT r, Rectangle screen) {
        if (moving == h.ToInt64()) return; bool all = r.L <= screen.Left && r.T <= 0 && r.R >= screen.Right && r.B >= screen.Bottom;
        if (IsZoomed(h) || all) {
            var a = new RECT { L = screen.Left, T = top, R = screen.Right, B = screen.Bottom }; if (!all) SystemParametersInfo(0x30, 0, ref a, 0);
            if ((Math.Abs(r.T - a.T) > 2 || Math.Abs(r.B - a.B) > 2) && a.T == top && Try(h.ToInt64())) Fit(h, a.L, a.T, a.R - a.L, a.B - a.T);
        } else if (r.T < top && Try(h.ToInt64())) Place(h, r.L, top);
    }
    // Ein Dialog, den ein Programm auf dem Desktop oeffnet, kommt einmal vor sein abgekoppeltes Fenster.
    void Center(IntPtr h, RECT r, long parent) {
        if (r.B <= top || r.B - r.T > top - 24 || !centered.Add(h.ToInt64())) return;
        if (centered.Count > 500) centered.Clear();
        RECT p = Bounds(new IntPtr(parent)); Place(h, Math.Max(0, (p.L + p.R - r.R + r.L) / 2), Math.Max(24, Math.Min(top - (r.B - r.T), (p.T + p.B - r.B + r.T) / 2)));
    }
    void Open() {
        var list = new List<object>(); uint own = (uint)Process.GetCurrentProcess().Id;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid); int cloaked;
            if (pid == own || !IsWindowVisible(h) || Shell.Contains(ClassOf(h)) || !IsMain(h) || DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
            var title = new StringBuilder(512); InternalGetWindowText(h, title, 512);
            if (title.Length > 0) list.Add(new Dictionary<string, object> { { "id", h.ToInt64() }, { "p", Program(pid) }, { "n", title.ToString() } });
            return true;
        }, IntPtr.Zero);
        Send(new Dictionary<string, object> { { "t", "open" }, { "list", list } });
    }
    static void Taskbar(bool show) {
        foreach (string c in new[] { "Shell_TrayWnd", "Shell_SecondaryTrayWnd" })
            for (IntPtr h = FindWindowEx(IntPtr.Zero, IntPtr.Zero, c, null); h != IntPtr.Zero; h = FindWindowEx(IntPtr.Zero, h, c, null)) ShowWindow(h, show ? 8 : 0);
        // Ohne Taskleiste gehoert Programmen der ganze Schirm. Danach rechnet Windows den Arbeitsbereich selbst wieder aus.
        var s = Screen.PrimaryScreen.Bounds; var r = new RECT { L = s.Left, T = s.Top, R = s.Right, B = s.Bottom };
        if (!show) SystemParametersInfo(0x2F, 0, ref r, 2);
        else foreach (string c in new[] { "Shell_TrayWnd" }) { IntPtr h = FindWindowEx(IntPtr.Zero, IntPtr.Zero, c, null); if (h != IntPtr.Zero) { RECT b; GetWindowRect(h, out b); if (b.T > s.Top && b.B >= s.Bottom) { r.B = b.T; SystemParametersInfo(0x2F, 0, ref r, 2); } } }
    }

    // Fenster beobachten
    void Changed(IntPtr hook, uint e, IntPtr h, int obj, int child, uint thread, uint time) {
        if (!on) return;
        if (e == 0x20) { checkedDesktop = 0; dirty = true; return; }
        if (obj != 0 || child != 0 || h == IntPtr.Zero) return;
        if (e == 0xA) { moving = h.ToInt64(); tries.Remove(moving); } else if (e == 0xB) moving = 0;
        dirty = true;
        // Beim Ziehen zaehlt jede Millisekunde, der Zeitgeber faengt nur den Rest auf.
        if (Environment.TickCount - scanned >= 5) Scan();
    }
    void Tick() {
        int now = Environment.TickCount;
        if (now - heard > 15000) { End(); Send(new Dictionary<string, object> { { "t", "left" } }); return; }
        if (now - checkedDesktop > 500) {
            checkedDesktop = now; IntPtr d = OpenInputDesktop(0, false, 1); bool s = d == IntPtr.Zero; if (d != IntPtr.Zero) CloseDesktop(d);
            if (s != secure) { secure = s; dirty = true; }
        }
        if (dirty || now - scanned > 1000) Scan();
    }
    static string ClassOf(IntPtr h) { var b = new StringBuilder(256); GetClassName(h, b, 256); return b.ToString(); }
    new static RECT Bounds(IntPtr h) { RECT r; if (DwmGetWindowAttribute(h, 9, out r, 16) != 0 || r.R <= r.L) GetWindowRect(h, out r); return r; }
    string Program(uint pid) {
        string n; if (names.TryGetValue(pid, out n)) return n;
        try { using (var p = Process.GetProcessById((int)pid)) n = p.ProcessName; } catch (Exception) { n = ""; }
        if (names.Count > 500) names.Clear(); names[pid] = n; return n;
    }
    static bool IsMain(IntPtr h) {
        int style = GetWindowLong(h, -16), ex = GetWindowLong(h, -20); bool caption = (style & 0xC00000) == 0xC00000, frame = (style & 0x40000) != 0;
        return (ex & 0x40000) != 0 || GetWindow(h, 4) == IntPtr.Zero && (ex & 0x80) == 0 && ClassOf(h) != "#32768" && (caption || frame || (style & unchecked((int)0x80000000)) == 0);
    }
    void Scan() {
        dirty = false; scanned = Environment.TickCount;
        var list = new List<object>(); var screen = Screen.PrimaryScreen.Bounds; bool settled = split && !secure && Arrange(screen); uint own = (uint)Process.GetCurrentProcess().Id;
        EnumWindows((h, l) => {
            if (!IsWindowVisible(h)) return true;
            int cloaked; if (DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
            uint pid; GetWindowThreadProcessId(h, out pid); if (pid == own) return true;
            string c = ClassOf(h); if (Shell.Contains(c)) return true;
            int style = GetWindowLong(h, -16), ex = GetWindowLong(h, -20); bool small = IsIconic(h);
            uint key, flags; byte alpha; if ((ex & 0x80000) != 0 && GetLayeredWindowAttributes(h, out key, out alpha, out flags) && (flags & 2) != 0 && alpha == 0) return true;
            RECT r = Bounds(h); int w = r.R - r.L, t = r.B - r.T;
            if (!small && (w < 2 || t < 2 || r.R <= screen.Left || r.B <= screen.Top || r.L >= screen.Right || r.T >= screen.Bottom)) return true;
            if ((ex & 0x80020) == 0x80020 && w >= screen.Width && t >= screen.Height) return true; // durchlaessige Folie ueber dem ganzen Schirm
            IntPtr owner = GetWindow(h, 4); bool caption = (style & 0xC00000) == 0xC00000, frame = (style & 0x40000) != 0;
            bool main = IsMain(h);
            if (small && !main) return true;
            long to = 0;
            if (split) {
                // Der Mac braucht hier nur die abgekoppelten Fenster und was zu ihnen gehoert.
                to = Belongs(h, pid); if (to == 0) { if (settled && main && !small) Keep(h, r, screen); return true; }
                if (to != h.ToInt64()) { main = false; if (settled && caption && !small) Center(h, r, to); }
            }
            var title = new StringBuilder(512); InternalGetWindowText(h, title, 512);
            var d = new Dictionary<string, object> { { "id", h.ToInt64() }, { "p", Program(pid) }, { "n", title.ToString() }, { "x", r.L }, { "y", r.T }, { "w", w }, { "h", t } };
            if (main) d["main"] = 1; else if (caption) d["dialog"] = 1;
            if (to != 0) d["out"] = to;
            if (owner != IntPtr.Zero) d["owner"] = owner.ToInt64();
            if (small) d["min"] = 1; if (IsZoomed(h)) d["max"] = 1; else if (rounded && (caption || frame || c == "#32768")) d["round"] = (int)(8 * GetDpiForWindow(h) / 96);
            if (frame) d["size"] = 1; if ((ex & 8) != 0) d["top"] = 1;
            list.Add(d); return true;
        }, IntPtr.Zero);
        var m = new Dictionary<string, object> { { "t", "windows" }, { "w", screen.Width }, { "h", screen.Height }, { "front", GetForegroundWindow().ToInt64() }, { "list", list } };
        if (secure) m["secure"] = 1; if (moving != 0) m["moving"] = moving;
        if (split && top == wantTop && screen.Height == wantHeight) m["seq"] = seq;
        string s = json.Serialize(m); if (s == sent) return;
        sent = s; link.SendWindows(s);
    }

    // Programme aus dem Startmenue, auch aus dem Store
    void Programs() {
        if (listing) return; listing = true;
        var t = new Thread(() => {
            try {
                var list = new List<object>(); var ids = new List<string>();
                dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
                foreach (dynamic i in shell.NameSpace("shell:AppsFolder").Items()) {
                    string id = i.Path, name = i.Name; if (string.IsNullOrEmpty(id) || id.StartsWith("http", StringComparison.OrdinalIgnoreCase)) continue;
                    ids.Add(id); list.Add(new Dictionary<string, object> { { "id", id }, { "n", name } });
                }
                lock (programs) { programs.Clear(); foreach (string id in ids) programs.Add(id); }
                Send(new Dictionary<string, object> { { "t", "programs" }, { "list", list } });
                foreach (string id in ids) { string png = Icon64(id); if (png != null) Send(new Dictionary<string, object> { { "t", "icon" }, { "id", id }, { "png", png } }); }
            } catch (Exception e) { Send(new Dictionary<string, object> { { "t", "problem" }, { "n", e.Message } }); }
            listing = false;
        });
        t.SetApartmentState(ApartmentState.STA); t.IsBackground = true; t.Start();
    }
    // Ueber den Explorer gestartet laeuft das Programm mit normalen Rechten, nicht mit denen dieser Aufgabe.
    void Run(string id) {
        bool known; lock (programs) known = id != null && programs.Contains(id);
        if (!known) { Send(new Dictionary<string, object> { { "t", "unknown" }, { "id", id } }); return; }
        Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), "\"shell:AppsFolder\\" + id.Replace("\"", "") + "\"") { UseShellExecute = false });
    }
    static string Icon64(string id) {
        IntPtr bitmap = IntPtr.Zero, info = Marshal.AllocHGlobal(128);
        try {
            var g = new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"); IImageFactory f; SHCreateItemFromParsingName("shell:AppsFolder\\" + id, IntPtr.Zero, ref g, out f);
            if (f.GetImage(new SIZE { W = 64, H = 64 }, 4, out bitmap) != 0) return null; // 4: nur das Symbol, keine Vorschau
            if (GetObject(bitmap, 128, info) < Marshal.SizeOf(typeof(DIB))) return null;
            var d = (DIB)Marshal.PtrToStructure(info, typeof(DIB)); if (d.BitsPixel != 32 || d.Bits == IntPtr.Zero) return null;
            using (var b = new Bitmap(d.Width, Math.Abs(d.Height), d.WidthBytes, PixelFormat.Format32bppPArgb, d.Bits)) using (var c = new Bitmap(b)) using (var o = new MemoryStream()) {
                if (d.HeaderHeight > 0) c.RotateFlip(RotateFlipType.RotateNoneFlipY);
                c.Save(o, ImageFormat.Png); return Convert.ToBase64String(o.ToArray());
            }
        } catch (Exception) { return null; } finally { if (bitmap != IntPtr.Zero) DeleteObject(bitmap); Marshal.FreeHGlobal(info); }
    }
}
