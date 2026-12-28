// PJ: Ordner, Zwischenablage und abgelegte Dateien zwischen Mac und Windows, ohne Dienste und Treiber von Dritten.
// Laeuft ohne Administratorrechte in der Sitzung des Benutzers. Die Gegenstelle auf dem Mac ist freigabe.py.
// Weg: localhost:9843 in Windows, von hier an 10.0.2.100:9843. Diese Adresse gibt es nur im Netz der VM, QEMU reicht sie an freigabe.py weiter.
using System; using System.Collections; using System.Collections.Generic; using System.Drawing; using System.Drawing.Imaging; using System.IO; using System.Net; using System.Net.NetworkInformation;
using System.Net.Sockets; using System.Reflection; using System.Runtime.InteropServices; using System.Text; using System.Threading; using System.Web.Script.Serialization; using System.Windows.Forms; using Microsoft.Win32;

class PjAustausch : Form {
    public const int Version = 1; const int Port = 9843; const string Peer = "10.0.2.100", Base = "http://localhost:9843/", Store = @"Software\Fensterwerk\Laufwerke"; const int ClipLimit = 32 << 20;
    [DllImport("user32.dll")] static extern bool AddClipboardFormatListener(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetClipboardOwner();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr c);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("iphlpapi.dll")] static extern int SendARP(uint to, uint from, byte[] mac, ref int length);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern void SHChangeNotify(int e, uint flags, string a, IntPtr b);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] class NetResource { public int Scope, Type, DisplayType, Usage; public string LocalName, RemoteName, Comment, Provider; }
    [DllImport("mpr.dll", CharSet = CharSet.Unicode)] static extern int WNetAddConnection2(NetResource r, string password, string user, int flags);
    [DllImport("mpr.dll", CharSet = CharSet.Unicode)] static extern int WNetCancelConnection2(string name, int flags, bool force);
    [DllImport("mpr.dll", CharSet = CharSet.Unicode)] static extern int WNetGetConnection(string local, StringBuilder remote, ref int length);

    readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 64 << 20 };
    readonly object driveGate = new object(); List<string> wanted = new List<string>(); volatile bool clip; string last = "";

    [STAThread] static void Main() {
        bool first;
        using (new Mutex(true, "PJAustausch", out first)) {
            if (!first) return;
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch (EntryPointNotFoundException) { }
            Prepare(); Application.Run(new PjAustausch());
        }
    }
    public static void Prepare() { ServicePointManager.DefaultConnectionLimit = 16; ServicePointManager.Expect100Continue = false; }
    PjAustausch() { ShowInTaskbar = false; FormBorderStyle = FormBorderStyle.None; WindowState = FormWindowState.Minimized; }
    protected override void SetVisibleCore(bool v) {
        if (!IsHandleCreated) {
            CreateHandle(); AddClipboardFormatListener(Handle);
            Background(Forward); Background(Listen); Background(Drives); Background(PollClip);
        }
        base.SetVisibleCore(false);
    }
    static void Background(ThreadStart s) { var t = new Thread(s); t.IsBackground = true; t.SetApartmentState(ApartmentState.STA); t.Start(); }

    // MARK: Netz
    static HttpWebRequest Request(string path, string method, int ms) {
        var r = (HttpWebRequest)WebRequest.Create(Base + path); r.Proxy = null; r.Method = method; r.Timeout = ms; r.ReadWriteTimeout = ms; r.KeepAlive = false; r.Headers["X-PJ-Clip"] = "1"; return r;
    }
    static void Put(string path, string type, byte[] b) {
        var r = Request(path, "PUT", 20000); r.ContentType = type; r.ContentLength = b.Length;
        using (var o = r.GetRequestStream()) o.Write(b, 0, b.Length);
        r.GetResponse().Close();
    }
    // In einem fremden Netz koennte 10.0.2.100 ein echter Rechner sein. Nur das Netz von QEMU antwortet mit dieser Hardwareadresse.
    static bool PeerIsHost() {
        bool near = false;
        foreach (var n in NetworkInterface.GetAllNetworkInterfaces()) foreach (var a in n.GetIPProperties().UnicastAddresses) near |= a.Address.ToString().StartsWith("10.0.2.");
        var mac = new byte[8]; int length = mac.Length;
        return near && SendARP(BitConverter.ToUInt32(IPAddress.Parse(Peer).GetAddressBytes(), 0), 0, mac, ref length) == 0 && length == 6 && BitConverter.ToString(mac, 0, 6) == "52-55-0A-00-02-64";
    }
    static void Forward() {
        while (true) {
            try { Serve(new TcpListener(IPAddress.Loopback, Port), Peer, Port, PeerIsHost); }
            // Belegt ist der Port, solange noch spice-webdavd laeuft oder ein zweiter Benutzer angemeldet ist. Beide fuehren zum selben Ziel.
            catch (SocketException) { }
            Thread.Sleep(5000);
        }
    }
    public static void Serve(TcpListener l, string host, int port, Func<bool> allowed) {
        l.Start(64); bool good = false; int at = 0;
        try {
            while (true) {
                TcpClient c = l.AcceptTcpClient();
                if (!good || Environment.TickCount - at > 30000) { good = allowed(); at = Environment.TickCount; }
                if (!good) { c.Close(); continue; }
                ThreadPool.QueueUserWorkItem(_ => Connect(c, host, port));
            }
        } finally { l.Stop(); }
    }
    static void Connect(TcpClient a, string host, int port) {
        var b = new TcpClient();
        try { a.NoDelay = b.NoDelay = true; b.Connect(host, port); } catch (SocketException) { a.Close(); b.Close(); return; }
        var t = new Thread(() => Pump(a, b)); t.IsBackground = true; t.Start();
        Pump(b, a); t.Join(); a.Close(); b.Close();
    }
    static void Pump(TcpClient from, TcpClient to) {
        try {
            var b = new byte[65536]; int n; NetworkStream i = from.GetStream(), o = to.GetStream();
            while ((n = i.Read(b, 0, b.Length)) > 0) o.Write(b, 0, n);
            to.Client.Shutdown(SocketShutdown.Send);
        } catch (Exception) { from.Close(); to.Close(); }
    }

    // MARK: Ereignisse vom Mac
    void Listen() {
        int v = 0;
        while (true) {
            try {
                string s;
                using (var a = Request(".pj-ereignis?v=" + v + "&fassung=" + Version, "GET", 40000).GetResponse()) using (var r = new StreamReader(a.GetResponseStream(), Encoding.UTF8)) s = r.ReadToEnd();
                var m = (Dictionary<string, object>)json.DeserializeObject(s);
                clip = (bool)m["zwischenablage"];
                var names = new List<string>(); foreach (Dictionary<string, object> o in (IEnumerable)m["ordner"]) names.Add((string)o["name"]);
                lock (driveGate) { wanted = names; Monitor.Pulse(driveGate); }
                foreach (Dictionary<string, object> d in (IEnumerable)m["ablage"]) { var drop = d; Background(() => Drop(drop)); }
                v = (int)m["v"];
            } catch (Exception) { v = 0; Thread.Sleep(3000); }
        }
    }

    // MARK: Laufwerke
    static string Remote(string name) { return @"\\localhost@" + Port + @"\" + name; }
    static string Target(string letter) { var s = new StringBuilder(1024); int n = s.Capacity; return WNetGetConnection(letter, s, ref n) == 0 ? s.ToString() : null; }
    // Jeder Ordner bekommt ein eigenes Laufwerk, von Z: abwaerts, und behaelt seinen Buchstaben.
    void Drives() {
        while (true) {
            List<string> names; lock (driveGate) names = wanted;
            bool complete = false; try { complete = Connect(names); } catch (Exception) { }
            lock (driveGate) if (ReferenceEquals(names, wanted)) Monitor.Wait(driveGate, complete ? 60000 : 5000);
        }
    }
    static bool Connect(List<string> names) {
        string prefix = Remote(""); var have = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase); var used = new HashSet<string>(); bool complete = true;
        for (char c = 'A'; c <= 'Z'; c++) {
            string letter = c + ":", to = Target(letter); if (to == null) continue;
            used.Add(letter); if (!to.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) continue;
            string name = to.Substring(prefix.Length).TrimEnd('\\');
            if (names.Exists(x => string.Equals(x, name, StringComparison.OrdinalIgnoreCase)) && !have.ContainsKey(name)) { have[name] = letter; continue; }
            // Der Ordner ist nicht mehr freigegeben. Frueher zeigte ein Laufwerk auf alle Ordner zusammen, das faellt hier ebenfalls weg.
            if (WNetCancelConnection2(letter, 0, true) == 0) { used.Remove(letter); SHChangeNotify(0x80, 5, letter + "\\", IntPtr.Zero); } else complete = false;
        }
        foreach (var d in DriveInfo.GetDrives()) used.Add(d.Name.Substring(0, 2).ToUpperInvariant());
        using (var key = Registry.CurrentUser.CreateSubKey(Store)) foreach (string name in names) {
            if (have.ContainsKey(name)) continue;
            string letter = key.GetValue(name) as string;
            if (letter == null || used.Contains(letter)) { letter = null; for (char c = 'Z'; c > 'C' && letter == null; c--) if (!used.Contains(c + ":")) letter = c + ":"; }
            if (letter == null) return false;
            using (var label = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\MountPoints2\" + Remote(name).Replace('\\', '#'))) label.SetValue("_LabelFromReg", name + " (Mac)");
            if (WNetAddConnection2(new NetResource { Type = 1, LocalName = letter, RemoteName = Remote(name) }, null, null, 4) != 0) { complete = false; continue; }
            used.Add(letter); key.SetValue(name, letter); SHChangeNotify(0x100, 5, letter + "\\", IntPtr.Zero);
        }
        return complete;
    }

    // MARK: Zwischenablage
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x031D && clip) try { Copied(); } catch (Exception) { }
        base.WndProc(ref m);
    }
    void Copied() {
        uint pid; GetWindowThreadProcessId(GetClipboardOwner(), out pid); if (pid == (uint)System.Diagnostics.Process.GetCurrentProcess().Id) return;
        IDataObject d = Clipboard.GetDataObject();
        if (d == null || d.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing") || d.GetDataPresent("Clipboard Viewer Ignore")) return;
        if (d.GetDataPresent(DataFormats.UnicodeText)) {
            var s = (string)d.GetData(DataFormats.UnicodeText); if (string.IsNullOrEmpty(s) || s == last || s.Length > 500000) return;
            last = s; Upload("text/plain; charset=utf-8", Encoding.UTF8.GetBytes(s.Replace("\r\n", "\n"))); return;
        }
        byte[] b = null; var png = d.GetDataPresent("PNG") ? d.GetData("PNG") as MemoryStream : null;
        if (png != null) b = png.ToArray();
        else if (d.GetDataPresent(DataFormats.Bitmap)) using (var i = d.GetData(DataFormats.Bitmap) as Image) if (i != null) using (var o = new MemoryStream()) { i.Save(o, ImageFormat.Png); b = o.ToArray(); }
        if (b == null || b.Length > ClipLimit) return;
        last = ""; Upload("image/png", b);
    }
    static void Upload(string type, byte[] b) { ThreadPool.QueueUserWorkItem(_ => { try { Put(".pj-clip", type, b); } catch (Exception) { } }); }
    void PollClip() {
        string v = "-1";
        while (true) try {
            using (var a = (HttpWebResponse)Request(".pj-clip?v=" + v, "GET", 40000).GetResponse()) {
                string next = a.Headers["X-V"];
                if (a.StatusCode == HttpStatusCode.OK) using (var o = new MemoryStream()) {
                    a.GetResponseStream().CopyTo(o); var b = o.ToArray(); bool png = a.ContentType == "image/png";
                    if (clip) Invoke((Action)(() => { try { Paste(b, png); } catch (Exception) { } }));
                }
                v = next ?? "-1";
            }
        } catch (Exception) { v = "-1"; Thread.Sleep(3000); }
    }
    void Paste(byte[] b, bool png) {
        if (!png) { string s = Encoding.UTF8.GetString(b).Replace("\r\n", "\n").Replace("\n", "\r\n"); last = s; Clipboard.SetDataObject(s, true, 10, 50); return; }
        using (var raw = new MemoryStream(b)) using (var i = new Bitmap(raw)) { var d = new DataObject(); d.SetData("PNG", false, new MemoryStream(b)); d.SetImage(i); last = ""; Clipboard.SetDataObject(d, true, 10, 50); }
    }

    // MARK: Abgelegte Dateien
    void Drop(Dictionary<string, object> d) {
        string fault = "", id = (string)d["id"];
        try {
            string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), folder = desktop;
            try { folder = FolderAt(new Point((int)d["x"], (int)d["y"])) ?? desktop; } catch (Exception) { }
            try { Receive(id, (IEnumerable)d["dateien"], folder); }
            catch (UnauthorizedAccessException) { if (folder == desktop) throw; Receive(id, (IEnumerable)d["dateien"], folder = desktop); }
            SHChangeNotify(0x1000, 5, folder, IntPtr.Zero);
        } catch (Exception e) { fault = e.Message; if (fault == "") fault = e.GetType().Name; }
        try { Put(".pj-fertig/" + id, "text/plain; charset=utf-8", Encoding.UTF8.GetBytes(fault)); } catch (Exception) { }
    }
    // Der Ordner des Explorer-Fensters unter dem Mauszeiger, sonst null.
    static string FolderAt(Point p) {
        IntPtr w = GetAncestor(WindowFromPoint(p), 2); var s = new StringBuilder(512); GetClassName(w, s, s.Capacity);
        if (s.ToString() != "CabinetWClass" && s.ToString() != "ExploreWClass") return null;
        GetWindowText(w, s, s.Capacity); string title = s.ToString(), found = null;
        object windows = Get(Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")), "Windows", BindingFlags.InvokeMethod); int n = Convert.ToInt32(Get(windows, "Count"));
        for (int i = 0; i < n; i++) try {
            object x = windows.GetType().InvokeMember("Item", BindingFlags.InvokeMethod, null, windows, new object[] { i });
            if (x == null || Convert.ToInt64(Get(x, "HWND")) != w.ToInt64()) continue;
            string path = Get(Get(Get(Get(x, "Document"), "Folder"), "Self"), "Path") as string; if (path == null || !Directory.Exists(path)) continue;
            // In Windows 11 teilen sich mehrere Registerkarten ein Fenster. Der Titel nennt die vordere.
            if (found == null || title.StartsWith(Get(x, "LocationName") as string ?? "\0", StringComparison.CurrentCulture)) found = path;
        } catch (Exception) { }
        return found;
    }
    static object Get(object o, string name, BindingFlags how = BindingFlags.GetProperty) { return o.GetType().InvokeMember(name, how, null, o, null); }
    // Mac-Namen duerfen Zeichen enthalten, die Windows nicht kennt oder als Pfad versteht.
    public static string Safe(string name) {
        var s = new StringBuilder(); foreach (char c in name) s.Append(c < 32 || "<>:\"/\\|?*".IndexOf(c) >= 0 ? '_' : c);
        string r = s.ToString().TrimEnd(' ', '.'); if (r == "") return "_";
        string stem = r.Split('.')[0].TrimEnd().ToUpperInvariant();
        bool device = stem == "CON" || stem == "PRN" || stem == "AUX" || stem == "NUL" || stem.Length == 4 && (stem.StartsWith("COM") || stem.StartsWith("LPT")) && char.IsDigit(stem[3]);
        return device ? "_" + r : r;
    }
    static string Unique(string folder, string name) {
        string p = Path.Combine(folder, name), stem = Path.GetFileNameWithoutExtension(name), end = Path.GetExtension(name);
        for (int i = 2; File.Exists(p) || Directory.Exists(p); i++) p = Path.Combine(folder, stem + " (" + i + ")" + end);
        return p;
    }
    public static void Receive(string id, IEnumerable files, string folder) {
        var tops = new Dictionary<string, string>();
        foreach (Dictionary<string, object> f in files) {
            string[] parts = ((string)f["pfad"]).Split('/'); bool dir = (bool)f["ordner"]; string to;
            if (!tops.TryGetValue(parts[0], out to)) tops[parts[0]] = to = Unique(folder, Safe(parts[0]));
            for (int i = 1; i < parts.Length; i++) to = Path.Combine(to, Safe(parts[i]));
            if (dir) { Directory.CreateDirectory(to); continue; }
            string part = to + ".part";
            try {
                using (var a = Request(".pj-datei/" + id + "/" + f["n"], "GET", 60000).GetResponse()) using (var o = File.Create(part)) {
                    a.GetResponseStream().CopyTo(o, 1 << 18);
                    if (o.Length != a.ContentLength) throw new IOException("Die Übertragung von " + parts[parts.Length - 1] + " brach ab.");
                }
                if (File.Exists(to)) to = Unique(Path.GetDirectoryName(to), Path.GetFileName(to));
                File.Move(part, to);
            } finally { if (File.Exists(part)) File.Delete(part); }
        }
    }
}
