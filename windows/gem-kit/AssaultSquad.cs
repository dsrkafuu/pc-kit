using System.Diagnostics;
using static GemKit.SteamGames;

namespace GemKit;

internal sealed class AssaultSquad(string folder)
{
    internal const string Version = "1.2.32";
    internal string Folder => folder;
    private string Original => Path.Combine(folder, AssaultExe);
    private string Single => Path.Combine(folder, "as64_sp.exe");
    private const string OriginalHash = "C1BC7E5B56775899BFD795B94F7375465AEA79A67FD0A0E90643552393E7BC8C";
    private const string SingleHash = "1B0EAB64527A6249C069C3759AB39619818066D5AFAB9C6541744BF4AADCEDD7";

    // eCmd_achievement::Execute, AS64 1.2.32 x64. Keep the active-mod list
    // and its cleanup intact. Only skip its veto when no MP game exists.
    private const int Offset = 0xDC7178;
    private static readonly byte[] Before = Convert.FromHexString(
        "488B45C0483945B80F857101000048393593E09D00741D488B056AE09D004885C07411");
    private static readonly byte[] After = Convert.FromHexString(
        "488B0581E09D00" +   // load Multiplayer::GamePlay::g_game
        "4885C07428" +       // no multiplayer game -> existing Steam checks
        "488B55C0483955B8" + // compare active-mod vector end and begin
        "0F8565010000" +     // nonempty in MP -> original cleanup
        "48393587E09D007411"); // original g_core check, then original session checks

    internal FileState SourceState => Identify(Original, OriginalHash);
    internal FileState CopyState => Identify(Single, SingleHash);

    private void RequireVersion()
    {
        if (SourceState != FileState.Verified)
            throw new InvalidOperationException("当前只支持 AS64 1.2.32，请检查原程序版本。");
    }

    internal void Apply()
    {
        RequireIdle("as64", "as64_sp", "as64_ed", "mowas_2", "mowas_2_ed");
        RequireVersion();
        switch (CopyState)
        {
            case FileState.Verified: return;
            case FileState.Unknown: throw new IOException("as64_sp.exe 与预期不符，已保留原文件。");
        }

        var image = File.ReadAllBytes(Original);
        if (Before.Length != After.Length || !image.AsSpan(Offset, Before.Length).SequenceEqual(Before))
            throw new InvalidDataException("目标代码与已适配版本不符。");
        After.CopyTo(image, Offset);
        WriteNew(Single, image, SingleHash);
    }

    internal void Restore()
    {
        RequireIdle("as64", "as64_sp", "as64_ed", "mowas_2", "mowas_2_ed");
        // Restoration also works after the launcher updates or removes the original.
        switch (CopyState)
        {
            case FileState.Missing: return;
            case FileState.Unknown: throw new IOException("副本校验不通过，未删除任何文件。");
            case FileState.Verified: File.Delete(Single); break;
        }
    }

    internal ProcessStartInfo PrepareSinglePlayer()
    {
        if (!File.Exists(Path.Combine(Folder, "steam_api64.dll")) ||
            !File.Exists(Path.Combine(Folder, "as64", "core", "localization", "as64", "english.lng")))
            throw new IOException("游戏目录不完整，请用 AS64 Launcher 修复。");
        Apply();
        if (CopyState != FileState.Verified)
            throw new IOException("单人副本校验失败，已取消启动。");
        return new ProcessStartInfo(Single, "-noUpdate")
        {
            WorkingDirectory = Folder,
            UseShellExecute = false
        };
    }

    internal ProcessStartInfo PrepareMultiplayer()
    {
        var launch = SteamLaunch(AssaultId, folder, "mowas_2.exe");
        Restore();
        if (CopyState != FileState.Missing)
            throw new IOException("单人副本还原失败，已取消启动。");
        return launch;
    }
}
