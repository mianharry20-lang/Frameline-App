using System.Reflection;
using Avalonia.Controls;

namespace Frameline.App;

/// Check for Updates (Help menu): runs only when clicked.
public static class UpdateDialog
{
    public static string Current => Assembly.GetEntryAssembly()?.GetName().Version is { } v ? $"{v.Major}.{v.Minor}.{v.Build}" : "0";

    public static async Task Show()
    {
        var S = AppState.Current;
        var url = (Prefs.Str("update.url") ?? "").Trim();
        if (url == "") url = UpdateCheck.DefaultUrl;
        S.SetBusy("Checking for updates…");
        var (info, err) = await UpdateCheck.Run(url, "windows", Current);
        S.SetBusy(null);
        if (info == null) { await Dialogs.Info("Check for Updates", (err ?? "Could not check") + ".\nYou can try again later; Bildfang works fine without it."); return; }
        if (!info.Newer) { await Dialogs.Info("Check for Updates", $"You have the latest version ({Current})."); return; }
        string msg = $"Bildfang {info.Latest} is available (you have {Current}).\n\n{info.Notes}\n\nYour library, edits and licence stay as they are when you update.";
        if (info.Download != "")
        {
            if (await Dialogs.Choose("Update available", msg, "Download", "Later") == 0) _ = MainWindow.Instance.Launcher.LaunchUriAsync(new Uri(info.Download));
        }
        else await Dialogs.Info("Update available", msg + "\n\nAsk Bildfang support for the download link.");
    }
}
