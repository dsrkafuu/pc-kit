using System.Diagnostics;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using static GemKit.SteamGames;

namespace GemKit;

internal enum ScaleState { Absent, Installed, Incomplete, Conflict }

internal sealed class GatesOfHell(string folder)
{
    internal const string Project = "https://github.com/kuladun404/Call-to-Arms-Gates-of-hell-4K-UI-Fix-AI";
    private const string ModuleHash = "7C8124C76E00494C8960B21F88FA55387E9677A0FEE90FD36895363A09C5BE28";
    // Leave the game's own font pages in place, including its Simplified Chinese glyphs.
    private static readonly byte[] Settings = Encoding.ASCII.GetBytes(
        "; GEM Kit / Gates of Hell / UI4K 2.0\r\n[ui4k]\r\nenabled=1\r\npresets=1\r\n" +
        "labels=1\r\nscale=2\r\nrender=100\r\ndpi_aware=1\r\nfonts=0\r\nlog=0\r\n");
    private static readonly string SettingsHash = Convert.ToHexString(SHA256.HashData(Settings));
    private string Bin => Path.Combine(folder, @"binaries\x64");
    private string Module => Path.Combine(Bin, "d3d11.dll");
    private string Config => Path.Combine(Bin, "ui4k.ini");
    private string Labels => Path.Combine(Bin, "ui4k_labels.pak");
    internal bool Found => File.Exists(Path.Combine(folder, GatesExe)) &&
                           File.Exists(Path.Combine(folder, @"resource\shader.pak")) &&
                           FileVersionInfo.GetVersionInfo(Path.Combine(folder, GatesExe)).ProductName == "Gates of Hell";

    internal ScaleState State
    {
        get
        {
            var dll = Identify(Module, ModuleHash);
            var ini = Identify(Config, SettingsHash);
            if (Directory.Exists(Labels) || (File.Exists(Labels) && File.GetAttributes(Labels).HasFlag(FileAttributes.ReparsePoint)) ||
                ini == FileState.Unknown || dll == FileState.Unknown ||
                (ini == FileState.Missing && dll != FileState.Missing)) return ScaleState.Conflict;
            if (ini == FileState.Verified)
                return dll == FileState.Verified ? ScaleState.Installed : ScaleState.Incomplete;
            return Path.Exists(Labels) || Path.Exists(Path.Combine(Bin, "ui4k_fonts2.dat")) ||
                   Path.Exists(Path.Combine(Bin, "ui4k_fonts4.dat")) || Path.Exists(Path.Combine(Bin, "ui4k.log"))
                ? ScaleState.Conflict : ScaleState.Absent;
        }
    }

    private void CheckTarget()
    {
        RequireIdle("call_to_arms", "call_to_arms_ed", "call_to_arms_server");
        if (!Found) throw new IOException("找不到地狱之门的程序或资源文件。");
        foreach (var dir in new[] { folder, Path.Combine(folder, "binaries"), Bin })
            if (File.GetAttributes(dir).HasFlag(FileAttributes.ReparsePoint))
                throw new IOException("游戏目录包含链接，请选择真实安装目录。");
        if (State == ScaleState.Conflict)
            throw new IOException("检测到已有图形组件或外部修改。为避免覆盖，已停止操作。");
    }

    internal void Apply()
    {
        CheckTarget();
        var state = State;
        if (state == ScaleState.Installed) return;
        using var input = Assembly.GetExecutingAssembly().GetManifestResourceStream("ui4k")
            ?? throw new InvalidDataException("缺少内置的 UI4K 组件。");
        using var buffer = new MemoryStream();
        input.CopyTo(buffer);
        if (state == ScaleState.Absent) WriteNew(Config, Settings, SettingsHash);
        try { WriteNew(Module, buffer.ToArray(), ModuleHash); }
        catch
        {
            if (state == ScaleState.Absent && Identify(Config, SettingsHash) == FileState.Verified)
                File.Delete(Config);
            throw;
        }
    }

    internal void Restore()
    {
        CheckTarget();
        var state = State;
        if (state == ScaleState.Absent) return;
        if (state == ScaleState.Installed) File.Delete(Module);
        // The upstream module generates this at runtime. Preserve it outside the game.
        if (File.Exists(Labels) && !File.GetAttributes(Labels).HasFlag(FileAttributes.ReparsePoint))
        {
            var dir = Directory.CreateDirectory(Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "GemKit", "Backups"));
            File.Move(Labels, Path.Combine(dir.FullName, $"ui4k_labels-{Guid.NewGuid():N}.pak"));
        }
        File.Delete(Config);
    }

    internal ProcessStartInfo PrepareSinglePlayer()
    {
        var launch = SteamLaunch(GatesId, folder, GatesExe);
        Apply();
        if (State != ScaleState.Installed)
            throw new IOException("高分屏组件校验失败，已取消启动。");
        return launch;
    }

    internal ProcessStartInfo PrepareMultiplayer()
    {
        var launch = SteamLaunch(GatesId, folder, GatesExe);
        Restore();
        if (State != ScaleState.Absent)
            throw new IOException("高分屏组件未完全还原，已取消启动。");
        return launch;
    }
}
