// Fensterwerk (PJ Labs): Helfer fuer den MCP-Server. Offene PowerShell, Dialoge lesen und bedienen, ganze Ablaeufe, Befehle an EPLAN.
// Laeuft in der Sitzung des Benutzers, gestartet von der Aufgabe "Fensterwerk Agent". Hoert nur auf den seriellen VirtIO-Anschluss der VM, nie auf das Netz.
// Eine Nachricht ist eine Zeile JSON mit "id" und "op", die Antwort traegt dieselbe id. C# 5, damit der Compiler genuegt, den Windows 10 und 11 mitbringen.
using System; using System.Collections; using System.Collections.Generic; using System.Diagnostics; using System.IO; using System.IO.Compression; using System.Linq; using System.Management.Automation;
using System.Management.Automation.Runspaces; using System.Net; using System.Reflection; using System.Runtime.InteropServices; using System.Text; using System.Text.RegularExpressions; using System.Threading;
using System.Web.Script.Serialization; using System.Windows.Automation;
using Map = System.Collections.Generic.Dictionary<string, object>;

class Fehler : Exception { public Fehler(string s) : base(s) { } }
// Bewusst kein Fehler: Darauf wird nicht erneut gewartet, der Ablauf haelt sofort an.
class Moved : Exception { public Moved() : base("Angehalten, weil jemand die Maus bewegt hat.") { } }

static class PjAgent {
    public const int Version = 3; const string Port = @"\\.\Global\dev.pjlabs.fensterwerk.agent";
    static readonly object writing = new object(); static IntPtr port = new IntPtr(-1); static readonly object gate = new object();
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateFile(string n, uint a, uint s, IntPtr sa, uint c, uint f, IntPtr t);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadFile(IntPtr h, IntPtr b, int n, IntPtr done, ref NativeOverlapped o);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool WriteFile(IntPtr h, IntPtr b, int n, IntPtr done, ref NativeOverlapped o);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetOverlappedResult(IntPtr h, ref NativeOverlapped o, out int n, bool wait);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr c);

    static JavaScriptSerializer Json() { return new JavaScriptSerializer { MaxJsonLength = 32 << 20, RecursionLimit = 50 }; }
    public static string S(Map m, string k, string d = null) { object v; return m.TryGetValue(k, out v) && v != null ? Convert.ToString(v, System.Globalization.CultureInfo.InvariantCulture) : d; }
    public static int I(Map m, string k, int d) { object v; return m.TryGetValue(k, out v) && v != null ? Convert.ToInt32(v) : d; }
    public static bool B(Map m, string k) { object v; return m.TryGetValue(k, out v) && v != null && Convert.ToBoolean(v); }
    public static object[] A(Map m, string k) { object v; return m.TryGetValue(k, out v) && v is object[] ? (object[])v : new object[0]; }
    public static string Reason(Exception e) { while (e.InnerException != null && (e is TargetInvocationException || e is AggregateException)) e = e.InnerException; return e is Fehler || e is Moved ? e.Message : e.GetType().Name + ": " + e.Message; }

    static IntPtr Open() { lock (gate) { if (port == new IntPtr(-1)) port = CreateFile(Port, 0xC0000000, 0, IntPtr.Zero, 3, 0x40000000, IntPtr.Zero); return port; } }
    static void Drop(IntPtr h) { lock (gate) if (h == port && h != new IntPtr(-1)) { CloseHandle(h); port = new IntPtr(-1); } }
    // o liegt auf dem Stapel und bleibt dort stehen, bis Windows fertig ist.
    static int Transfer(IntPtr h, IntPtr buffer, int length, bool write) {
        using (var done = new ManualResetEvent(false)) {
            var o = new NativeOverlapped(); o.EventHandle = done.SafeWaitHandle.DangerousGetHandle(); int n;
            bool ok = write ? WriteFile(h, buffer, length, IntPtr.Zero, ref o) : ReadFile(h, buffer, length, IntPtr.Zero, ref o);
            if (!ok && Marshal.GetLastWin32Error() != 997) return -1;
            return GetOverlappedResult(h, ref o, out n, true) ? n : -1;
        }
    }
    static void Send(Map m) {
        byte[] b = Encoding.UTF8.GetBytes(Json().Serialize(m) + "\n");
        lock (writing) {
            IntPtr buffer = Marshal.AllocHGlobal(b.Length); Marshal.Copy(b, 0, buffer, b.Length);
            for (int at = 0; at < b.Length; ) {
                IntPtr h = Open(); if (h == new IntPtr(-1)) break;
                int n = Transfer(h, IntPtr.Add(buffer, at), Math.Min(32768, b.Length - at), true); if (n <= 0) break; at += n;
            }
            Marshal.FreeHGlobal(buffer);
        }
    }

    [MTAThread] static void Main() {
        bool first;
        using (new Mutex(true, "PJAgent", out first)) {
            if (!first) return;
            try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch (EntryPointNotFoundException) { }
            IntPtr buffer = Marshal.AllocHGlobal(65536); var line = new MemoryStream(); var part = new byte[65536]; int last = Environment.TickCount;
            while (true) {
                IntPtr h = Open(); if (h == new IntPtr(-1)) { Thread.Sleep(500); continue; }
                int n = Transfer(h, buffer, 65536, false);
                // Ohne Gegenstelle auf dem Mac liefert der Treiber sofort nichts. Kurz nach einer Anfrage wird oefter nachgesehen.
                if (n <= 0) { if (n < 0) Drop(h); line.SetLength(0); Thread.Sleep(n < 0 ? 300 : Environment.TickCount - last < 60000 ? 10 : 80); continue; }
                last = Environment.TickCount; Marshal.Copy(buffer, part, 0, n);
                for (int i = 0; i < n; i++) {
                    if (part[i] != 10) { if (line.Length < 8 << 20) line.WriteByte(part[i]); continue; }
                    string s = Encoding.UTF8.GetString(line.ToArray()); line.SetLength(0);
                    var t = new Thread(() => Answer(s)); t.IsBackground = true; t.Start();
                }
            }
        }
    }
    static void Answer(string s) {
        Map m; try { m = Json().DeserializeObject(s) as Map; } catch (Exception) { return; }
        if (m == null || !m.ContainsKey("id")) return;
        var r = new Map(); var w = Stopwatch.StartNew();
        try {
            switch (S(m, "op")) {
                case "hallo": r["version"] = Version; r["benutzer"] = Environment.UserName; break;
                case "powershell": Shell.Run(S(m, "skript", ""), I(m, "zeitlimit", 60), r); break;
                case "lesen": lock (Ui.Busy) Ui.Read(m, r); break;
                case "tippen": lock (Ui.Busy) Ui.Type(S(m, "text", "")); break;
                case "ablauf": lock (Ui.Busy) Flow.Run(m, r); break;
                case "eplan": Eplan.Run(m, r); break;
                case "stand": Projekt.State(S(m, "projekt", ""), r); break;
                case "datei": Projekt.Piece(S(m, "pfad", ""), m, r); break;
                default: throw new Fehler("Unbekannter Befehl.");
            }
            r["ok"] = true;
        } catch (Exception e) { r["ok"] = false; r["fehler"] = Reason(e); }
        r["id"] = m["id"]; r["ms"] = w.ElapsedMilliseconds; Send(r);
    }
}

// Eine PowerShell, die offen bleibt. Variablen eines Skripts gelten nur fuer dieses Skript.
static class Shell {
    static Runspace space; static readonly object busy = new object();
    public static void Run(string script, int limit, Map r) {
        if (!Monitor.TryEnter(busy, 2000)) throw new Fehler("In der offenen PowerShell läuft noch ein anderer Befehl.");
        try {
            if (space == null || space.RunspaceStateInfo.State != RunspaceState.Opened) { space = RunspaceFactory.CreateRunspace(); space.Open(); }
            using (var p = PowerShell.Create()) {
                p.Runspace = space; p.AddScript("$ProgressPreference='SilentlyContinue'\n" + script, true).AddCommand("Out-String").AddParameter("Width", 400);
                var wait = p.BeginInvoke();
                if (!wait.AsyncWaitHandle.WaitOne(limit * 1000)) {
                    p.BeginStop(null, null); space = null;
                    throw new Fehler("Nach " + limit + " Sekunden abgebrochen.");
                }
                string fault = null; var o = new StringBuilder();
                try { foreach (var x in p.EndInvoke(wait)) o.Append(x); } catch (RuntimeException e) { fault = e.Message; }
                r["ausgabe"] = o.ToString().TrimEnd(); var errors = p.Streams.Error.Select(x => x.ToString() + (x.InvocationInfo != null ? x.InvocationInfo.PositionMessage : "")).ToList();
                if (fault != null) errors.Add(fault); if (errors.Count > 0) r["fehlerausgabe"] = string.Join("\n", errors.Take(20));
            }
        } finally { Monitor.Exit(busy); }
    }
}

class Node { public int Nr, Depth; public AutomationElement E; public string Type, Name, Value, Id, State; public System.Windows.Rect R; public bool On; }

static class Ui {
    public static readonly object Busy = new object();
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct MOUSE { public int X, Y; public uint Data, Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Sequential)] struct KEY { public ushort Vk, Scan; public uint Flags, Time; public IntPtr Extra; }
    [StructLayout(LayoutKind.Explicit)] struct UNION { [FieldOffset(0)] public MOUSE M; [FieldOffset(0)] public KEY K; }
    [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint Type; public UNION U; }
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern uint SendInput(uint n, INPUT[] i, int size);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr h);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int InternalGetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern short VkKeyScan(char c);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int n);

    // Hier hat der Helfer die Maus zuletzt gelassen. Steht sie woanders, hat sie jemand bewegt.
    static POINT Rest;
    public static void Watch() { GetCursorPos(out Rest); }
    public static void Undisturbed() { POINT p; GetCursorPos(out p); if (Math.Abs(p.X - Rest.X) > 6 || Math.Abs(p.Y - Rest.Y) > 6) throw new Moved(); }
    public static uint Process(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return p; }

    // ---------- Fenster ----------
    public static string Title(IntPtr h) { var b = new StringBuilder(512); InternalGetWindowText(h, b, 512); return b.ToString(); }
    public static List<IntPtr> Windows() {
        var l = new List<IntPtr>();
        EnumWindows((h, x) => { int c; if (IsWindowVisible(h) && Title(h) != "" && Title(h) != "Program Manager" && !(DwmGetWindowAttribute(h, 14, out c, 4) == 0 && c != 0)) l.Add(h); return true; }, IntPtr.Zero);
        return l;
    }
    public static IntPtr Window(string part) {
        var l = Windows(); var same = l.Where(h => string.Equals(Title(h), part, StringComparison.OrdinalIgnoreCase)).ToList();
        if (same.Count == 0) same = l.Where(h => Title(h).IndexOf(part, StringComparison.OrdinalIgnoreCase) >= 0).ToList();
        return same.Count == 0 ? IntPtr.Zero : same[0]; // das vorderste zuerst
    }
    public static void Front(IntPtr h) {
        if (GetForegroundWindow() == h) return;
        if (IsIconic(h)) ShowWindow(h, 9);
        // Windows laesst nur den Prozess mit der letzten Eingabe ein Fenster nach vorn holen.
        Send(new[] { Vk(0, false), Vk(0, true) }); SetForegroundWindow(h);
        for (int i = 0; i < 40 && GetForegroundWindow() != h; i++) Thread.Sleep(10);
        if (GetForegroundWindow() != h) throw new Fehler("Das Fenster „" + Title(h) + "“ kommt nicht nach vorn." + (IsWindowEnabled(h) ? "" : " Davor ist noch ein Dialog offen."));
    }

    // ---------- Eingaben ----------
    static INPUT Vk(ushort vk, bool up) { var i = new INPUT { Type = 1 }; i.U.K = new KEY { Vk = vk, Flags = (up ? 2u : 0) | (vk >= 0x21 && vk <= 0x2E || vk == 0x5B ? 1u : 0) }; return i; }
    static INPUT Ch(char c, bool up) { var i = new INPUT { Type = 1 }; i.U.K = new KEY { Scan = c, Flags = 4u | (up ? 2u : 0) }; return i; }
    static void Send(INPUT[] l) { if (SendInput((uint)l.Length, l, Marshal.SizeOf(typeof(INPUT))) != l.Length) throw new Fehler("Windows nimmt gerade keine Eingaben an (Sperrbildschirm oder Sicherheitsabfrage)."); }
    public static void Type(string s) {
        s = s.Replace("\r\n", "\n"); var l = new List<INPUT>();
        for (int i = 0; i < s.Length; i++) {
            if (s[i] == '\n') { l.Add(Vk(13, false)); l.Add(Vk(13, true)); } else if (s[i] == '\t') { l.Add(Vk(9, false)); l.Add(Vk(9, true)); } else { l.Add(Ch(s[i], false)); l.Add(Ch(s[i], true)); }
            if (l.Count >= 64 || i == s.Length - 1) { Send(l.ToArray()); l.Clear(); Thread.Sleep(5); }
        }
    }
    static readonly Dictionary<string, ushort> Names = new Dictionary<string, ushort> { { "strg", 0x11 }, { "ctrl", 0x11 }, { "alt", 0x12 }, { "shift", 0x10 }, { "umschalt", 0x10 }, { "win", 0x5B }, { "enter", 13 }, { "return", 13 }, { "esc", 27 }, { "escape", 27 },
        { "tab", 9 }, { "space", 32 }, { "leertaste", 32 }, { "backspace", 8 }, { "entf", 0x2E }, { "del", 0x2E }, { "delete", 0x2E }, { "einfg", 0x2D }, { "insert", 0x2D }, { "pos1", 0x24 }, { "home", 0x24 }, { "ende", 0x23 }, { "end", 0x23 }, { "pageup", 0x21 }, { "pagedown", 0x22 }, { "left", 0x25 }, { "up", 0x26 }, { "right", 0x27 }, { "down", 0x28 } };
    public static void Keys(string s) {
        var l = new List<ushort>();
        foreach (string p in s.Split('+')) {
            string k = p.Trim().ToLowerInvariant(); ushort v; int f;
            if (Names.TryGetValue(k, out v)) l.Add(v);
            else if (k.Length > 1 && k[0] == 'f' && int.TryParse(k.Substring(1), out f) && f >= 1 && f <= 24) l.Add((ushort)(0x6F + f));
            else if (k.Length == 1 && VkKeyScan(k[0]) != -1) l.Add((ushort)(VkKeyScan(k[0]) & 0xFF));
            else throw new Fehler("Unbekannte Taste: " + p);
        }
        Send(l.Select(v => Vk(v, false)).ToArray()); Thread.Sleep(15); l.Reverse(); Send(l.Select(v => Vk(v, true)).ToArray());
    }
    public static void Click(int x, int y, string button, int count) {
        uint d = button == "right" ? 8u : button == "middle" ? 0x20u : 2u; SetCursorPos(x, y); GetCursorPos(out Rest); Thread.Sleep(15);
        for (int i = 0; i < count; i++) foreach (uint f in new[] { d, d * 2 }) { var e = new INPUT { Type = 0 }; e.U.M = new MOUSE { Flags = f }; Send(new[] { e }); Thread.Sleep(10); }
    }

    // ---------- Lesen ----------
    static readonly HashSet<string> Long = new HashSet<string> { "Table", "DataGrid", "List", "Tree" };
    static readonly HashSet<string> Dull = new HashSet<string> { "Pane", "Custom", "Group", "Window", "ToolBar", "Thumb", "Separator", "ScrollBar", "TitleBar", "Image", "Document" };
    static List<Node> known = new List<Node>(); static IntPtr knownWindow; static int counter;
    static CacheRequest Wanted() {
        var c = new CacheRequest { TreeFilter = Automation.ControlViewCondition, AutomationElementMode = AutomationElementMode.Full };
        foreach (var p in new AutomationProperty[] { AutomationElement.NameProperty, AutomationElement.ControlTypeProperty, AutomationElement.AutomationIdProperty, AutomationElement.BoundingRectangleProperty, AutomationElement.IsEnabledProperty,
            AutomationElement.IsOffscreenProperty, AutomationElement.IsPasswordProperty, ValuePattern.ValueProperty, TogglePattern.ToggleStateProperty, SelectionItemPattern.IsSelectedProperty }) c.Add(p);
        return c;
    }
    static object Cached(AutomationElement e, AutomationProperty p) { try { object v = e.GetCachedPropertyValue(p, true); return v == AutomationElement.NotSupported ? null : v; } catch (Exception) { return null; } }
    static Node Make(AutomationElement e, int depth) {
        var c = e.Cached; var n = new Node { E = e, Depth = depth, Type = c.ControlType == null ? "?" : c.ControlType.ProgrammaticName.Replace("ControlType.", ""), Name = c.Name ?? "", Id = c.AutomationId ?? "", R = c.BoundingRectangle, On = c.IsEnabled };
        n.Value = c.IsPassword ? "(verborgen)" : Cached(e, ValuePattern.ValueProperty) as string ?? "";
        object t = Cached(e, TogglePattern.ToggleStateProperty), s = Cached(e, SelectionItemPattern.IsSelectedProperty);
        n.State = t is ToggleState ? (ToggleState)t == ToggleState.On ? "an" : (ToggleState)t == ToggleState.Off ? "aus" : "teilweise" : s is bool && (bool)s ? "gewählt" : "";
        return n;
    }
    static bool Visible(Node n, System.Windows.Rect inside) { return !n.R.IsEmpty && n.R.Width >= 1 && n.R.Height >= 1 && n.R.IntersectsWith(inside); }
    // Ebene fuer Ebene, damit die Knoepfe eines Dialogs vor dem Inhalt grosser Tabellen kommen. In Tabellen und Listen zaehlen nur sichtbare Zeilen.
    public static List<Node> Scan(AutomationElement root, int budget, int max, out bool complete) {
        var w = Stopwatch.StartNew(); var cr = Wanted(); var all = new List<Node>(); var queue = new Queue<Node>(); complete = true;
        var top = Make(root.GetUpdatedCache(cr), 0); queue.Enqueue(top);
        while (queue.Count > 0) {
            if (w.ElapsedMilliseconds > budget || all.Count >= max) { complete = false; break; }
            var n = queue.Dequeue(); if (n.Depth > 14) { complete = false; continue; }
            try {
                if (Long.Contains(n.Type)) {
                    int seen = 0, shown = 0; var c = TreeWalker.ControlViewWalker.GetFirstChild(n.E, cr);
                    while (c != null) {
                        var k = Make(c, n.Depth + 1); seen++;
                        if (Visible(k, n.R)) { shown++; all.Add(k); queue.Enqueue(k); } else if (shown > 0 && !k.R.IsEmpty) break;
                        if (shown >= 80 || seen >= 400 || w.ElapsedMilliseconds > budget) { complete = false; break; }
                        c = TreeWalker.ControlViewWalker.GetNextSibling(c, cr);
                    }
                } else using (cr.Activate()) foreach (AutomationElement c in n.E.FindAll(TreeScope.Children, Condition.TrueCondition)) {
                    var k = Make(c, n.Depth + 1); if (!Visible(k, top.R) && k.Type != "Menu") continue; all.Add(k); queue.Enqueue(k);
                }
            } catch (ElementNotAvailableException) { complete = false; } catch (COMException) { complete = false; } catch (TimeoutException) { complete = false; }
        }
        return all;
    }
    static bool Telling(Node n) { return n.Name != "" && n.Type != "Pane" && n.Type != "TitleBar" && n.Type != "ScrollBar" || n.Value != "" || !Dull.Contains(n.Type) && n.Type != "Text"; }
    static void Remember(IntPtr h, List<Node> l, bool add) {
        if (!add || h != knownWindow) { known = new List<Node>(); knownWindow = h; }
        foreach (var n in l) { n.Nr = ++counter; known.Add(n); }
        if (known.Count > 4000) known.RemoveRange(0, known.Count - 4000);
    }
    static List<Node> Fresh(IntPtr h, int budget, int max, out bool complete) { var l = Scan(AutomationElement.FromHandle(h), budget, max, out complete); Remember(h, l, false); return l; }
    public static void Read(Map m, Map r) {
        IntPtr h = GetForegroundWindow(); string want = PjAgent.S(m, "fenster"); if (want != null) { h = Window(want); if (h == IntPtr.Zero) throw new Fehler("Kein Fenster „" + want + "“ offen."); }
        r["fenster"] = Title(h); r["offen"] = Windows().Select(Title).Take(20).ToArray(); if (h == IntPtr.Zero) return;
        int budget = Math.Min(20000, PjAgent.I(m, "zeit_ms", 1500)), max = Math.Min(2000, PjAgent.I(m, "max", 300)); bool complete; List<Node> l;
        if (m.ContainsKey("bereich") && m["bereich"] != null) { l = Scan(Find(h, m["bereich"], false).E, budget, max, out complete); Remember(h, l, true); } else l = Fresh(h, budget, max, out complete);
        r["vollstaendig"] = complete;
        r["elemente"] = l.Where(Telling).Select(n => (object)(n.Nr + " " + new string(' ', Math.Max(0, n.Depth - 1)) + n.Type + (n.Name != "" ? " „" + Cut(n.Name) + "“" : "") + (n.Value != "" && n.Value != n.Name ? " = " + Cut(n.Value) : "")
            + (n.State != "" ? " [" + n.State + "]" : "") + (n.On ? "" : " [gesperrt]") + " @" + (int)(n.R.X + n.R.Width / 2) + "," + (int)(n.R.Y + n.R.Height / 2))).ToArray();
    }
    public static string Lines(string s) { return s.Replace("\r\n", "\n").Replace('\r', '\n'); }
    static string Cut(string s) { s = s.Replace("\r", "").Replace("\n", " "); return s.Length > 160 ? s.Substring(0, 160) + "…" : s; }

    // ---------- Finden und Bedienen ----------
    static string Plain(string s) { return (s ?? "").Replace("&", "").Trim().TrimEnd(':', '.', '…', ' ').ToLowerInvariant(); }
    static readonly HashSet<string> Usable = new HashSet<string> { "Button", "SplitButton", "Edit", "ComboBox", "CheckBox", "RadioButton", "MenuItem", "TabItem", "ListItem", "TreeItem", "DataItem", "Hyperlink", "Spinner", "Slider", "HeaderItem", "Document" };
    static bool Alive(Node n) { try { return n.E.Current.IsEnabled == n.On && Plain(n.E.Current.Name) == Plain(n.Name) && !n.E.Current.BoundingRectangle.IsEmpty; } catch (Exception) { return false; } }
    // Fuer Bedingungen: Mehrere Treffer heissen auch „ist da“.
    public static bool Exists(IntPtr h, object target) { try { return Find(h, target, false) != null; } catch (Fehler e) { return e.Message.Contains("nicht eindeutig"); } }
    // target: Nummer aus dem letzten Lesen, Name, oder { name, typ, id }.
    public static Node Find(IntPtr h, object target, bool field) {
        var m = target as Map; string name = m != null ? PjAgent.S(m, "name") : target as string, type = m != null ? PjAgent.S(m, "typ") : null, id = m != null ? PjAgent.S(m, "id") : null; int nr;
        if (m == null && !(target is string) || int.TryParse(name, out nr) && known.Any(n => n.Nr == nr)) {
            nr = Convert.ToInt32(m == null ? target : name); var k = known.FirstOrDefault(n => n.Nr == nr);
            if (k == null || h != knownWindow || !Alive(k)) throw new Fehler("Element " + nr + " gibt es nicht mehr. Bitte neu lesen.");
            return k;
        }
        if (name == null && id == null) throw new Fehler("Es fehlt der Name des Elements.");
        for (int round = 0; round < 2; round++) {
            bool complete = true; var l = known;
            if (round == 1 || h != knownWindow) l = Fresh(h, 4000, 2000, out complete);
            var fit = l.Where(n => (type == null || string.Equals(n.Type, type, StringComparison.OrdinalIgnoreCase)) && (id == null || n.Id == id)).ToList();
            if (name != null) { var same = fit.Where(n => Plain(n.Name) == Plain(name)).ToList(); if (same.Count == 0) same = fit.Where(n => Plain(n.Name).Contains(Plain(name))).ToList(); fit = same; }
            if (fit.Count > 1) { var u = fit.Where(n => field ? n.Type == "Edit" || n.Type == "ComboBox" || n.Type == "CheckBox" || n.Type == "Spinner" : Usable.Contains(n.Type)).ToList(); if (u.Count > 0) fit = u; }
            if (fit.Count > 1) { var u = fit.Where(n => n.On).ToList(); if (u.Count > 0) fit = u; }
            if (round == 0 && h == knownWindow && !(fit.Count == 1 && Alive(fit[0]))) continue;
            string what = "„" + (name ?? id) + "“";
            if (fit.Count == 0) throw new Fehler(what + " gibt es im Fenster „" + Title(h) + "“ nicht." + (complete ? "" : " Das Fenster ist groß und wurde nicht ganz gelesen, bitte mit „bereich“ lesen."));
            if (fit.Count > 1) throw new Fehler(what + " ist nicht eindeutig: " + string.Join(", ", fit.Take(8).Select(n => n.Nr + " " + n.Type + " @" + (int)n.R.X + "," + (int)n.R.Y)) + ". Bitte die Nummer nehmen.");
            return fit[0];
        }
        throw new Fehler("Element nicht gefunden.");
    }
    static T Pattern<T>(AutomationElement e, AutomationPattern p) where T : class { object o; try { return e.TryGetCurrentPattern(p, out o) ? o as T : null; } catch (Exception) { return null; } }
    // Ein Knopf, der einen Dialog oeffnet, kehrt bei manchen Programmen erst nach dem Schliessen zurueck. Deshalb nicht darauf warten.
    static void Briefly(Action a) {
        Exception f = null; var t = new Thread(() => { try { a(); } catch (Exception e) { f = e; } }); t.IsBackground = true; t.Start();
        if (t.Join(1200) && f != null) throw f;
    }
    static void Enabled(Node n) { bool on; try { on = n.E.Current.IsEnabled; } catch (ElementNotAvailableException) { throw new Fehler("„" + n.Name + "“ gibt es nicht mehr."); } if (!on) throw new Fehler("„" + n.Name + "“ ist gesperrt."); }
    static void ClickOn(Node n, int count) { var r = n.E.Current.BoundingRectangle; if (r.IsEmpty) throw new Fehler("„" + n.Name + "“ ist nicht zu sehen."); Click((int)(r.X + r.Width / 2), (int)(r.Y + r.Height / 2), "left", count); }
    public static void Press(Node n) {
        Enabled(n); var i = Pattern<InvokePattern>(n.E, InvokePattern.Pattern); if (i != null) { Briefly(i.Invoke); return; }
        var s = Pattern<SelectionItemPattern>(n.E, SelectionItemPattern.Pattern); if (s != null) { Briefly(s.Select); return; }
        var t = Pattern<TogglePattern>(n.E, TogglePattern.Pattern); if (t != null) { Briefly(t.Toggle); return; }
        var x = Pattern<ExpandCollapsePattern>(n.E, ExpandCollapsePattern.Pattern); if (x != null) { Briefly(x.Expand); return; }
        ClickOn(n, 1);
    }
    public static string Current(Node n) {
        var t = Pattern<TogglePattern>(n.E, TogglePattern.Pattern); if (t != null) return t.Current.ToggleState == ToggleState.On ? "an" : "aus";
        if (n.E.Current.IsPassword) return null;
        var v = Pattern<ValuePattern>(n.E, ValuePattern.Pattern); if (v != null) return v.Current.Value;
        var x = Pattern<TextPattern>(n.E, TextPattern.Pattern); return x != null ? x.DocumentRange.GetText(4000).TrimEnd('\r', '\n') : null;
    }
    public static string Set(Node n, string value) {
        Enabled(n); var t = Pattern<TogglePattern>(n.E, TogglePattern.Pattern);
        if (t != null && n.Type != "Edit") {
            bool on = new[] { "an", "ja", "true", "1", "ein" }.Contains(value.ToLowerInvariant()); if (!on && !new[] { "aus", "nein", "false", "0" }.Contains(value.ToLowerInvariant())) throw new Fehler("„" + n.Name + "“ kennt nur an oder aus.");
            for (int i = 0; i < 3 && (t.Current.ToggleState == ToggleState.On) != on; i++) t.Toggle();
        } else {
            var v = Pattern<ValuePattern>(n.E, ValuePattern.Pattern); bool done = false;
            if (v != null && !v.Current.IsReadOnly) try { v.SetValue(value); done = v.Current.Value == value; } catch (InvalidOperationException) { } catch (COMException) { }
            if (!done && n.Type == "ComboBox") {
                var x = Pattern<ExpandCollapsePattern>(n.E, ExpandCollapsePattern.Pattern);
                if (x != null) {
                    x.Expand(); Thread.Sleep(80); var item = n.E.FindFirst(TreeScope.Descendants, new PropertyCondition(AutomationElement.NameProperty, value, PropertyConditionFlags.IgnoreCase));
                    var s = item == null ? null : Pattern<SelectionItemPattern>(item, SelectionItemPattern.Pattern); if (s != null) { s.Select(); done = true; } try { x.Collapse(); } catch (Exception) { }
                }
            }
            if (!done) {
                try { n.E.SetFocus(); } catch (InvalidOperationException) { ClickOn(n, 1); } Thread.Sleep(30);
                // Mehrzeilige Felder kennen Strg+A nicht immer, ihr Text laesst sich dafuer direkt auswaehlen.
                var x = Pattern<TextPattern>(n.E, TextPattern.Pattern); if (x != null) x.DocumentRange.Select(); else Keys("strg+a");
                Thread.Sleep(20); Keys("entf"); Type(value); Thread.Sleep(60);
            }
        }
        string now = Current(n); if (now == null) return "nicht prüfbar";
        if (!(t != null && n.Type != "Edit") && Lines(now) != Lines(value)) throw new Fehler("„" + n.Name + "“ zeigt „" + Cut(now) + "“ statt „" + Cut(value) + "“.");
        return "geprüft";
    }
}

// Mehrere Schritte in einem Aufruf, auch mit Bedingungen und Schleifen. Haelt beim ersten Schritt an, der nicht klappt, und wenn jemand die Maus bewegt.
class Flow {
    static readonly string[] Kinds = { "fenster", "druecke", "setze", "pruefe", "lies", "text", "tasten", "klick", "warte_fenster", "warte_weg", "warte_element", "pause_ms", "powershell", "eplan", "wenn", "runden", "solange" };
    const int MaxSteps = 5000, MaxLog = 400;
    readonly Map values = new Map(); readonly List<object> log = new List<object>(); readonly Stopwatch total = Stopwatch.StartNew(); int limit, done; string place = "";
    uint bound; // Programm des Fensters aus „fenster“: Text und Tasten gehen nur dorthin

    static T Until<T>(int seconds, Func<T> f, string fault) where T : class {
        var w = Stopwatch.StartNew(); string last = "";
        while (true) { Ui.Undisturbed(); try { T x = f(); if (x != null) return x; } catch (Fehler e) { last = " " + e.Message; } if (w.ElapsedMilliseconds > seconds * 1000L) throw new Fehler(fault + last); Thread.Sleep(40); }
    }
    // Setzt ein, was der Ablauf unterwegs mit „als“ gelesen hat. Alles andere in geschweiften Klammern bleibt stehen.
    object Fill(object o) {
        var s = o as string; if (s != null) { foreach (var v in values) s = s.Replace("{" + v.Key + "}", Convert.ToString(v.Value)); return s; }
        var a = o as object[]; if (a != null) return a.Select(Fill).ToArray();
        var m = o as Map; if (m != null) return m.ToDictionary(e => e.Key, e => Fill(e.Value)); return o;
    }
    // Gelesene Werte stammen aus Fenstern und Dateien in Windows. In einen Befehl kommen sie nur, wenn sie dort nichts ausloesen koennen.
    // Jeder andere Wert geht ueber die Tabelle $werte, dort ist er immer nur Text.
    static readonly Regex Plain = new Regex(@"\A[\p{L}\p{N} _.:\\/+=%!?*~,°§€²³-]*\z"), Option = new Regex(@"(\A| )-\p{L}");
    public static string Script(string s, Map values) {
        foreach (var v in values) {
            var place = new Regex(@"(?<!\$)\{" + Regex.Escape(v.Key) + @"\}"); if (!place.IsMatch(s)) continue; string text = Convert.ToString(v.Value);
            if (!Plain.IsMatch(text) || Option.IsMatch(text)) throw new Fehler("Der gelesene Wert „" + v.Key + "“ enthält Zeichen, die in PowerShell eine Bedeutung haben. Im Skript statt {" + v.Key + "} bitte $werte['" + v.Key + "'] verwenden, ohne Anführungszeichen darum.");
            s = place.Replace(s, text.Replace("$", "$$"));
        }
        if (s.IndexOf("$werte", StringComparison.OrdinalIgnoreCase) < 0) return s;
        return "$werte=@{" + string.Join(";", values.Select(v => "'" + v.Key.Replace("'", "''") + "'=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('" + Convert.ToBase64String(Encoding.UTF8.GetBytes(Convert.ToString(v.Value) ?? "")) + "'))")) + "}\n" + s;
    }
    // Eine Bedingung ohne „sekunden“ gilt sofort, mit „sekunden“ wird so lange auf sie gewartet.
    bool Holds(Map c) {
        var w = Stopwatch.StartNew(); long wait = Math.Min(300, PjAgent.I(c, "sekunden", 0)) * 1000L;
        while (true) { Ui.Undisturbed(); if (Now(c)) return true; if (w.ElapsedMilliseconds >= wait) return false; Thread.Sleep(40); }
    }
    bool Now(Map c) {
        if (c.ContainsKey("nicht")) return !Now((Map)c["nicht"]);
        if (c.ContainsKey("fenster")) return Ui.Window(PjAgent.S(c, "fenster", "")) != IntPtr.Zero;
        if (c.ContainsKey("gleich")) return Ui.Lines(PjAgent.S(c, "wert", "")) == Ui.Lines(PjAgent.S(c, "gleich", ""));
        if (c.ContainsKey("enthaelt")) return PjAgent.S(c, "wert", "").IndexOf(PjAgent.S(c, "enthaelt", ""), StringComparison.OrdinalIgnoreCase) >= 0;
        if (c.ContainsKey("element")) return Ui.Exists(Ui.GetForegroundWindow(), c["element"]);
        if (c.ContainsKey("feld")) return Ui.Lines(Ui.Current(Ui.Find(Ui.GetForegroundWindow(), c["feld"], true)) ?? "") == Ui.Lines(PjAgent.S(c, "wert", ""));
        throw new Fehler("Unbekannte Bedingung.");
    }
    void Steps(object[] steps, string path, int from) {
        for (int i = from; i < steps.Length; i++) {
            place = path + (i + 1); if (++done > MaxSteps) throw new Fehler("Mehr als " + MaxSteps + " Schritte ausgeführt."); if (total.ElapsedMilliseconds > limit * 1000L) throw new Fehler("Der Ablauf läuft länger als " + limit + " Sekunden.");
            var raw = (Map)steps[i]; string kind = Kinds.FirstOrDefault(raw.ContainsKey); if (kind == null) throw new Fehler("Unbekannter Schritt."); var w = Stopwatch.StartNew(); Ui.Undisturbed(); string here = place, note;
            if (kind == "wenn") {
                bool yes = Holds((Map)Fill(raw[kind])); Note(here, kind, w, yes ? "ja" : "nein"); Steps(PjAgent.A(raw, yes ? "dann" : "sonst"), here + (yes ? ".dann." : ".sonst."), 0); continue;
            }
            if (kind == "runden") {
                var rounds = PjAgent.A(raw, kind); for (int n = 0; n < rounds.Length; n++) Steps((object[])rounds[n], here + ".runde" + (n + 1) + ".", 0); continue;
            }
            if (kind == "solange") {
                int max = PjAgent.I(raw, "hoechstens", 100), n = 0;
                while (Holds((Map)Fill(raw[kind]))) { if (n++ >= max) { place = here; throw new Fehler("Die Bedingung gilt nach " + max + " Runden immer noch."); } Steps(PjAgent.A(raw, "wiederhole"), here + ".runde" + n + ".", 0); }
                Note(here, kind, w, n + " Runden"); continue;
            }
            var step = (Map)Fill(raw); if (kind == "powershell") step[kind] = Script(PjAgent.S(raw, kind, ""), values); note = One(kind, step); string name = PjAgent.S(raw, "als"); if (name != null) values[name] = note;
            Note(here, kind, w, note);
        }
    }
    void Note(string at, string kind, Stopwatch w, string note) { if (log.Count < MaxLog) log.Add(new Map { { "nr", at }, { "schritt", kind }, { "ms", w.ElapsedMilliseconds }, { "ergebnis", note } }); }
    string One(string kind, Map s) {
        int seconds = Math.Min(300, PjAgent.I(s, "sekunden", 10)); string what = PjAgent.S(s, kind); IntPtr h = Ui.GetForegroundWindow();
        if ((kind == "text" || kind == "tasten") && bound != 0 && Ui.Process(h) != bound) throw new Fehler("Vorn ist jetzt „" + Ui.Title(h) + "“, dorthin wird nicht getippt.");
        switch (kind) {
            case "fenster": h = (IntPtr)Until<object>(seconds, () => { IntPtr x = Ui.Window(what); return x == IntPtr.Zero ? null : (object)x; }, "Kein Fenster „" + what + "“ offen."); Ui.Front(h); bound = Ui.Process(h); return Ui.Title(h);
            case "druecke": Ui.Press(Until(PjAgent.I(s, "sekunden", 3), () => Ui.Find(Ui.GetForegroundWindow(), s[kind], false), "")); return "";
            case "setze": return Ui.Set(Until(PjAgent.I(s, "sekunden", 3), () => Ui.Find(Ui.GetForegroundWindow(), s[kind], true), ""), PjAgent.S(s, "wert", ""));
            case "lies": { string v = Ui.Current(Until(PjAgent.I(s, "sekunden", 3), () => Ui.Find(Ui.GetForegroundWindow(), s[kind], true), "")); if (v == null) throw new Fehler("Dieses Feld lässt sich nicht lesen."); return v; }
            case "pruefe": {
                string want = PjAgent.S(s, "wert", ""); Until(PjAgent.I(s, "sekunden", 2), () => { string v = Ui.Current(Ui.Find(Ui.GetForegroundWindow(), s[kind], true)); if (v != null && Ui.Lines(v) == Ui.Lines(want)) return v; throw new Fehler("Dort steht „" + v + "“ statt „" + want + "“."); }, "Prüfung fehlgeschlagen."); return "stimmt";
            }
            case "text": Ui.Type(what); return "";
            case "tasten": Ui.Keys(what); return "";
            case "klick": { var p = PjAgent.A(s, kind); if (p.Length != 2) throw new Fehler("klick braucht [x, y] in Pixeln der VM."); Ui.Click(Convert.ToInt32(p[0]), Convert.ToInt32(p[1]), PjAgent.S(s, "taste", "left"), PjAgent.I(s, "anzahl", 1)); return ""; }
            case "warte_fenster": return Until(seconds, () => { IntPtr x = Ui.Window(what); return x == IntPtr.Zero ? null : Ui.Title(x); }, "Das Fenster „" + what + "“ kam nicht.");
            case "warte_weg": Until(seconds, () => Ui.Window(what) == IntPtr.Zero ? "" : null, "Das Fenster „" + what + "“ ist noch offen."); return "";
            case "warte_element": Until(seconds, () => Ui.Find(Ui.GetForegroundWindow(), s[kind], false), "Nicht erschienen."); return "";
            case "pause_ms": { int left = Math.Min(10000, PjAgent.I(s, kind, 0)); while (left > 0) { Ui.Undisturbed(); Thread.Sleep(Math.Min(50, left)); left -= 50; } return ""; }
            case "powershell": { var x = new Map(); Shell.Run(what, seconds, x); if (x.ContainsKey("fehlerausgabe")) throw new Fehler(PjAgent.S(x, "fehlerausgabe")); return PjAgent.S(x, "ausgabe", ""); }
            case "eplan": {
                var x = new Map(); Eplan.Run((Map)s[kind], x); string all = new JavaScriptSerializer { MaxJsonLength = 32 << 20 }.Serialize(x); if (PjAgent.I(x, "fehler_anzahl", 0) > 0) throw new Fehler("EPLAN: " + all);
                if (!s.ContainsKey("als")) return all;
                // Mit „als“ zaehlt nur der erste gelesene Wert.
                foreach (Map e in (List<object>)x["ergebnisse"]) if (e.ContainsKey("werte")) return Convert.ToString(((Map)e["werte"]).Values.First());
                throw new Fehler("EPLAN hat keinen Wert geliefert, den „als“ merken kann.");
            }
        }
        throw new Fehler("Unbekannter Schritt.");
    }
    public static void Run(Map m, Map r) {
        var f = new Flow { limit = Math.Max(1, PjAgent.I(m, "gesamt_sekunden", 1800)) }; object known; if (m.TryGetValue("werte", out known) && known is Map) foreach (var v in (Map)known) f.values[v.Key] = v.Value;
        r["schritte"] = f.log; Ui.Watch(); bool ok = false;
        try { f.Steps(PjAgent.A(m, "schritte"), "", Math.Max(1, PjAgent.I(m, "ab_schritt", 1)) - 1); ok = true; }
        catch (Exception e) { r["angehalten_bei"] = f.place; r["grund"] = PjAgent.Reason(e).Trim(); }
        r["fertig"] = ok; r["ausgefuehrt"] = f.done; if (f.values.Count > 0) r["werte"] = f.values;
        r["fenster"] = Ui.Title(Ui.GetForegroundWindow()); r["offen"] = Ui.Windows().Select(Ui.Title).Take(20).ToArray();
        // Der neue Zustand gleich mit, das erspart Claude das Nachsehen.
        if (!ok || PjAgent.B(m, "zustand")) try { Thread.Sleep(80); var now = new Map(); Ui.Read(new Map { { "zeit_ms", 700 }, { "max", 120 } }, now); r["zustand"] = now; } catch (Exception) { }
    }
}

// Fuer die Projektkopie auf dem Mac: Hat sich das Projekt geaendert, und Dateien in gepackten Stuecken.
static class Projekt {
    // Ein Fingerabdruck aus Name, Groesse und Aenderungszeit der Datenbankdateien. Einstellungen zaehlen nicht, EPLAN schreibt sie schon beim Oeffnen.
    public static void State(string project, Map r) {
        string folder = Path.ChangeExtension(project, ".edb"); if (!project.EndsWith(".elk", StringComparison.OrdinalIgnoreCase) || !Directory.Exists(folder)) throw new Fehler("Kein EPLAN-Projekt: " + project);
        var b = new StringBuilder(); DateTime last = DateTime.MinValue; int count = 0;
        foreach (string p in Directory.GetFiles(folder, "*.eo?").OrderBy(x => x, StringComparer.OrdinalIgnoreCase)) {
            string n = Path.GetFileName(p); if (n.StartsWith("Setting.", StringComparison.OrdinalIgnoreCase)) continue;
            // Solange EPLAN eine Datei offen haelt, stimmt die Zeit im Verzeichnis nicht immer. Einmal oeffnen liefert die echte.
            using (var f = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) b.Append(n).Append('|').Append(f.Length).Append('|');
            var t = File.GetLastWriteTimeUtc(p); if (t > last) last = t; b.Append(t.Ticks).Append('\n'); count++;
        }
        if (count == 0) throw new Fehler("Zu diesem Projekt gibt es keine Datenbankdateien.");
        using (var h = System.Security.Cryptography.SHA256.Create()) r["stand"] = Convert.ToBase64String(h.ComputeHash(Encoding.UTF8.GetBytes(b.ToString())));
        r["geaendert"] = last.ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss");
    }
    public static void Piece(string path, Map m, Map r) {
        using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite)) {
            f.Position = Math.Max(0, PjAgent.I(m, "ab", 0)); var b = new byte[8 << 20]; int n = 0, k; while (n < b.Length && (k = f.Read(b, n, b.Length - n)) > 0) n += k;
            using (var o = new MemoryStream()) { using (var z = new GZipStream(o, CompressionMode.Compress, true)) z.Write(b, 0, n); r["daten"] = Convert.ToBase64String(o.ToArray()); }
            r["laenge"] = n; r["groesse"] = f.Length;
        }
    }
}

// Fernsteuerung von EPLAN (EPLAN Remoting) mit den Dateien, die EPLAN selbst mitbringt. Startet und beendet EPLAN nie.
static class Eplan {
    [DllImport("iphlpapi.dll")] static extern uint GetExtendedTcpTable(IntPtr t, ref int size, bool order, int family, int kind, uint reserved);
    static object client; static Type context; static MethodInfo execute; static int process; static readonly object busy = new object(); static Thread hung; static int hungIn; static bool resolving; static string bin = "";
    static readonly string[] Noise = { "_cmdline", "uxdetailsex", "databaseid" };
    static readonly string[] ProjectKeys = { "PROJECTNAME", "ProjectLink" };
    const string Unread = "?ungelesen?";

    static List<IPEndPoint> Listening(int pid) {
        int size = 0; GetExtendedTcpTable(IntPtr.Zero, ref size, true, 2, 3, 0); IntPtr b = Marshal.AllocHGlobal(size); var l = new List<IPEndPoint>();
        try {
            if (GetExtendedTcpTable(b, ref size, true, 2, 3, 0) != 0) return l; int n = Marshal.ReadInt32(b);
            for (int i = 0; i < n; i++) { IntPtr e = IntPtr.Add(b, 4 + 24 * i); if (Marshal.ReadInt32(e, 20) != pid) continue; int p = Marshal.ReadInt32(e, 8); l.Add(new IPEndPoint((uint)Marshal.ReadInt32(e, 4), (p & 0xFF) << 8 | p >> 8 & 0xFF)); }
        } finally { Marshal.FreeHGlobal(b); }
        return l;
    }
    static Assembly Resolve(object s, ResolveEventArgs a) {
        string n = new AssemblyName(a.Name).Name + ".dll";
        foreach (string d in new[] { bin, Path.GetFullPath(Path.Combine(bin, @"..\..\..\Common\IdentityClient")) }) if (File.Exists(Path.Combine(d, n))) return Assembly.LoadFrom(Path.Combine(d, n));
        return null;
    }
    static T Limited<T>(int ms, Func<T> f, string fault) {
        T x = default(T); Exception e = null; var t = new Thread(() => { try { x = f(); } catch (Exception y) { e = y; } }); t.IsBackground = true; t.Start();
        if (!t.Join(ms)) { client = null; hung = t; hungIn = process; throw new Fehler(fault); }
        if (e != null) throw e; return x;
    }
    static void Connect() {
        var l = Process.GetProcessesByName("EPLAN"); if (l.Length == 0) { client = null; throw new Fehler("EPLAN läuft nicht."); }
        if (l.Length > 1) throw new Fehler("EPLAN ist mehrfach offen. Bitte nur eines offen lassen.");
        if (client != null && process == l[0].Id) return;
        // Ein Befehl nach Zeitablauf laeuft in EPLAN weiter. Bis er fertig ist, kommt kein neuer dazu.
        if (hung != null && hung.IsAlive && hungIn == l[0].Id) throw new Fehler("EPLAN arbeitet noch am vorigen Befehl oder wartet in einem Dialog. Bitte in EPLAN nachsehen.");
        hung = null; client = null; process = l[0].Id; bin = Path.GetDirectoryName(l[0].MainModule.FileName);
        if (!resolving) { AppDomain.CurrentDomain.AssemblyResolve += Resolve; resolving = true; Environment.SetEnvironmentVariable("PATH", bin + ";" + Environment.GetEnvironmentVariable("PATH")); }
        if (!File.Exists(Path.Combine(bin, "Eplan.EplApi.RemoteClientu.dll"))) throw new Fehler("Diese EPLAN-Fassung bringt keine Fernsteuerung mit.");
        context = Assembly.LoadFrom(Path.Combine(bin, "Eplan.EplApi.Remotingu.dll")).GetType("Eplan.EplApi.Remoting.CallingContext", true);
        var type = Assembly.LoadFrom(Path.Combine(bin, "Eplan.EplApi.RemoteClientu.dll")).GetType("Eplan.EplApi.RemoteClient.EplanRemoteClient", true);
        execute = type.GetMethod("ExecuteAction", new[] { typeof(string), context.MakeByRefType() });
        string last = "EPLAN hat keinen Anschluss offen (mit /NoRemoting gestartet?).";
        foreach (var p in Listening(process)) try {
            object c = Activator.CreateInstance(type); type.GetProperty("SynchronousMode").SetValue(c, true, null);
            Limited(20000, () => { type.GetMethod("Connect", new[] { typeof(string), typeof(string), typeof(TimeSpan) }).Invoke(c, new object[] { p.Address.ToString(), p.Port.ToString(), TimeSpan.FromSeconds(15) }); return 0; }, "EPLAN antwortet nicht.");
            if ((bool)type.GetProperty("Connected").GetValue(c, null)) { client = c; return; }
        } catch (Exception e) { last = PjAgent.Reason(e); }
        throw new Fehler("Keine Verbindung zu EPLAN: " + last);
    }
    static Dictionary<string, object> Call(string action, Map args, int seconds, out bool ok, out string message) {
        object c = Activator.CreateInstance(context); var set = context.GetMethod("Set");
        foreach (var a in args) set.Invoke(c, new object[] { a.Key, Convert.ToString(a.Value, System.Globalization.CultureInfo.InvariantCulture) });
        var p = new object[] { action, c }; object me = client;
        ok = Limited(seconds * 1000, () => (bool)execute.Invoke(me, p), "EPLAN antwortet seit " + seconds + " Sekunden nicht. Entweder rechnet es noch, oder dort wartet ein Dialog (zum Beispiel „Projektauswahl“ bei mehreren offenen Projekten). Mit vm_fenster_lesen nachsehen.");
        message = (string)context.GetProperty("Message").GetValue(p[1], null) ?? ""; ok = ok && (bool)context.GetProperty("Succeed").GetValue(p[1], null);
        var r = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase); foreach (DictionaryEntry e in (IDictionary)context.GetProperty("Parameters").GetValue(p[1], null)) r[(string)e.Key] = e.Value; return r;
    }
    // EPLAN merkt sich Angaben aus frueheren Befehlen und gibt mitgeschickte unveraendert zurueck. Deshalb zweimal: Der erste Aufruf
    // hinterlegt einen Platzhalter, der zweite holt den Wert. Kommt der Platzhalter zurueck, wurde nichts gelesen.
    static Dictionary<string, object> Fetch(string action, Map args, int seconds, out bool ok, out string message) {
        var a = new Map(args); a["PropertyValue"] = Unread; Call(action, a, seconds, out ok, out message); if (!ok) return null;
        a.Remove("PropertyValue"); return Call(action, a, seconds, out ok, out message);
    }
    // 10009: voller Pfad des gewaehlten Projekts.
    static string Project() {
        bool ok; string msg; var r = Fetch("XEsGetProjectPropertyAction", new Map { { "PropertyId", "10009" }, { "PropertyIndex", "0" } }, 20, out ok, out msg);
        object v; string s = ok && r.TryGetValue("PropertyValue", out v) ? Convert.ToString(v) : ""; return s == Unread ? "" : s;
    }
    public static void Run(Map m, Map r) {
        if (!Monitor.TryEnter(busy, 3000)) throw new Fehler("EPLAN arbeitet noch an einem anderen Befehl.");
        try {
            Connect(); int limit = Math.Max(1, Math.Min(1800, PjAgent.I(m, "zeitlimit", 60))); string project = PjAgent.S(m, "projekt"); bool more = PjAgent.B(m, "weiter_bei_fehler"); var list = PjAgent.A(m, "befehle"); var results = new List<object>(); int bad = 0, done = 0, at = 0;
            foreach (object o in list) {
                at++; var s = (Map)o; string action = PjAgent.S(s, "aktion", "").Trim(), fault = null; if (action == "") throw new Fehler("Befehl " + at + ": aktion fehlt.");
                var args = s.ContainsKey("parameter") && s["parameter"] is Map ? new Map((Map)s["parameter"]) : new Map(); bool reads = action.StartsWith("XEsGet", StringComparison.OrdinalIgnoreCase);
                bool opens = action.Equals("edit", StringComparison.OrdinalIgnoreCase) || action.Equals("ProjectOpen", StringComparison.OrdinalIgnoreCase); var w = Stopwatch.StartNew(); Dictionary<string, object> back = null; bool ok = false;
                string file = PjAgent.S(s, "erwarte_datei"); DateTime before = file != null && File.Exists(file) ? File.GetLastWriteTimeUtc(file) : DateTime.MinValue;
                try {
                    string named = args.Where(e => ProjectKeys.Contains(e.Key, StringComparer.OrdinalIgnoreCase)).Select(e => Convert.ToString(e.Value)).FirstOrDefault();
                    if (project != null && named != null && !string.Equals(named, project, StringComparison.OrdinalIgnoreCase)) throw new Fehler("Der Befehl nennt „" + named + "“, erlaubt ist nur „" + project + "“. Nichts ausgeführt.");
                    // Nennt der Befehl das Projekt selbst, braucht es in EPLAN nicht gewaehlt zu sein.
                    if (project != null && named == null && !opens) { string now = Project(); if (!string.Equals(now, project, StringComparison.OrdinalIgnoreCase)) throw new Fehler("In EPLAN ist " + (now == "" ? "kein Projekt" : "„" + now + "“") + " gewählt, nicht „" + project + "“. Bitte dort wählen oder den Befehl mit PROJECTNAME geben. Nichts ausgeführt."); }
                    back = reads ? Fetch(action, args, limit, out ok, out fault) : Call(action, args, limit, out ok, out fault); if (!ok && fault == "") fault = "EPLAN meldet einen Fehler. Näheres in EPLAN unter „Systemmeldungen“.";
                    object v; if (ok && reads && (!back.TryGetValue("PropertyValue", out v) || Convert.ToString(v) == Unread)) { ok = false; fault = "EPLAN hat keinen Wert geliefert."; }
                    if (ok && file != null && (!File.Exists(file) || File.GetLastWriteTimeUtc(file) == before)) { ok = false; fault = "Die Datei " + file + " ist nicht entstanden oder nicht neu geschrieben worden."; }
                } catch (Exception e) { ok = false; fault = PjAgent.Reason(e); }
                if (ok) done++; else bad++;
                var wanted = PjAgent.A(s, "ausgabe").Select(Convert.ToString).ToList(); if (wanted.Count == 0 && reads) wanted.Add("PropertyValue");
                var show = new Map(); if (back != null) foreach (var e in back) if (wanted.Count > 0 ? wanted.Contains(e.Key, StringComparer.OrdinalIgnoreCase) : list.Length == 1 && !Noise.Contains(e.Key.ToLowerInvariant()) && !args.Keys.Contains(e.Key, StringComparer.OrdinalIgnoreCase)) show[e.Key] = Convert.ToString(e.Value);
                if (!ok || show.Count > 0 || list.Length <= 20) { var x = new Map { { "nr", at }, { "aktion", action }, { "ok", ok }, { "ms", w.ElapsedMilliseconds } }; if (!ok) x["fehler"] = fault; if (show.Count > 0) x["werte"] = show; results.Add(x); }
                if (!ok && (!more || client == null)) break;
            }
            r["ausgefuehrt"] = done; r["fehler_anzahl"] = bad; r["offen_geblieben"] = list.Length - at; r["ergebnisse"] = results; if (project != null) r["projekt"] = project;
        } finally { Monitor.Exit(busy); }
    }
}
