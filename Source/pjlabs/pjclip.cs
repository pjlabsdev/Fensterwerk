// PJ: Zwischenablage Windows <-> Mac (nur Text) ueber http://localhost:9843/.pj-clip
using System; using System.IO; using System.Net; using System.Runtime.InteropServices; using System.Text; using System.Threading; using System.Windows.Forms;
class PjClip : Form {
    const string URL = "http://localhost:9843/.pj-clip"; string last = "";
    [DllImport("user32.dll")] static extern bool AddClipboardFormatListener(IntPtr h);
    [STAThread] static void Main() { bool first; using (new Mutex(true, "PJClip", out first)) { if (!first) return; ServicePointManager.DefaultConnectionLimit = 8; ServicePointManager.Expect100Continue = false; Application.Run(new PjClip()); } }
    PjClip() { ShowInTaskbar = false; FormBorderStyle = FormBorderStyle.None; WindowState = FormWindowState.Minimized; }
    protected override void SetVisibleCore(bool v) { if (!IsHandleCreated) { CreateHandle(); AddClipboardFormatListener(Handle); var t = new Thread(Poll); t.IsBackground = true; t.Start(); } base.SetVisibleCore(false); }
    static HttpWebRequest Req(string u, string m, int ms) { var r = (HttpWebRequest)WebRequest.Create(u); r.Proxy = null; r.Method = m; r.Timeout = ms; r.ReadWriteTimeout = ms; r.KeepAlive = false; r.Headers["X-PJ-Clip"] = "1"; return r; }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x031D) try {
            var d = Clipboard.GetDataObject();
            if (d != null && !d.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing") && d.GetDataPresent(DataFormats.UnicodeText)) {
                var s = (string)d.GetData(DataFormats.UnicodeText);
                if (!string.IsNullOrEmpty(s) && s != last && s.Length < 500000) { last = s; ThreadPool.QueueUserWorkItem(_ => Send(s)); }
            }
        } catch { }
        base.WndProc(ref m);
    }
    static void Send(string s) { try { var b = Encoding.UTF8.GetBytes(s.Replace("\r\n", "\n")); var r = Req(URL, "PUT", 10000); r.ContentLength = b.Length; using (var o = r.GetRequestStream()) o.Write(b, 0, b.Length); r.GetResponse().Close(); } catch { } }
    void Poll() {
        string v = "-1";
        while (true) try {
            using (var a = (HttpWebResponse)Req(URL + "?v=" + v, "GET", 40000).GetResponse()) {
                var n = a.Headers["X-V"];
                if (a.StatusCode == HttpStatusCode.OK) using (var q = new StreamReader(a.GetResponseStream(), Encoding.UTF8)) {
                    var s = q.ReadToEnd().Replace("\r\n", "\n").Replace("\n", "\r\n");
                    Invoke((Action)(() => { last = s; try { Clipboard.SetDataObject(s, true, 10, 50); } catch { } }));
                }
                v = n ?? "-1";
            }
        } catch { v = "-1"; Thread.Sleep(3000); }
    }
}
