using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using SkiaSharp;

namespace Frameline.App;

public sealed class ExportOptions
{
    public string Format = "JPEG";        // JPEG, PNG, TIFF
    public double Quality = 90;
    public bool Resize;
    public int LongEdge = 2048;
    public int Sharpen;                   // 0 none, 1 screen, 2 print
    public int Naming;                    // 0 original, 1 -edit, 2 custom + sequence
    public string Custom = "";
    public bool Watermark;
    public string WatermarkText = "";
    public double WatermarkSize = 3, WatermarkOpacity = 60;
    public string Ext => Format switch { "PNG" => "png", "TIFF" => "tif", _ => "jpg" };
}

/// Export: renders each photo at full size with its settings and writes it. Camera metadata (EXIF, GPS) is never copied.
public static class ExportDialog
{
    public static async Task Show()
    {
        var S = AppState.Current; var lib = S.Library;
        if (lib == null) return;
        var ids = S.Targets; if (ids.Count == 0) { S.Flash("Choose photos to export first"); return; }
        var o = new ExportOptions
        {
            Format = Prefs.Str("export.format") ?? "JPEG", Quality = Prefs.Num("export.quality", 90), Resize = Prefs.Bool("export.resize", false),
            LongEdge = (int)Prefs.Num("export.long", 2048), Sharpen = (int)Prefs.Num("export.sharpen", 0), Naming = (int)Prefs.Num("export.naming", 0),
            Watermark = Prefs.Bool("export.wm", false), WatermarkText = Prefs.Str("export.wmText") ?? "", WatermarkSize = Prefs.Num("export.wmSize", 3), WatermarkOpacity = Prefs.Num("export.wmOpacity", 60),
        };
        var p = new StackPanel { Spacing = 6 };
        p.Children.Add(Ui.Label($"Export {ids.Count} Photo{(ids.Count == 1 ? "" : "s")}", 18, Ui.Text, FontWeight.SemiBold));
        var naming = Ui.Combo(new[] { ("0", "Original file name"), ("1", "File name + “-edit”"), ("2", "Custom name + sequence") }, o.Naming.ToString(), v => o.Naming = int.Parse(v), 240);
        var custom = new TextBox { Watermark = "Custom name", Width = 240, Text = o.Custom };
        p.Children.Add(Ui.Row(Ui.Label("Name", 12, Ui.Dim), naming, custom));
        var fmt = Ui.Combo(new[] { ("JPEG", "JPEG"), ("PNG", "PNG"), ("TIFF", "TIFF (16-bit)") }, o.Format, v => o.Format = v, 160);
        var q = new FSlider("Quality", () => o.Quality, v => o.Quality = v, 30, 100, 90);
        p.Children.Add(Ui.Row(Ui.Label("Format", 12, Ui.Dim), fmt));
        p.Children.Add(q);
        var resize = new CheckBox { Content = "Resize to fit (long edge)", IsChecked = o.Resize };
        resize.IsCheckedChanged += (_, _) => o.Resize = resize.IsChecked == true;
        var sizes = new[] { 1080, 1600, 2048, 2560, 3000, 4096, 6000 };
        var le = Ui.Combo(sizes.Select(s => (s.ToString(), $"{s} px")), o.LongEdge.ToString(), v => o.LongEdge = int.Parse(v), 120);
        p.Children.Add(Ui.Row(resize, le));
        var sh = Ui.Combo(new[] { ("0", "None"), ("1", "Screen"), ("2", "Print") }, o.Sharpen.ToString(), v => o.Sharpen = int.Parse(v), 120);
        p.Children.Add(Ui.Row(Ui.Label("Output sharpening", 12, Ui.Dim), sh));
        var wm = new CheckBox { Content = "Add watermark", IsChecked = o.Watermark };
        wm.IsCheckedChanged += (_, _) => o.Watermark = wm.IsChecked == true;
        var wmText = new TextBox { Watermark = "Watermark text, e.g. © Shot by Haris", Width = 300, Text = o.WatermarkText };
        p.Children.Add(Ui.Row(wm, wmText));
        p.Children.Add(new FSlider("WM size %", () => o.WatermarkSize, v => o.WatermarkSize = v, 1, 10, 3, 0.1, 1));
        p.Children.Add(new FSlider("WM opacity", () => o.WatermarkOpacity, v => o.WatermarkOpacity = v, 10, 100, 60));
        p.Children.Add(new TextBlock { Text = "Privacy: exported files never contain camera details or GPS location.", FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap });
        bool ok = false;
        var w = new Window { Title = "Export", Width = 560, SizeToContent = SizeToContent.Height, Background = Ui.DialogBg, WindowStartupLocation = WindowStartupLocation.CenterOwner, Content = new Border { Padding = new Thickness(18), Child = p } };
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0) };
        row.Children.Add(Ui.Button("Cancel", () => w.Close())); row.Children.Add(Ui.Button("Export…", () => { ok = true; w.Close(); }, prominent: true));
        p.Children.Add(row);
        await w.ShowDialog(MainWindow.Instance);
        if (!ok) return;
        o.Custom = custom.Text ?? ""; o.WatermarkText = wmText.Text ?? "";
        Prefs.Set("export.format", o.Format); Prefs.Set("export.quality", o.Quality); Prefs.Set("export.resize", o.Resize); Prefs.Set("export.long", o.LongEdge);
        Prefs.Set("export.sharpen", o.Sharpen); Prefs.Set("export.naming", o.Naming); Prefs.Set("export.wm", o.Watermark); Prefs.Set("export.wmText", o.WatermarkText);
        Prefs.Set("export.wmSize", o.WatermarkSize); Prefs.Set("export.wmOpacity", o.WatermarkOpacity);
        var dest = await Dialogs.OpenFolder("Choose the folder to export to");
        if (dest == null) return;
        Run(ids, dest, o);
    }

    public static void Run(List<string> ids, string dest, ExportOptions o, Action<int, int>? done = null)
    {
        var S = AppState.Current; var lib = S.Library!;
        var jobs = ids.Select(lib.Photo).Where(p => p != null).Select(p => p!).ToList();
        if (S.Module == Module.Develop && S.ActiveID != null) { var a = jobs.FirstOrDefault(j => j.id == S.ActiveID); if (a != null) a.settings = S.Settings.Clone(); }
        int ok = 0, failed = 0, n = 0;
        S.SetBusy($"Exporting 0 of {jobs.Count}…");
        Task.Run(() =>
        {
            var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (int i = 0; i < jobs.Count; i++)
            {
                var p = jobs[i];
                try
                {
                    string baseName = o.Naming switch
                    {
                        1 => Path.GetFileNameWithoutExtension(p.name) + "-edit",
                        2 => $"{SafeName(o.Custom == "" ? "Frameline" : o.Custom)}-{i + 1:000}",
                        _ => Path.GetFileNameWithoutExtension(p.name) + (p.virtualCopy != null ? "-" + p.virtualCopy : ""),
                    };
                    baseName = SafeName(baseName);
                    string file = Path.Combine(dest, baseName + "." + o.Ext);
                    for (int k = 2; File.Exists(file) || !used.Add(file); k++) file = Path.Combine(dest, $"{baseName}-{k}.{o.Ext}");
                    Export(lib, p, file, o);
                    ok++;
                }
                catch { failed++; }
                int d = ++n;
                Dispatcher.UIThread.Post(() => S.SetBusy($"Exporting {d} of {jobs.Count}…"));
            }
            Dispatcher.UIThread.Post(() =>
            {
                S.SetBusy(null);
                S.Flash($"Exported {ok} photo{(ok == 1 ? "" : "s")}" + (failed > 0 ? $" · {failed} failed" : ""));
                done?.Invoke(ok, failed);
            });
        });
    }

    static string SafeName(string s)
    {
        foreach (var c in Path.GetInvalidFileNameChars().Concat(new[] { '/', '\\', ':' })) s = s.Replace(c, '_');
        s = s.Trim().TrimStart('.');
        return s.Length == 0 ? "Frameline" : s.Length > 120 ? s[..120] : s;
    }

    public static void Export(Library lib, Photo p, string file, ExportOptions o)
    {
        var src = Codec.Decode(lib.PathFor(p)) ?? throw new IOException("unreadable");
        var img = Eng.Shared.Output(src, p.settings, new Eng.Options { FullScale = 1, MaskDir = lib.MasksDir });
        if (o.Resize && img.Long > o.LongEdge) img = img.Fit(o.LongEdge);
        if (o.Sharpen > 0) Filters.Unsharp(img, Math.Max(0.6, img.Long / 4000.0), o.Sharpen == 1 ? 0.35 : 0.7);
        byte[] bytes;
        if (o.Format == "TIFF" && !o.Watermark) bytes = Codec.EncodeTiff16(img);
        else
        {
            using var bmp = Codec.ToBitmap(img);
            if (o.Watermark && o.WatermarkText.Trim() != "") DrawWatermark(bmp, o);
            if (o.Format == "TIFF") { bytes = Codec.EncodeTiff16(Codec.FromBitmap(bmp)); }
            else
            {
                using var data = bmp.Encode(o.Format == "PNG" ? SKEncodedImageFormat.Png : SKEncodedImageFormat.Jpeg, (int)o.Quality);
                bytes = data.ToArray();
            }
        }
        var tmp = file + ".part";
        File.WriteAllBytes(tmp, bytes);
        File.Move(tmp, file, true);
    }

    static void DrawWatermark(SKBitmap bmp, ExportOptions o)
    {
        using var canvas = new SKCanvas(bmp);
        float size = (float)(Math.Max(bmp.Width, bmp.Height) * o.WatermarkSize / 100);
        using var font = new SKFont(SKTypeface.Default, size);
        using var paint = new SKPaint { Color = new SKColor(255, 255, 255, (byte)(o.WatermarkOpacity / 100 * 255)), IsAntialias = true };
        using var shadow = new SKPaint { Color = new SKColor(0, 0, 0, (byte)(o.WatermarkOpacity / 100 * 120)), IsAntialias = true };
        float w = font.MeasureText(o.WatermarkText);
        float x = bmp.Width - w - size * 0.8f, y = bmp.Height - size * 0.8f;
        canvas.DrawText(o.WatermarkText, x + size * 0.05f, y + size * 0.05f, font, shadow);
        canvas.DrawText(o.WatermarkText, x, y, font, paint);
    }
}
