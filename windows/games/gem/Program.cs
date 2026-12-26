using System.Reflection;
using static GemKit.SteamGames;

namespace GemKit;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        ApplicationConfiguration.Initialize();
        try { Application.Run(new MainWindow()); }
        catch (Exception e) { MessageBox.Show(e.Message, "GEM Kit", MessageBoxButtons.OK, MessageBoxIcon.Error); }
    }
}

internal sealed class MainWindow : Form
{
    internal static readonly Color Teal = Color.FromArgb(0, 103, 91);
    internal static readonly Color Ink = Color.FromArgb(27, 46, 51);
    internal static readonly Color Muted = Color.FromArgb(79, 99, 104);
    private readonly GamePanel assault;
    private readonly GamePanel gates;

    internal MainWindow()
    {
        SuspendLayout();
        Text = "GEM Kit";
        Font = new Font("Microsoft YaHei UI", 10);
        BackColor = Color.FromArgb(240, 244, 244);
        ForeColor = Ink;
        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(680, 570);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        ShowIcon = false;
        StartPosition = FormStartPosition.CenterScreen;

        Controls.Add(Caption("GEM Kit", 24, 14, 132, 44, 21, Ink, true));
        Controls.Add(Caption("单人游戏工具", 174, 23, 200, 34, 10, Muted));
        Controls.Add(ActionButton("重新检测", 551, 20, 105, () => Scan()));
        assault = new GamePanel(80, "突击小队 2", "AS64  1.2.32", "应用补丁", "启动单人副本");
        gates = new GamePanel(308, "地狱之门：东线", "UI4K  2.0", "启用高分屏", "通过 Steam 启动");
        Controls.AddRange([assault, gates]);
        assault.Apply.Click += (_, _) => Run(() => new AssaultSquad(assault.Folder!).Apply());
        assault.Restore.Click += (_, _) => Run(() => new AssaultSquad(assault.Folder!).Restore());
        assault.Play.Click += (_, _) => Run(() => new AssaultSquad(assault.Folder!).Play());
        gates.Apply.Click += (_, _) => Run(() => new GatesOfHell(gates.Folder!).Apply());
        gates.Restore.Click += (_, _) => Run(() => new GatesOfHell(gates.Folder!).Restore());
        gates.Play.Click += (_, _) => Run(() => new GatesOfHell(gates.Folder!).Play());
        assault.SelectPath.Click += (_, _) => Choose(assault, AssaultExe);
        gates.SelectPath.Click += (_, _) => Choose(gates, GatesExe);
        Controls.Add(Caption("联机前请使用原版 AS64，并还原地狱之门的高分屏组件。", 24, 526, 495, 32, 9, Muted));
        var licence = new LinkLabel
        {
            Text = "组件与许可", LinkColor = Teal, LinkBehavior = LinkBehavior.HoverUnderline,
            Bounds = new Rectangle(536, 526, 120, 32), TextAlign = ContentAlignment.MiddleRight
        };
        licence.LinkClicked += (_, _) => ShowLicense();
        Controls.Add(licence);
        ResumeLayout(false);
        Scan();
        Activated += (_, _) => UpdateStates();
    }

    private void ShowLicense()
    {
        using var reader = new StreamReader(Assembly.GetExecutingAssembly().GetManifestResourceStream("license")!);
        MessageBox.Show(this, "Gates of Hell 4K UI Fix 2.0\n" + GatesOfHell.Project + "\n\n" + reader.ReadToEnd(),
            "第三方组件许可", MessageBoxButtons.OK);
    }

    private void Scan()
    {
        assault.Folder = Find(244450) ?? assault.Folder;
        gates.Folder = Find(400750) ?? gates.Folder;
        UpdateStates();
    }

    private void Choose(GamePanel panel, string file)
    {
        using var dialog = new FolderBrowserDialog
        {
            Description = "选择游戏安装根目录", UseDescriptionForTitle = true,
            InitialDirectory = panel.Folder ?? "", ShowNewFolderButton = false
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        if (!File.Exists(Path.Combine(dialog.SelectedPath, file)))
        {
            MessageBox.Show(this, $"没有找到 {file}，请检查游戏目录。", Text);
            return;
        }
        panel.Folder = dialog.SelectedPath;
        UpdateStates();
    }

    private void Run(Action action)
    {
        try { action(); }
        catch (Exception e) { MessageBox.Show(this, e.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        UpdateStates();
    }

    private void UpdateStates()
    {
        assault.Inspect(path =>
        {
            var game = new AssaultSquad(path);
            var installed = game.CopyState;
            var original = game.SourceState;
            if (installed == FileState.Unknown)
                assault.ShowState("副本冲突", "as64_sp.exe 与工具生成的版本不符，已保留。");
            else if (original != FileState.Verified)
                assault.ShowState(original == FileState.Missing ? "缺少 AS64" : "版本不匹配",
                    "请先安装受支持的 AS64 版本。原版更新后仍可移除已验证的旧副本。",
                    restore: installed == FileState.Verified);
            else if (installed == FileState.Verified)
                assault.ShowState("已应用", "Classic 和 Enhanced 共用单人副本。还原只移除副本，保留游戏进度。", restore: true, play: true);
            else
                assault.ShowState("未应用", "为单人战役创建兼容 MOD 的成就副本，不修改原始 as64.exe。", apply: true);
        });
        gates.Inspect(path =>
        {
            var game = new GatesOfHell(path);
            gates.Apply.Text = "启用高分屏";
            if (!game.Found) { gates.ShowState("缺少文件", "请选择包含 binaries 和 resource 的游戏根目录。"); return; }
            var registered = string.Equals(Find(400750), path, StringComparison.OrdinalIgnoreCase);
            switch (game.State)
            {
                case ScaleState.Absent:
                    gates.ShowState("未启用", "将 3D 分辨率与界面大小分开设置。4K 屏推荐 3840 × 2160、界面 2 倍。", apply: true, play: registered);
                    break;
                case ScaleState.Installed:
                    gates.ShowState("已启用", "在「选项 → 视频 → 分辨率」中选择 3840 × 2160 ×2。保留原有中文字体。", restore: true, play: registered);
                    break;
                case ScaleState.Incomplete:
                    gates.Apply.Text = "修复组件";
                    gates.ShowState("组件缺失", "检测到 GEM Kit 配置，可修复或还原。", apply: true, restore: true);
                    break;
                default:
                    gates.ShowState("文件冲突", "已有图形组件或配置被修改。请检查 binaries\\x64，工具不会覆盖同名文件。");
                    break;
            }
        });
    }

    internal static Label Caption(string text, int x, int y, int w, int h, float size, Color color, bool bold = false) =>
        new()
        {
            Text = text, ForeColor = color, UseMnemonic = false, AutoEllipsis = true,
            Font = new Font("Microsoft YaHei UI", size, bold ? FontStyle.Bold : FontStyle.Regular),
            Bounds = new Rectangle(x, y, w, h), TextAlign = ContentAlignment.MiddleLeft
        };

    internal static Button ActionButton(string label, int x, int y, int width, Action? click = null)
    {
        var b = new Button
        {
            Text = label, Bounds = new Rectangle(x, y, width, 38), BackColor = Color.White,
            ForeColor = Ink, FlatStyle = FlatStyle.Flat, Cursor = Cursors.Hand
        };
        b.FlatAppearance.BorderColor = Color.FromArgb(201, 214, 214);
        if (click != null) b.Click += (_, _) => click();
        return b;
    }
}

internal sealed class GamePanel : Panel
{
    private readonly Label status;
    private readonly Label detail;
    private readonly Label location;
    internal readonly Button SelectPath, Apply, Restore, Play;
    internal string? Folder;

    internal GamePanel(int top, string title, string version, string action, string launch)
    {
        Bounds = new Rectangle(24, top, 632, 210);
        BackColor = Color.White;
        status = MainWindow.Caption("", 474, 12, 136, 37, 10, MainWindow.Teal, true);
        status.TextAlign = ContentAlignment.MiddleRight;
        detail = MainWindow.Caption("", 20, 49, 592, 44, 10, MainWindow.Ink);
        location = MainWindow.Caption("", 20, 93, 592, 29, 9, MainWindow.Muted);
        SelectPath = MainWindow.ActionButton("选择目录", 22, 146, 98);
        Apply = MainWindow.ActionButton(action, 222, 146, 110);
        Restore = MainWindow.ActionButton("一键还原", 344, 146, 110);
        Play = MainWindow.ActionButton(launch, 466, 146, 144);
        Controls.AddRange([MainWindow.Caption(title, 20, 10, 218, 40, 15, MainWindow.Ink, true),
            MainWindow.Caption(version, 245, 13, 187, 37, 9, MainWindow.Muted, true),
            status, detail, location, SelectPath, Apply, Restore, Play]);
    }

    internal void Inspect(Action<string> check)
    {
        location.Text = Folder ?? "未在 Steam 游戏库中找到安装目录";
        try
        {
            if (Folder == null) ShowState("未检测到", "可以手动选择游戏安装目录。");
            else check(Folder);
        }
        catch (Exception e) { ShowState("检查失败", e.Message); }
    }

    internal void ShowState(string label, string description, bool apply = false, bool restore = false, bool play = false)
    {
        status.Text = label;
        status.ForeColor = play || apply || restore ? MainWindow.Teal : Color.FromArgb(154, 72, 16);
        detail.Text = description;
        Apply.Enabled = apply;
        Restore.Enabled = restore;
        Play.Enabled = play;
        foreach (var b in new[] { Apply, Play })
        {
            var primary = b.Enabled && (b == Apply || !apply);
            b.BackColor = primary ? MainWindow.Teal : Color.White;
            b.ForeColor = primary ? Color.White : MainWindow.Ink;
            b.FlatAppearance.BorderColor = primary ? MainWindow.Teal : Color.FromArgb(201, 214, 214);
        }
    }
}
