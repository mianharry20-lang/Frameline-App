using System.Reflection;
using Avalonia.Controls;

namespace Frameline.App;

/// Check for Updates (⋯ menu) plus an automatic check at most once a day when Bildfang starts
/// (can be turned off in the same menu). Only a small public file is read; nothing is sent.
public static class UpdateDialog
{
    public static string Current => Assembly.GetEntryAssembly()?.GetName().Version is { } v ? $"{v.Major}.{v.Minor}.{v.Build}" : "0";

    public static bool Auto { get => Prefs.Bool("update.auto", true); set => Prefs.Set("update.auto", value); }

    static string Url { get { var u = (Prefs.Str("update.url") ?? "").Trim(); return u == "" ? UpdateCheck.DefaultUrl : u; } }
    static double Now => DateTimeOffset.UtcNow.ToUnixTimeSeconds();

    public static async Task Show()
    {
        var S = AppState.Current;
        S.SetBusy("Checking for updates…");
        var (info, err) = await UpdateCheck.Run(Url, "windows", Current);
        S.SetBusy(null);
        if (info == null) { await Dialogs.Info("Check for Updates", (err ?? "Could not check") + ".\nYou can try again later; Bildfang works fine without it."); return; }
        Prefs.Set("update.last", Now);
        if (!info.Newer) { await Dialogs.Info("Check for Updates", $"You have the latest version ({Current})."); return; }
        await Announce(info, automatic: false);
    }

    /// Called when the main window opens. Silent unless a new version is out; offline means "try next start".
    public static async Task AutoCheck(Func<bool> busyOnScreen)
    {
        if (Branding.Automated || !UpdateCheck.AutoDue(Auto, Prefs.Num("update.last", 0), Now)) return;
        await Task.Delay(4000);
        var (info, _) = await UpdateCheck.Run(Url, "windows", Current);
        if (info == null) return;
        Prefs.Set("update.last", Now);
        if (!UpdateCheck.ShouldAnnounce(info, Prefs.Str("update.skip"))) return;
        for (int i = 0; i < 600 && busyOnScreen(); i++) await Task.Delay(1000);   // wait for the splash and first-start questions
        await Announce(info, automatic: true);
    }

    static async Task Announce(UpdateCheck.Info info, bool automatic)
    {
        string msg = $"Bildfang {info.Latest} is available (you have {Current}).\n\n{info.Notes}\n\n"
                   + "Your library, edits and licence stay as they are: download the new setup and run it over the old version."
                   + (info.Download == "" ? "\n\nAsk Bildfang support for the download link." : "")
                   + (automatic ? "\n\nAutomatic checks can be turned off in the ⋯ menu." : "");
        var buttons = new List<string>();
        if (info.Download != "") buttons.Add("Download Update");
        buttons.Add(info.Download != "" ? "Later" : "OK");
        if (automatic) buttons.Add("Skip This Version");
        int r = await Dialogs.Choose("Update available", msg, buttons.ToArray());
        if (r < 0) return;
        if (buttons[r] == "Download Update") _ = MainWindow.Instance.Launcher.LaunchUriAsync(new Uri(info.Download));
        else if (buttons[r] == "Skip This Version") Prefs.Set("update.skip", info.Latest);
    }
}
