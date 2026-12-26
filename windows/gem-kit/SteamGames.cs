using System.Diagnostics;
using Microsoft.Win32;
using System.Security.Cryptography;
using System.Text.RegularExpressions;

namespace GemKit;

internal static class SteamGames
{
    internal const int AssaultId = 244450;
    internal const int GatesId = 400750;
    internal const string AssaultExe = "as64.exe";
    internal const string GatesExe = @"binaries\x64\call_to_arms.exe";

    internal static string? Find(int id)
    {
        var roots = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var (key, value) in new[]
        {
            (@"HKEY_CURRENT_USER\Software\Valve\Steam", "SteamPath"),
            (@"HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath")
        })
        {
            string? path;
            try { path = Registry.GetValue(key, value, null) as string; }
            catch (Exception e) when (e is UnauthorizedAccessException or System.Security.SecurityException) { continue; }
            if (path == null || !Directory.Exists(path)) continue;
            // SteamPath is often lowercase. Keep the spelling from libraryfolders.vdf when deduplicating.
            foreach (Match entry in Regex.Matches(Read(Path.Combine(path, @"steamapps\libraryfolders.vdf")),
                         "\"path\"\\s+\"([^\"]+)\""))
                roots.Add(entry.Groups[1].Value.Replace(@"\\", @"\"));
            roots.Add(Path.GetFullPath(path));
        }
        foreach (var root in roots)
        {
            if (!Path.IsPathFullyQualified(root)) continue;
            var apps = Path.Combine(root, "steamapps");
            var manifest = Read(Path.Combine(apps, $"appmanifest_{id}.acf"));
            var name = Regex.Match(manifest, "\"installdir\"\\s+\"([^\"]+)\"").Groups[1].Value;
            if (name.Length == 0 || name != Path.GetFileName(name) || name is "." or "..") continue;
            var folder = Path.Combine(apps, "common", name);
            if (Directory.Exists(folder)) return folder;
        }
        return null;
    }

    private static string Read(string path)
    {
        try { return File.ReadAllText(path); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return ""; }
    }

    internal static bool Registered(int id, string folder) =>
        string.Equals(Find(id), folder, StringComparison.OrdinalIgnoreCase);

    internal static ProcessStartInfo SteamLaunch(int id, string folder, string executable)
    {
        if (!Registered(id, folder) || !File.Exists(Path.Combine(folder, executable)))
            throw new IOException("请检查 Steam 登记的游戏目录和原版程序，未切换补丁。");
        return new ProcessStartInfo($"steam://rungameid/{id}") { UseShellExecute = true };
    }

    internal static bool IsRunning(string name)
    {
        var processes = Process.GetProcessesByName(name);
        foreach (var process in processes) process.Dispose();
        return processes.Length != 0;
    }

    internal static void RequireIdle(params string[] names)
    {
        if (names.Any(IsRunning)) throw new InvalidOperationException("请先退出对应的游戏和地图编辑器。");
    }

    internal static FileState Identify(string path, string expected)
    {
        if (!Path.Exists(path)) return FileState.Missing;
        if ((File.GetAttributes(path) & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0)
            return FileState.Unknown;
        using var stream = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(stream)) == expected
            ? FileState.Verified : FileState.Unknown;
    }

    internal static void WriteNew(string path, byte[] data, string hash)
    {
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        try
        {
            using (stream)
            {
                stream.Write(data);
                stream.Flush(true);
            }
            if (Identify(temporary, hash) != FileState.Verified)
                throw new IOException("写入校验失败，安装已停止。");
            File.Move(temporary, path, overwrite: false);
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }
}

internal enum FileState { Missing, Verified, Unknown }
