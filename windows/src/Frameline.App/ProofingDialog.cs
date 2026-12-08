using System.IO.Compression;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;

namespace Frameline.App;

/// Client Gallery: one web page the client opens on a phone or computer (no internet, no account) to heart
/// the photos they want. They send back a short code; Import Client Picks turns it into Picks and a collection.
public static class ProofingDialog
{
    public static async Task Show()
    {
        var S = AppState.Current; var lib = S.Library;
        if (lib == null) return;
        var ids = S.Targets;
        if (ids.Count == 0) { S.Flash("Choose the photos for the client gallery first"); return; }
        string title = Prefs.Str("proof.title") ?? "", by = Prefs.Str("proof.by") ?? "";
        int size = (int)Prefs.Num("proof.size", 1600); bool oneFile = Prefs.Bool("proof.onefile", true), mark = Prefs.Bool("proof.wm", true);
        var p = new StackPanel { Spacing = 8 };
        p.Children.Add(Ui.Label("Client Gallery", 18, Ui.Text, FontWeight.SemiBold));
        p.Children.Add(new TextBlock { Text = $"Makes a page with {ids.Count} photo{(ids.Count == 1 ? "" : "s")}. Your client opens it on any phone or computer, taps ♥ on the photos they want and sends you a short code (WhatsApp, email). Paste it in Import Client Picks.", FontSize = 11.5, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap });
        var tTitle = new TextBox { Watermark = L.T("Title, e.g. Ayesha & Bilal – Mehndi"), Text = title, Width = 340 };
        var tBy = new TextBox { Watermark = L.T("Your name or studio"), Text = by, Width = 340 };
        p.Children.Add(Ui.Row(Ui.Label("Title", 12, Ui.Dim), tTitle));
        p.Children.Add(Ui.Row(Ui.Label("Photographer", 12, Ui.Dim), tBy));
        var sz = Ui.Combo(new[] { ("1200", "1200 px (smallest)"), ("1600", "1600 px"), ("2048", "2048 px") }, size.ToString(), v => size = int.Parse(v), 180);
        p.Children.Add(Ui.Row(Ui.Label("Photo size", 12, Ui.Dim), sz));
        var one = new CheckBox { Content = L.T("One file with the photos inside (easiest to send on WhatsApp)"), IsChecked = oneFile };
        one.IsCheckedChanged += (_, _) => oneFile = one.IsChecked == true;
        p.Children.Add(one);
        var wm = new CheckBox { Content = L.T("Add my watermark (text / logo from Export settings)"), IsChecked = mark };
        wm.IsCheckedChanged += (_, _) => mark = wm.IsChecked == true;
        p.Children.Add(wm);
        p.Children.Add(new TextBlock { Text = "Without “one file”, you get a folder (index.html + photos) and a .zip of it – good for Google Drive or your website.", FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap });
        bool ok = false;
        var w = new Window { Title = L.T("Client Gallery"), Width = 520, SizeToContent = SizeToContent.Height, Background = Ui.DialogBg, WindowStartupLocation = WindowStartupLocation.CenterOwner, Content = new Border { Padding = new Thickness(18), Child = p } };
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0), Spacing = 6 };
        row.Children.Add(Ui.Button("Cancel", () => w.Close()));
        row.Children.Add(Ui.Button("Make Gallery…", () => { ok = true; w.Close(); }, prominent: true));
        p.Children.Add(row);
        await w.ShowDialog(MainWindow.Instance);
        if (!ok) return;
        title = (tTitle.Text ?? "").Trim(); by = (tBy.Text ?? "").Trim();
        if (title == "") title = $"Photos {DateTime.Now:d MMM yyyy}";
        Prefs.Set("proof.title", title); Prefs.Set("proof.by", by); Prefs.Set("proof.size", size); Prefs.Set("proof.onefile", oneFile); Prefs.Set("proof.wm", mark);
        var dest = await Dialogs.OpenFolder("Choose where to save the client gallery");
        if (dest == null) return;
        var o = ExportOptions.FromPrefs();
        o.Format = "JPEG"; o.Quality = 82; o.Resize = true; o.LongEdge = size; o.Sharpen = 1; o.Social = 0;
        o.Watermark = mark && (o.WatermarkText.Trim() != "" || File.Exists(o.LogoPath));
        Make(lib, ids, dest, title, by, oneFile, o, file => { S.Flash("Client gallery ready"); Platform.Reveal(file); });
    }

    /// Renders the gallery in the background. done gets the file to send (the .html or the .zip).
    public static void Make(Library lib, List<string> ids, string dest, string title, string by, bool oneFile, ExportOptions o, Action<string>? done = null)
    {
        var S = AppState.Current;
        var photos = ids.Select(lib.Photo).Where(p => p != null).Select(p => p!).ToList();
        var g = Proofing.Remember(lib, title, photos.Select(p => p.id));
        string safe = string.Concat(title.Select(c => Path.GetInvalidFileNameChars().Contains(c) || c is '/' or '\\' or ':' ? '_' : c)).Trim().TrimStart('.');
        if (safe == "") safe = "Client gallery";
        S.SetBusy($"Making client gallery 0 of {photos.Count}…");
        Task.Run(() =>
        {
            string result;
            try
            {
                var srcs = new List<string>();
                string folder = Path.Combine(dest, safe);
                if (!oneFile) { for (int k = 2; Directory.Exists(folder); k++) folder = Path.Combine(dest, $"{safe} {k}"); Directory.CreateDirectory(Path.Combine(folder, "photos")); }
                for (int i = 0; i < photos.Count; i++)
                {
                    byte[] jpg;
                    try { jpg = ExportDialog.Render(lib, photos[i], o); } catch { jpg = Array.Empty<byte>(); }
                    string name = $"{i + 1:000}.jpg";
                    if (oneFile) srcs.Add(jpg.Length > 0 ? "data:image/jpeg;base64," + Convert.ToBase64String(jpg) : "");
                    else { File.WriteAllBytes(Path.Combine(folder, "photos", name), jpg); srcs.Add("photos/" + name); }
                    int d = i + 1; Dispatcher.UIThread.Post(() => S.SetBusy($"Making client gallery {d} of {photos.Count}…"));
                }
                var html = Proofing.Page(g.id, title, by, srcs);
                if (oneFile)
                {
                    result = Path.Combine(dest, safe + ".html");
                    for (int k = 2; File.Exists(result); k++) result = Path.Combine(dest, $"{safe} {k}.html");
                    File.WriteAllText(result, html);
                }
                else
                {
                    File.WriteAllText(Path.Combine(folder, "index.html"), html);
                    result = folder + ".zip";
                    if (File.Exists(result)) File.Delete(result);
                    ZipFile.CreateFromDirectory(folder, result, CompressionLevel.Fastest, true);
                }
            }
            catch (Exception e) { Dispatcher.UIThread.Post(() => { S.SetBusy(null); S.Flash("Could not make the gallery: " + e.Message); }); return; }
            Dispatcher.UIThread.Post(() => { S.SetBusy(null); done?.Invoke(result); });
        });
    }

    public static async Task ImportPicks()
    {
        var S = AppState.Current; var lib = S.Library;
        if (lib == null) return;
        var p = new StackPanel { Spacing = 8 };
        p.Children.Add(Ui.Label("Import Client Picks", 18, Ui.Text, FontWeight.SemiBold));
        p.Children.Add(new TextBlock { Text = "Paste the message your client sent (it contains a code like [BILDFANG-PICKS|…]). You can paste several messages at once.", FontSize = 11.5, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap });
        var box = new TextBox { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 150, Watermark = L.T("Paste here") };
        p.Children.Add(box);
        bool ok = false;
        var w = new Window { Title = L.T("Import Client Picks"), Width = 520, SizeToContent = SizeToContent.Height, Background = Ui.DialogBg, WindowStartupLocation = WindowStartupLocation.CenterOwner, Content = new Border { Padding = new Thickness(18), Child = p } };
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0), Spacing = 6 };
        row.Children.Add(Ui.Button("Cancel", () => w.Close()));
        row.Children.Add(Ui.Button("Import", () => { ok = true; w.Close(); }, prominent: true));
        p.Children.Add(row);
        await w.ShowDialog(MainWindow.Instance);
        if (!ok) return;
        var res = Proofing.Apply(lib, box.Text ?? "");
        if (res.Count == 0) { await Dialogs.Info("Import Client Picks", "No selection code found. It looks like [BILDFANG-PICKS|…] – ask your client to press “Send my selection” and copy everything."); return; }
        var lines = res.Select(r => r.Collection == null
            ? $"• {r.Who}: this gallery was made in another library or deleted – nothing changed."
            : $"• {r.Who} – {r.Gallery}: {r.Found} photo{(r.Found == 1 ? "" : "s")} marked as Picks" + (r.Missing > 0 ? $" ({r.Missing} no longer in the library)" : ""));
        var last = res.LastOrDefault(r => r.Collection != null)?.Collection;
        if (last != null) { S.Filter.Source = last.id; lib.NotifyChanged(); }
        await Dialogs.Info("Client Picks", string.Join("\n", lines));
    }
}
