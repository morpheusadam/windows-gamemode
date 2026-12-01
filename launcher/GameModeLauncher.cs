// GameMode.exe - taskbar / dock launcher for Game Mode.
//   GameMode.exe [menu|toggle|on|off|status|next|prev|movie|movie-on|movie-off]   (no argument = menu at the mouse)
// - Right-click on the pinned taskbar icon shows "Turn ON" / "Turn OFF" (jump list).
// - Runs src\GameMode.ps1 hidden and shows a small on-screen card with the result.
// Build: launcher\build.ps1 (uses the .NET Framework csc that ships with Windows).
using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("Game Mode")]
[assembly: System.Reflection.AssemblyProduct("Game Mode")]
[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]

static class Program
{
    static readonly string Dir = AppDomain.CurrentDomain.BaseDirectory;

    [STAThread]
    static int Main(string[] args)
    {
        string mode = args.Length > 0 ? args[0].Trim().ToLowerInvariant() : "menu";
        try { JumpList.Update(Application.ExecutablePath, Path.Combine(Dir, "assets", "gamemode.ico")); } catch { }

        if (mode == "jumplist") return 0;
        if (mode == "rotate") { RunScript("Rotate-LiveWallpaper.ps1", ""); return 0; }   // hourly task
        if (mode == "next" || mode == "prev") { Wallpaper(mode); return 0; }

        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        if (mode == "menu")
        {
            mode = QuickMenu.Show();          // ON / OFF menu at the mouse, works from dock, desktop, taskbar
            if (mode == null) return 0;
            if (mode == "next" || mode == "prev") { Wallpaper(mode); return 0; }
        }
        if (mode == "movie" || mode == "movie-on" || mode == "movie-off")
        {
            Application.Run(new Card(mode == "movie-on" ? "On" : mode == "movie-off" ? "Off" : "Toggle", true));
            return 0;
        }
        string action = mode == "on" ? "On" : mode == "off" ? "Off" : mode == "status" ? "Status" : "Toggle";
        var card = new Card(action);
        Application.Run(card);
        return 0;
    }

    // live wallpapers are played by Lively Wallpaper; the script picks new ones or goes back in history
    static void Wallpaper(string dir)
    {
        try { RunScript("Rotate-LiveWallpaper.ps1", dir == "prev" ? "-Previous" : ""); } catch { }
    }

    public static string RunScript(string script, string arguments)
    {
        var psi = new ProcessStartInfo("powershell.exe",
            "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" +
            Path.Combine(Dir, "src", script) + "\" " + arguments)
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardOutput = true, RedirectStandardError = true,
            WorkingDirectory = Dir
        };
        using (var p = Process.Start(psi))
        {
            string err = null;
            var t = new Thread(() => { err = p.StandardError.ReadToEnd(); }) { IsBackground = true };
            t.Start();
            string output = p.StandardOutput.ReadToEnd();
            p.WaitForExit();
            return output;
        }
    }
}

// ---------------------------------------------------------------- quick ON / OFF menu
static class QuickMenu
{
    public static string Show()
    {
        bool on = File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GameMode", "state.json"));
        string choice = null;
        var host = new Form { ShowInTaskbar = false, FormBorderStyle = FormBorderStyle.None, Size = new Size(1, 1), StartPosition = FormStartPosition.Manual, Location = new Point(-2000, -2000), TopMost = true };
        var menu = new ContextMenuStrip { Renderer = new DarkRenderer(), ShowImageMargin = false, Font = new Font("Segoe UI", 10.5f), Padding = new Padding(4) };
        var head = new ToolStripLabel(on ? "●  Game Mode is ON" : "○  Game Mode is OFF") { ForeColor = on ? Color.FromArgb(74, 222, 128) : Color.FromArgb(160, 166, 190), Font = new Font("Segoe UI Semibold", 10.5f), Padding = new Padding(6, 6, 6, 4) };
        menu.Items.Add(head);
        menu.Items.Add(new ToolStripSeparator());
        var bOn = new ToolStripMenuItem("▶   Turn ON") { Enabled = !on, Padding = new Padding(6, 4, 6, 4) };
        var bOff = new ToolStripMenuItem("■   Turn OFF") { Enabled = on, Padding = new Padding(6, 4, 6, 4) };
        bOn.Click += (s, e) => choice = "on";
        bOff.Click += (s, e) => choice = "off";
        menu.Items.Add(bOn); menu.Items.Add(bOff);
        menu.Items.Add(new ToolStripSeparator());
        bool movieOn = File.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GameMode", "movie-state.json"));
        var bMovie = new ToolStripMenuItem(movieOn ? "■   Movie Mode OFF" : "▣   Movie Mode ON  (one monitor only)") { Padding = new Padding(6, 4, 6, 4) };
        bMovie.Click += (s, e) => choice = movieOn ? "movie-off" : "movie-on";
        menu.Items.Add(bMovie);
        menu.Items.Add(new ToolStripSeparator());
        // live wallpapers only run while Game Mode is off (Seelen is closed during games)
        var bNext = new ToolStripMenuItem("⏭   Next wallpaper") { Enabled = !on, Padding = new Padding(6, 4, 6, 4) };
        var bPrev = new ToolStripMenuItem("⏮   Previous wallpaper") { Enabled = !on, Padding = new Padding(6, 4, 6, 4) };
        bNext.Click += (s, e) => choice = "next";
        bPrev.Click += (s, e) => choice = "prev";
        menu.Items.Add(bNext); menu.Items.Add(bPrev);
        menu.Closed += (s, e) => host.BeginInvoke((Action)(() => host.Close()));
        host.Shown += (s, e) => { host.Activate(); menu.Show(Cursor.Position); };
        Application.Run(host);
        return choice;
    }

    sealed class DarkRenderer : ToolStripProfessionalRenderer
    {
        static readonly Color Bg = Color.FromArgb(24, 24, 36), Hover = Color.FromArgb(55, 48, 107), Line = Color.FromArgb(60, 60, 80);
        protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e) { using (var b = new SolidBrush(Bg)) e.Graphics.FillRectangle(b, e.AffectedBounds); }
        protected override void OnRenderToolStripBorder(ToolStripRenderEventArgs e) { using (var p = new Pen(Line)) e.Graphics.DrawRectangle(p, 0, 0, e.AffectedBounds.Width - 1, e.AffectedBounds.Height - 1); }
        protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
        {
            var r = new Rectangle(2, 0, e.Item.Width - 4, e.Item.Height);
            using (var b = new SolidBrush(e.Item.Selected && e.Item.Enabled ? Hover : Bg)) e.Graphics.FillRectangle(b, r);
        }
        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
        {
            if (e.Item is ToolStripMenuItem) e.TextColor = e.Item.Enabled ? Color.White : Color.FromArgb(95, 98, 120);
            base.OnRenderItemText(e);
        }
        protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e) { using (var p = new Pen(Line)) e.Graphics.DrawLine(p, 4, e.Item.Height / 2, e.Item.Width - 4, e.Item.Height / 2); }
    }
}

// ---------------------------------------------------------------- on-screen card
sealed class Card : Form
{
    readonly string action;
    string title = "Game Mode", line = "";
    Color accent = Color.FromArgb(124, 58, 237);
    readonly Image icon;
    double opacityTarget = 0.97;
    System.Windows.Forms.Timer closeTimer;

    readonly bool movie;

    public Card(string action, bool movie = false)
    {
        this.action = action;
        this.movie = movie;
        if (movie) title = "Movie Mode";
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false; TopMost = true; StartPosition = FormStartPosition.Manual;
        BackColor = Color.FromArgb(17, 17, 27);
        Size = new Size(380, 96);
        DoubleBuffered = true; Opacity = 0;
        var wa = Screen.PrimaryScreen.WorkingArea;
        Location = new Point(wa.Right - Width - 24, wa.Bottom - Height - 24);
        try { icon = new Icon(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "assets", "gamemode.ico"), 64, 64).ToBitmap(); } catch { }
        line = movie ? "Switching monitors…" :
               action == "On" ? "Turning on…  closing background apps" :
               action == "Off" ? "Turning off…  restoring your apps" :
               action == "Status" ? "Checking…" : "Switching…";
        Region = Region.FromHrgn(CreateRoundRectRgn(0, 0, Width + 1, Height + 1, 22, 22));
        Click += (s, e) => Close();
    }

    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams
    {
        get { var cp = base.CreateParams; cp.ExStyle |= 0x00000080 | 0x08000000; return cp; } // TOOLWINDOW | NOACTIVATE
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        var fade = new System.Windows.Forms.Timer { Interval = 15 };
        fade.Tick += (s, a) => { Opacity = Math.Min(opacityTarget, Opacity + 0.08); if (Opacity >= opacityTarget) fade.Stop(); };
        fade.Start();
        var worker = new Thread(Work) { IsBackground = true };
        worker.Start();
    }

    void Work()
    {
        string json = "";
        try { json = Program.RunScript(movie ? "MovieMode.ps1" : "GameMode.ps1", "-Action " + action); } catch (Exception ex) { json = "{\"ok\":false,\"message\":\"" + ex.Message + "\"}"; }
        string last = "";
        foreach (var l in json.Split('\n')) if (l.Trim().StartsWith("{")) last = l.Trim();

        string state = Field(last, "state"), msg = Field(last, "message");
        bool ok = !Regex.IsMatch(last, "\"ok\"\\s*:\\s*false");
        int before = Num(last, "ramBeforeMB"), after = Num(last, "ramAfterMB");
        int closed = Regex.Matches(Regex.Match(last, "\"closed\"\\s*:\\s*\\[(.*?)\\]").Groups[1].Value, "\"").Count / 2;

        if (state == "busy") { title = movie ? "Movie Mode" : "Game Mode"; line = "Already switching, please wait…"; accent = Color.FromArgb(245, 158, 11); }
        else if (movie)
        {
            if (state == "on") { title = "Movie Mode  ON"; accent = Color.FromArgb(34, 197, 94); line = ok ? "Only the chosen monitor is on" : "chosen monitor on, one screen needs a check"; }
            else if (state == "off") { title = "Movie Mode  OFF"; accent = Color.FromArgb(99, 102, 241); line = ok ? "All monitors restored" : "Restored, one screen needs a check"; }
            else { title = "Movie Mode  error"; accent = Color.FromArgb(244, 63, 94); line = msg.Length > 0 ? msg : "Something went wrong (see log)"; }
            ok = true;
        }
        else if (state == "on")
        {
            title = "Game Mode  ON"; accent = Color.FromArgb(34, 197, 94);
            line = msg == "already on" ? "Already on" :
                   string.Format("Freed {0:0.0} GB RAM  ·  closed {1} apps", Math.Max(0, before - after) / 1024.0, closed);
        }
        else if (state == "off")
        {
            title = "Game Mode  OFF"; accent = Color.FromArgb(99, 102, 241);
            line = msg == "already off" ? "Already off" : "Apps, dock and live wallpaper restored";
        }
        else { title = "Game Mode  error"; accent = Color.FromArgb(244, 63, 94); line = msg.Length > 0 ? msg : "Something went wrong (see log)"; }
        if (!ok && state != "busy" && state != "error") line += "  (admin part failed)";

        BeginInvoke((Action)(() =>
        {
            Invalidate();
            closeTimer = new System.Windows.Forms.Timer { Interval = 3800 };
            closeTimer.Tick += (s, e) => { closeTimer.Stop(); FadeOut(); };
            closeTimer.Start();
        }));
    }

    void FadeOut()
    {
        var t = new System.Windows.Forms.Timer { Interval = 15 };
        t.Tick += (s, e) => { Opacity -= 0.07; if (Opacity <= 0.02) { t.Stop(); Close(); } };
        t.Start();
    }

    static string Field(string j, string k) { var m = Regex.Match(j, "\"" + k + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""); return m.Success ? Regex.Unescape(m.Groups[1].Value) : ""; }
    static int Num(string j, string k) { var m = Regex.Match(j, "\"" + k + "\"\\s*:\\s*(\\d+)"); return m.Success ? int.Parse(m.Groups[1].Value) : 0; }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
        using (var b = new SolidBrush(accent)) g.FillRectangle(b, 0, 0, 6, Height);
        if (icon != null) g.DrawImage(icon, 22, 16, 64, 64);
        using (var f1 = new Font("Segoe UI Semibold", 14f))
        using (var f2 = new Font("Segoe UI", 10f))
        using (var w = new SolidBrush(Color.White))
        using (var gr = new SolidBrush(Color.FromArgb(190, 196, 214)))
        {
            g.DrawString(title, f1, w, 100, 18);
            g.DrawString(line, f2, gr, new RectangleF(101, 52, Width - 115, 40));
        }
    }

    [DllImport("gdi32.dll")] static extern IntPtr CreateRoundRectRgn(int l, int t, int r, int b, int w, int h);
}

// ---------------------------------------------------------------- jump list (right-click menu)
static class JumpList
{
    public static void Update(string exe, string ico)
    {
        var list = (ICustomDestinationList)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("77f10cf0-3db5-4966-b520-b7c54fd35ed6")));
        uint slots; object removed; Guid iidArray = typeof(IObjectArray).GUID;
        list.BeginList(out slots, ref iidArray, out removed);
        var tasks = (IObjectCollection)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("2d3468c1-36a7-43b6-ac24-d3f02fd9607a")));
        tasks.AddObject(Link(exe, "on", "Turn Game Mode ON", "Close background apps and boost performance", ico));
        tasks.AddObject(Link(exe, "off", "Turn Game Mode OFF", "Restore apps, dock and live wallpaper", ico));
        tasks.AddObject(Link(exe, "movie", "Movie Mode ON / OFF", "Only the chosen monitor stays on", ico));
        tasks.AddObject(Link(exe, "next", "Next wallpaper", "Show the next live wallpaper", ico));
        tasks.AddObject(Link(exe, "prev", "Previous wallpaper", "Show the previous live wallpaper", ico));
        list.AddUserTasks((IObjectArray)tasks);
        list.CommitList();
    }

    static IShellLinkW Link(string exe, string args, string title, string tip, string ico)
    {
        var link = (IShellLinkW)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("00021401-0000-0000-C000-000000000046")));
        link.SetPath(exe);
        link.SetArguments(args);
        link.SetDescription(tip);
        link.SetWorkingDirectory(Path.GetDirectoryName(exe));
        if (File.Exists(ico)) link.SetIconLocation(ico, 0);
        var store = (IPropertyStore)link;
        var key = new PROPERTYKEY { fmtid = new Guid("F29F85E0-4FF9-1068-AB91-08002B27B3D9"), pid = 2 };
        var pv = new PROPVARIANT { vt = 31, p = Marshal.StringToCoTaskMemUni(title) };
        store.SetValue(ref key, ref pv);
        store.Commit();
        Marshal.FreeCoTaskMem(pv.p);
        return link;
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PROPERTYKEY { public Guid fmtid; public uint pid; }
    [StructLayout(LayoutKind.Sequential)] struct PROPVARIANT { public ushort vt; public ushort r1, r2, r3; public IntPtr p; public IntPtr p2; }

    [ComImport, Guid("6332debf-87b5-4670-90c0-5e57b408a49e"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ICustomDestinationList
    {
        void SetAppID([MarshalAs(UnmanagedType.LPWStr)] string id);
        void BeginList(out uint minSlots, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out object removed);
        void AppendCategory([MarshalAs(UnmanagedType.LPWStr)] string category, IObjectArray items);
        void AppendKnownCategory(int category);
        void AddUserTasks(IObjectArray tasks);
        void CommitList();
        void GetRemovedDestinations(ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out object removed);
        void DeleteList([MarshalAs(UnmanagedType.LPWStr)] string id);
        void AbortList();
    }

    [ComImport, Guid("92CA9DCD-5622-4BBA-A805-5E9F541BD8C9"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IObjectArray
    {
        void GetCount(out uint n);
        void GetAt(uint i, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out object o);
    }

    [ComImport, Guid("5632b1a4-e38a-400a-928a-d4cd63230295"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IObjectCollection
    {
        void GetCount(out uint n);
        void GetAt(uint i, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out object o);
        void AddObject([MarshalAs(UnmanagedType.Interface)] object o);
        void AddFromArray(IObjectArray a);
        void RemoveObjectAt(uint i);
        void Clear();
    }

    [ComImport, Guid("000214F9-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellLinkW
    {
        void GetPath(IntPtr a, int b, IntPtr c, uint d);
        void GetIDList(out IntPtr p);
        void SetIDList(IntPtr p);
        void GetDescription(IntPtr a, int b);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string s);
        void GetWorkingDirectory(IntPtr a, int b);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string s);
        void GetArguments(IntPtr a, int b);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string s);
        void GetHotkey(out short h);
        void SetHotkey(short h);
        void GetShowCmd(out int c);
        void SetShowCmd(int c);
        void GetIconLocation(IntPtr a, int b, out int i);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string s, int i);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string s, uint r);
        void Resolve(IntPtr hwnd, uint flags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string s);
    }

    [ComImport, Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore
    {
        void GetCount(out uint n);
        void GetAt(uint i, out PROPERTYKEY k);
        void GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
        void SetValue(ref PROPERTYKEY k, ref PROPVARIANT v);
        void Commit();
    }
}
