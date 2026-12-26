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
    private readonly GamePanel assault;
    private readonly GamePanel gates;

    internal MainWindow()
    {
        SuspendLayout();
        Text = "GEM Kit";
        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(576, 322);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        ShowIcon = false;
        StartPosition = FormStartPosition.CenterScreen;

        assault = new GamePanel(10, "突击小队 2 - 单人成就补丁 (AS64 1.2.32)", "应用补丁", "启动单人副本");
        gates = new GamePanel(136, "地狱之门：东线 - 高分屏界面 (UI4K 2.0)", "启用高分屏", "通过 Steam 启动");
        Controls.AddRange([assault, gates]);
        assault.Apply.Click += (_, _) => Run(() => new AssaultSquad(assault.Folder!).Apply());
        assault.Restore.Click += (_, _) => Run(() => new AssaultSquad(assault.Folder!).Restore());
        assault.Play.Click += (_, _) => Run(() => new AssaultSquad(assault.Folder!).Play());
        gates.Apply.Click += (_, _) => Run(() => new GatesOfHell(gates.Folder!).Apply());
        gates.Restore.Click += (_, _) => Run(() => new GatesOfHell(gates.Folder!).Restore());
        gates.Play.Click += (_, _) => Run(() => new GatesOfHell(gates.Folder!).Play());
        assault.SelectPath.Click += (_, _) => Choose(assault, AssaultExe);
        gates.SelectPath.Click += (_, _) => Choose(gates, GatesExe);

        var notice = new Label
        {
            Text = "多人游戏请用原版《突击小队 2》。《地狱之门》联机前请先还原高分屏组件。",
            Bounds = new Rectangle(12, 258, 552, 22), TextAlign = ContentAlignment.MiddleLeft
        };
        var license = CreateButton("组件与许可...", 12, 287, 100);
        var refresh = CreateButton("重新检测", 398, 287, 80);
        var close = CreateButton("关闭", 484, 287, 80);
        license.Click += (_, _) => ShowLicense();
        refresh.Click += (_, _) => Scan();
        close.Click += (_, _) => Close();
        CancelButton = close;
        Controls.AddRange([notice, license, refresh, close]);
        ResumeLayout(false);
        ActiveControl = refresh;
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
                    "请安装 AS64 1.2.32。仍可移除已验证的旧副本。",
                    restore: installed == FileState.Verified);
            else if (installed == FileState.Verified)
                assault.ShowState("已应用", "Classic 和 Enhanced 共用此副本，还原时保留游戏进度。", restore: true, play: true);
            else
                assault.ShowState("未应用", "创建支持 MOD 成就的单人副本，保留原版 as64.exe。", apply: true);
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
                    gates.ShowState("未启用", "4K 屏建议选择 3840 × 2160，界面缩放 2 倍。", apply: true, play: registered);
                    break;
                case ScaleState.Installed:
                    gates.ShowState("已启用（建议仅限单机）", "在视频选项中选择 3840 × 2160 ×2。", restore: true, play: registered);
                    break;
                case ScaleState.Incomplete:
                    gates.Apply.Text = "修复组件";
                    gates.ShowState("组件缺失", "检测到 GEM Kit 配置，可修复或还原。", apply: true, restore: true);
                    break;
                default:
                    gates.ShowState("文件冲突", "请检查 binaries\\x64 中的图形组件和配置，未覆盖同名文件。");
                    break;
            }
        });
    }

    internal static Button CreateButton(string text, int x, int y, int width) => new()
    {
        Text = text, Bounds = new Rectangle(x, y, width, 25), FlatStyle = FlatStyle.System
    };
}

internal sealed class GamePanel : GroupBox
{
    private readonly Label status;
    private readonly TextBox location;
    internal readonly Button SelectPath, Apply, Restore, Play;
    internal string? Folder;

    internal GamePanel(int top, string title, string action, string launch)
    {
        SuspendLayout();
        Text = title;
        Bounds = new Rectangle(12, top, 552, 118);
        location = new TextBox { ReadOnly = true, Bounds = new Rectangle(76, 24, 380, 23) };
        SelectPath = MainWindow.CreateButton("选择目录...", 462, 23, 78);
        status = new Label
        {
            Bounds = new Rectangle(76, 50, 464, 31), AutoEllipsis = true,
            UseMnemonic = false, TextAlign = ContentAlignment.MiddleLeft
        };
        Apply = MainWindow.CreateButton(action, 234, 82, 88);
        Restore = MainWindow.CreateButton("一键还原", 328, 82, 88);
        Play = MainWindow.CreateButton(launch, 422, 82, 118);
        Controls.AddRange([FieldLabel("游戏目录", 23, 25), location, SelectPath,
            FieldLabel("当前状态", 50, 31), status, Apply, Restore, Play]);
        ResumeLayout(false);
        PerformLayout();
    }

    private static Label FieldLabel(string text, int y, int height) => new()
    {
        Text = text, Bounds = new Rectangle(12, y, 64, height), TextAlign = ContentAlignment.MiddleLeft
    };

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
        status.Text = $"{label}。{description}";
        Apply.Enabled = apply;
        Restore.Enabled = restore;
        Play.Enabled = play;
    }
}
