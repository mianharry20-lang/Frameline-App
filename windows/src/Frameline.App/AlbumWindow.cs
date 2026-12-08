using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Threading;

namespace Frameline.App;

/// Album design: spreads laid out automatically; click two photos to swap them, try another layout,
/// move a photo to the spread before or after, then export print-ready JPEGs (one per spread).
public sealed class AlbumWindow : Window
{
    readonly Library lib;
    Album.Design d;
    int cur;
    (int s, int c)? picked;
    readonly StackPanel list = new() { Spacing = 8 };
    readonly Canvas stage = new();
    readonly Border stageBox;
    readonly TextBlock info = new() { Foreground = Ui.Dim, FontSize = 12, VerticalAlignment = VerticalAlignment.Center };
    readonly StackPanel photoBar = new() { Orientation = Orientation.Horizontal, Spacing = 6 };

    public static void Open(List<string>? ids = null, Album.Design? existing = null)
    {
        var S = AppState.Current; var lib = S.Library; if (lib == null) return;
        Album.Design d;
        if (existing != null) d = existing;
        else
        {
            var photos = (ids ?? S.Targets).Select(lib.Photo).Where(p => p != null).Select(p => p!)
                .OrderBy(p => p.captured).ToList();
            if (photos.Count == 0) { S.Flash("Choose the photos for the album first"); return; }
            d = Album.AutoLayout(photos, (int)Prefs.Num("album.size", 0), Prefs.Num("album.per", 3), $"Album {DateTime.Now:d MMM yyyy}");
            Album.Save(lib, d);
        }
        new AlbumWindow(lib, d).Show(MainWindow.Instance);
    }

    AlbumWindow(Library lib, Album.Design d)
    {
        this.lib = lib; this.d = d;
        Title = "Album – " + d.name; Width = 1240; Height = 820; Background = Ui.DialogBg; WindowStartupLocation = WindowStartupLocation.CenterOwner;
        var name = new TextBox { Text = d.name, Width = 220 };
        name.LostFocus += (_, _) => { d.name = (name.Text ?? "").Trim() is { Length: > 0 } n ? n : d.name; Title = "Album – " + d.name; Save(); };
        var size = Ui.Combo(Album.Sizes.Select(z => (z.id.ToString(), z.title)), d.size.ToString(), v => { d.size = int.Parse(v); Prefs.Set("album.size", d.size); Relayout(); }, 230);
        var page = Ui.Combo(new[] { ("0", "White pages"), ("1", "Black pages") }, d.dark ? "1" : "0", v => { d.dark = v == "1"; Save(); Paint(); }, 130);
        var gap = Ui.Combo(new[] { ("0", "No gaps"), ("0.1", "Thin gaps"), ("0.15", "Gaps"), ("0.3", "Wide gaps") }, d.gap.ToString(System.Globalization.CultureInfo.InvariantCulture),
            v => { d.gap = double.Parse(v, System.Globalization.CultureInfo.InvariantCulture); d.margin = d.gap == 0 ? 0 : 0.25; Save(); Paint(); }, 110);
        double per = Prefs.Num("album.per", 3);
        var perBox = Ui.Combo(new[] { ("2", "~2 per spread"), ("3", "~3 per spread"), ("4", "~4 per spread"), ("5", "~5 per spread") }, ((int)per).ToString(), v => Prefs.Set("album.per", double.Parse(v)), 130);
        var top = new WrapPanel { Margin = new Thickness(12, 10, 12, 6) };
        foreach (var c in new Control[] { Ui.Label("Album", 12, Ui.Dim), name, size, page, gap, perBox,
                     Ui.Button("Lay Out Again", () => Relayout(), "Puts all the album's photos on spreads again"),
                     Ui.Button("Export Spreads…", () => _ = Export(), prominent: true) })
        { c.Margin = new Thickness(0, 0, 8, 4); if (c is TextBlock t) t.VerticalAlignment = VerticalAlignment.Center; top.Children.Add(c); }

        var bottom = new DockPanel { Margin = new Thickness(12, 6, 12, 10) };
        var nav = Ui.Row(Ui.Button("◀", () => Go(cur - 1), "Previous spread"), info, Ui.Button("▶", () => Go(cur + 1), "Next spread"),
            Ui.Button("Another Layout", () => { var s = d.spreads[cur]; s.template = Album.NextTemplate(s.template, s.photos.Count); Save(); Paint(); }),
            Ui.Button("Delete Spread", () => DeleteSpread()));
        DockPanel.SetDock(nav, Dock.Left); bottom.Children.Add(nav);
        photoBar.HorizontalAlignment = HorizontalAlignment.Right; bottom.Children.Add(photoBar);

        stageBox = new Border { Background = Ui.Bg, Child = stage, ClipToBounds = true };
        stageBox.SizeChanged += (_, _) => Paint();
        var scroll = new ScrollViewer { Content = list, Width = 230, Padding = new Thickness(10), Background = Ui.Panel };
        var help = new TextBlock { Text = L.T("Click a photo, then click another (on any spread) to swap them."), Foreground = Ui.Dim, FontSize = 11, Margin = new Thickness(12, 0, 12, 4) };
        var root = new DockPanel();
        DockPanel.SetDock(top, Dock.Top); root.Children.Add(top);
        DockPanel.SetDock(help, Dock.Top); root.Children.Add(help);
        DockPanel.SetDock(bottom, Dock.Bottom); root.Children.Add(bottom);
        DockPanel.SetDock(scroll, Dock.Left); root.Children.Add(scroll);
        root.Children.Add(stageBox);
        Content = root;
        KeyDown += (_, e) => { if (e.Key == Key.Left) Go(cur - 1); else if (e.Key == Key.Right) Go(cur + 1); else if (e.Key == Key.Escape) { picked = null; Paint(); } };
        Paint();
    }

    void Save() { try { Album.Save(lib, d); } catch (Exception e) { AppState.Current.Flash("Could not save the album: " + e.Message); } }

    void Relayout()
    {
        var ids = d.spreads.SelectMany(s => s.photos).ToList();
        var photos = ids.Select(lib.Photo).Where(p => p != null).Select(p => p!).ToList();
        var n = Album.AutoLayout(photos, d.size, Prefs.Num("album.per", 3), d.name);
        d.spreads = n.spreads; cur = Math.Min(cur, Math.Max(0, d.spreads.Count - 1)); picked = null;
        Save(); Paint();
    }

    void Go(int i) { if (d.spreads.Count == 0) return; cur = Math.Clamp(i, 0, d.spreads.Count - 1); Paint(); }

    void DeleteSpread()
    {
        if (d.spreads.Count == 0) return;
        d.spreads.RemoveAt(cur); cur = Math.Min(cur, Math.Max(0, d.spreads.Count - 1)); picked = null; Save(); Paint();
    }

    void Move(int dir)
    {
        if (picked is not { } pk) return;
        var from = d.spreads[pk.s]; var id = from.photos[pk.c];
        int to = pk.s + dir;
        if (to < 0) { d.spreads.Insert(0, new Album.Spread()); to = 0; pk = (pk.s + 1, pk.c); from = d.spreads[pk.s]; }
        if (to >= d.spreads.Count) d.spreads.Add(new Album.Spread());
        var target = d.spreads[to];
        if (target.photos.Count >= 7) { AppState.Current.Flash("That spread is full (7 photos)"); return; }
        from.photos.RemoveAt(pk.c);
        if (dir < 0) target.photos.Add(id); else target.photos.Insert(0, id);
        Album.Relayout(d, target, lib.Photo); Album.Relayout(d, from, lib.Photo);
        d.spreads.RemoveAll(s => s.photos.Count == 0);
        cur = Math.Clamp(d.spreads.IndexOf(target), 0, d.spreads.Count - 1); picked = null;
        Save(); Paint();
    }

    void Remove()
    {
        if (picked is not { } pk) return;
        var s = d.spreads[pk.s]; s.photos.RemoveAt(pk.c);
        if (s.photos.Count == 0) d.spreads.RemoveAt(pk.s); else Album.Relayout(d, s, lib.Photo);
        cur = Math.Clamp(cur, 0, Math.Max(0, d.spreads.Count - 1)); picked = null; Save(); Paint();
    }

    void Click(int s, int c)
    {
        if (picked is { } pk && (pk.s != s || pk.c != c))
        {
            (d.spreads[pk.s].photos[pk.c], d.spreads[s].photos[c]) = (d.spreads[s].photos[c], d.spreads[pk.s].photos[pk.c]);
            picked = null; Save();
        }
        else picked = picked == (s, c) ? null : (s, c);
        Paint();
    }

    /// Draws a spread into a canvas of the given width (cells as clipped thumbnails).
    Canvas Draw(int si, double W, bool interactive)
    {
        var s = d.spreads[si]; double H = W / d.Aspect;
        var cv = new Canvas { Width = W, Height = H, Background = d.dark ? Brushes.Black : Brushes.White };
        var cells = Album.Cells(d, s.template, (int)Math.Round(W * 4), (int)Math.Round(H * 4));
        for (int i = 0; i < cells.Count && i < s.photos.Count; i++)
        {
            var (x, y, w, h) = cells[i];
            var img = new Image { Stretch = Stretch.UniformToFill, Width = w / 4.0, Height = h / 4.0 };
            if (lib.Photo(s.photos[i]) is { } p) { var b = Thumbs.Get(lib, p, bm => img.Source = bm); if (b != null) img.Source = b; }
            bool sel = interactive && picked == (si, i);
            var cell = new Border { Child = img, ClipToBounds = true, Width = w / 4.0, Height = h / 4.0, BorderBrush = sel ? Ui.Accent : null, BorderThickness = new Thickness(sel ? 3 : 0) };
            Canvas.SetLeft(cell, x / 4.0); Canvas.SetTop(cell, y / 4.0);
            if (interactive) { int ci = i; cell.Cursor = new Cursor(StandardCursorType.Hand); cell.PointerPressed += (_, _) => Click(si, ci); }
            cv.Children.Add(cell);
        }
        if (interactive)
        {
            var fold = new Avalonia.Controls.Shapes.Line { StartPoint = new Point(W / 2, 0), EndPoint = new Point(W / 2, H), Stroke = new SolidColorBrush(Color.FromArgb(70, 128, 128, 128)), StrokeThickness = 1, StrokeDashArray = new Avalonia.Collections.AvaloniaList<double> { 4, 4 }, IsHitTestVisible = false };
            cv.Children.Add(fold);
        }
        return cv;
    }

    void Paint()
    {
        list.Children.Clear();
        for (int i = 0; i < d.spreads.Count; i++)
        {
            int k = i;
            var mini = Draw(i, 200, false);
            var card = new StackPanel { Spacing = 3 };
            card.Children.Add(new Border { Child = mini, BorderBrush = i == cur ? Ui.Accent : Ui.Line, BorderThickness = new Thickness(i == cur ? 2 : 1) });
            card.Children.Add(Ui.Label($"Spread {i + 1} · {d.spreads[i].photos.Count} photo{(d.spreads[i].photos.Count == 1 ? "" : "s")}", 10.5, Ui.Dim));
            card.Cursor = new Cursor(StandardCursorType.Hand);
            card.PointerPressed += (_, _) => Go(k);
            list.Children.Add(card);
        }
        stage.Children.Clear();
        photoBar.Children.Clear();
        if (d.spreads.Count == 0) { info.Text = L.T("The album is empty"); return; }
        cur = Math.Clamp(cur, 0, d.spreads.Count - 1);
        double bw = Math.Max(100, stageBox.Bounds.Width - 40), bh = Math.Max(60, stageBox.Bounds.Height - 40);
        double W = Math.Min(bw, bh * d.Aspect);
        var big = Draw(cur, W, true);
        Canvas.SetLeft(big, (stageBox.Bounds.Width - W) / 2); Canvas.SetTop(big, (stageBox.Bounds.Height - W / d.Aspect) / 2);
        stage.Children.Add(big);
        int total = d.spreads.Sum(s => s.photos.Count);
        info.Text = $"  Spread {cur + 1} of {d.spreads.Count} · {total} photos  ";
        if (picked != null)
        {
            photoBar.Children.Add(Ui.Button("◀ To Previous Spread", () => Move(-1)));
            photoBar.Children.Add(Ui.Button("To Next Spread ▶", () => Move(1)));
            photoBar.Children.Add(Ui.Button("Remove from Album", () => Remove()));
        }
    }

    async Task Export()
    {
        var dpi = await Dialogs.Choose("Export Spreads", "Print quality. Album printers usually ask for 300 dpi JPEGs, one file per spread.", "300 dpi (print)", "150 dpi (preview)", "Cancel");
        if (dpi == 2 || dpi < 0) return;
        var dest = await Dialogs.OpenFolder("Choose the folder for the spreads");
        if (dest == null) return;
        var S = AppState.Current; var (W, H) = Album.Pixels(d, dpi == 0 ? 300 : 150);
        var design = d; var spreads = d.spreads.ToList();
        string safe = string.Concat(d.name.Select(c => Path.GetInvalidFileNameChars().Contains(c) ? '_' : c)).Trim();
        if (safe == "") safe = "Album";
        S.SetBusy($"Exporting spread 0 of {spreads.Count}…");
        await Task.Run(() =>
        {
            for (int i = 0; i < spreads.Count; i++)
            {
                var img = Album.Render(design, spreads[i], W, H, (id, le) => RenderPhoto(lib, id, le));
                var bytes = Codec.EncodeJpeg(img, 95);
                File.WriteAllBytes(Path.Combine(dest, $"{safe} - spread {i + 1:00}.jpg"), bytes);
                int n = i + 1; Dispatcher.UIThread.Post(() => S.SetBusy($"Exporting spread {n} of {spreads.Count}…"));
            }
        });
        S.SetBusy(null); S.Flash($"Exported {spreads.Count} spreads at {W}×{H}"); Platform.Open(dest);
    }

    public static ImageF? RenderPhoto(Library lib, string id, int longEdge)
    {
        var p = lib.Photo(id); if (p == null) return null;
        var src = Codec.Decode(lib.PathFor(p), Math.Min(Math.Max(p.width, p.height), Math.Max(800, longEdge)));
        if (src == null) return null;
        double full = Math.Max(p.width, p.height);
        return Eng.Shared.Output(src, p.settings, new Eng.Options { FullScale = full > 0 ? Math.Min(1, src.Long / full) : 1, MaskDir = lib.MasksDir });
    }
}
