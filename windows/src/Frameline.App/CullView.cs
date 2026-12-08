using Avalonia.VisualTree;
using Avalonia.Styling;
using Avalonia.Platform.Storage;
using Avalonia.Controls.Primitives;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;

namespace Frameline.App;

/// AI Culling: the options, the run, and the results grouped by moment.
public sealed class CullView : Grid
{
    readonly AppState S = AppState.Current;
    readonly StackPanel left = new() { Margin = new Thickness(12) };
    readonly WrapPanel results = new() { Margin = new Thickness(8) };
    readonly StackPanel detail = new() { Margin = new Thickness(12) };
    readonly ProgressBar progress = new() { Minimum = 0, Maximum = 1, Height = 6, IsVisible = false };
    readonly TextBlock progressText = Ui.Label("", 11.5, Ui.Dim);
    string show = "cull-all";
    CancellationTokenSource? job;

    public static string IssueName(string i) => i switch
    {
        "blur" => "out of focus", "shake" => "camera shake", "eyes" => "closed eyes", "dark" => "too dark", "bright" => "too bright", "dupe" => "similar shot", _ => i,
    };

    public CullView()
    {
        ColumnDefinitions = new ColumnDefinitions("300,*,280");
        Background = Ui.Panel;
        var ls = new ScrollViewer { Content = left };
        Children.Add(ls);
        var center = new DockPanel { Background = Ui.Bg };
        var bar = new StackPanel { Margin = new Thickness(12, 8), Spacing = 4 };
        bar.Children.Add(progressText); bar.Children.Add(progress);
        DockPanel.SetDock(bar, Dock.Top); center.Children.Add(bar);
        center.Children.Add(new ScrollViewer { Content = results });
        Grid.SetColumn(center, 1); Children.Add(center);
        var rs = new ScrollViewer { Content = detail };
        Grid.SetColumn(rs, 2); Children.Add(rs);
        BuildLeft();
        PropertyChanged += (_, e) => { if (e.Property == IsVisibleProperty && IsVisible) { BuildLeft(); BuildResults(); BuildDetail(); } };
        S.LibraryChanged += () => { if (IsVisible && job == null) { BuildResults(); BuildDetail(); } };
        S.ActiveChanged += () => { if (IsVisible) BuildDetail(); };
    }

    CheckBox Opt(string text, string key, bool def)
    {
        var cb = new CheckBox { Content = text, IsChecked = Prefs.Bool("cull." + key, def), FontSize = 12 };
        cb.IsCheckedChanged += (_, _) => Prefs.Set("cull." + key, cb.IsChecked == true);
        left.Children.Add(cb); return cb;
    }

    void BuildLeft()
    {
        left.Children.Clear();
        left.Children.Add(Ui.Label("AI Cull", 18, Ui.Text, FontWeight.SemiBold));
        left.Children.Add(new TextBlock { Text = Ai.Instance != null ? "Finds blurry and shaken shots, closed eyes, exposure problems and the best of each burst. Runs on this computer: free, private, no internet." : "Finds blurry and shaken shots, exposure problems and the best of each burst. Runs on this computer: free, private, no internet.", FontSize = 11.5, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 10) });
        int inView = S.Visible().Count, selected = S.Selection.Count;
        string scope = Prefs.Str("cull.scope") ?? "view";
        if (selected == 0) scope = "view";
        var scopeBox = Ui.Combo(new[] { ("view", $"All photos in view ({inView})"), ("selected", $"Selected photos ({selected})") }, scope, v => Prefs.Set("cull.scope", v), 260);
        left.Children.Add(scopeBox);
        left.Children.Add(new TextBlock { Text = L.T("PICK"), FontSize = 11, Foreground = Ui.Dim, FontWeight = FontWeight.SemiBold, Margin = new Thickness(0, 12, 0, 2) });
        var pickBest = Opt("The best shot of each group of similar photos", "pickBest", true);
        var pickGood = Opt(Ai.Instance != null ? "Other sharp, well-exposed photos with eyes open" : "Other sharp, well-exposed photos", "pickGood", true);
        left.Children.Add(new TextBlock { Text = L.T("REJECT"), FontSize = 11, Foreground = Ui.Dim, FontWeight = FontWeight.SemiBold, Margin = new Thickness(0, 12, 0, 2) });
        var rBlur = Opt("Out of focus or shaken photos", "rejectBlur", true);
        var rEyes = Opt("Closed eyes", "rejectEyes", true); rEyes.IsVisible = Ai.Instance != null;
        var rDupe = Opt("Similar shots that are not the best", "rejectDupes", true);
        var rExp = Opt("Badly under- or over-exposed photos", "rejectExposure", false);
        left.Children.Add(new Border { Height = 8 });
        var stars = Opt("Also give star ratings (1–5) from the AI score", "stars", false);
        var keep = Opt("Keep flags and stars I already set myself", "keepManual", true);
        var strict = Ui.Combo(new[] { ("0", "Relaxed"), ("1", "Normal"), ("2", "Strict") }, ((int)Prefs.Num("cull.strict", 1)).ToString(), v => Prefs.Set("cull.strict", double.Parse(v)), 120);
        left.Children.Add(Ui.Row(Ui.Label("Strictness", 12, Ui.Dim), strict));
        var start = Ui.Button(job == null ? "Start Culling" : "Cancel", () =>
        {
            if (job != null) { job.Cancel(); return; }
            var o = new CullOptions
            {
                PickBest = pickBest.IsChecked == true, PickGoodSingles = pickGood.IsChecked == true, RejectBlur = rBlur.IsChecked == true, RejectEyes = rEyes.IsChecked == true,
                RejectDupes = rDupe.IsChecked == true, RejectExposure = rExp.IsChecked == true, StarsFromScore = stars.IsChecked == true, KeepManual = keep.IsChecked == true,
                Strictness = (int)Prefs.Num("cull.strict", 1),
            };
            var ids = (Prefs.Str("cull.scope") == "selected" && S.Selection.Count > 0 ? S.Selection.ToList() : S.Visible().Select(p => p.id).ToList());
            Run(ids, o);
        }, prominent: true);
        start.Margin = new Thickness(0, 12, 0, 0);
        left.Children.Add(start);
        left.Children.Add(new TextBlock { Text = "Nothing is deleted: rejected photos are only flagged, and you can change any decision.", FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 8) });

        var lib = S.Library; if (lib == null) return;
        int culled = lib.Photos.Count(p => p.cull != null);
        left.Children.Add(new TextBlock { Text = L.T("RESULTS"), FontSize = 11, Foreground = Ui.Dim, FontWeight = FontWeight.SemiBold, Margin = new Thickness(0, 12, 0, 2) });
        left.Children.Add(Ui.Label($"{culled} of {lib.Photos.Count} photos culled", 11.5));
        foreach (var (k, t) in new[] { ("cull-all", "All culled, best first"), ("cull-best", "Best shots"), ("picks", "Picks"), ("rejects", "Rejected"), ("cull-groups", "Similar groups"), ("cull-blur", "Out of focus"), ("cull-shake", "Camera shake"), ("cull-exposure", "Exposure problems"), ("cull-none", "Not culled yet") })
        {
            int n = Filtered(k).Count;
            var row = new DockPanel { Background = show == k ? Ui.AccentSoft : Brushes.Transparent, Height = 26, Cursor = new Cursor(StandardCursorType.Hand) };
            var c = Ui.Label(n.ToString(), 11, Ui.Dim); DockPanel.SetDock(c, Dock.Right); c.Margin = new Thickness(0, 0, 8, 0); row.Children.Add(c);
            var tl = Ui.Label(t, 12.5); tl.Margin = new Thickness(8, 0); row.Children.Add(tl);
            var key = k; row.PointerPressed += (_, _) => { show = key; BuildLeft(); BuildResults(); };
            left.Children.Add(row);
        }
        if (culled > 0)
        {
            var clear = Ui.Button("Clear AI results", () => { foreach (var p in lib.Photos) lib.Update(p.id, q => q.cull = null); S.Flash("Culling results cleared"); BuildLeft(); });
            clear.Margin = new Thickness(0, 10, 0, 0); left.Children.Add(clear);
        }
    }

    List<Photo> Filtered(string k)
    {
        var lib = S.Library; if (lib == null) return new();
        IEnumerable<Photo> q = lib.Photos;
        q = k switch
        {
            "cull-best" => q.Where(p => p.cull?.best == true),
            "picks" => q.Where(p => p.flag == 1),
            "rejects" => q.Where(p => p.flag == -1),
            "cull-groups" => q.Where(p => p.cull != null && p.cull.group > 0),
            "cull-blur" => q.Where(p => p.cull?.issues.Contains("blur") == true),
            "cull-shake" => q.Where(p => p.cull?.issues.Contains("shake") == true),
            "cull-eyes" => q.Where(p => p.cull?.issues.Contains("eyes") == true),
            "cull-exposure" => q.Where(p => p.cull != null && (p.cull.issues.Contains("dark") || p.cull.issues.Contains("bright"))),
            "cull-none" => q.Where(p => p.cull == null),
            "cull-all" => q.Where(p => p.cull != null),
            _ => q,
        };
        if (k == "cull-all") return q.OrderByDescending(p => p.cull!.score).ToList();
        return q.OrderBy(p => p.cull?.group ?? 0).ThenBy(p => p.captured).ToList();
    }

    void BuildResults()
    {
        results.Children.Clear();
        var lib = S.Library; if (lib == null) return;
        foreach (var p in Filtered(show).Take(600))
        {
            var img = new Image { Width = 170, Height = 120, Stretch = Stretch.Uniform };
            var b = Thumbs.Get(lib, p, x => img.Source = x); if (b != null) img.Source = b;
            var cap = p.cull == null ? "not culled" : $"{p.cull.score:F0}" + (p.cull.best ? " · best" : "") + (p.cull.group > 0 ? $" · group {p.cull.group}" : "");
            var st = new StackPanel(); st.Children.Add(img);
            var line = new DockPanel();
            var fl = Ui.Label(p.flag == 1 ? "⚑" : p.flag == -1 ? "✕" : "", 12, p.flag == 1 ? Ui.Pick : Ui.Reject); DockPanel.SetDock(fl, Dock.Right); line.Children.Add(fl);
            line.Children.Add(Ui.Label(cap, 11, Ui.Dim));
            st.Children.Add(line);
            var cell = new Border { Child = st, Padding = new Thickness(5), Margin = new Thickness(4), CornerRadius = new CornerRadius(10), Background = Ui.Card, BorderThickness = new Thickness(2), BorderBrush = p.id == S.ActiveID ? Ui.Accent : Brushes.Transparent, Opacity = p.flag == -1 ? 0.5 : 1, Cursor = new Cursor(StandardCursorType.Hand) };
            var id = p.id;
            cell.PointerPressed += (_, e) => { if (e.ClickCount == 2) { S.SetActive(id); S.Module = Module.Develop; return; } S.Selection.Clear(); S.Selection.Add(id); S.SetActive(id); BuildResults(); };
            results.Children.Add(cell);
        }
    }

    void BuildDetail()
    {
        detail.Children.Clear();
        var p = S.Active;
        if (p == null) { detail.Children.Add(Ui.Label("Click a photo to see what the AI found.", 12, Ui.Dim)); return; }
        detail.Children.Add(Ui.Label(p.DisplayName, 13, Ui.Text, FontWeight.SemiBold));
        detail.Children.Add(Ui.Row(Ui.Button("Pick (P)", () => S.SetFlag(1), prominent: p.flag == 1), Ui.Button("Reject (X)", () => S.SetFlag(-1)), Ui.Button("Edit", () => S.Module = Module.Develop)));
        if (p.cull is not { } c) { detail.Children.Add(new TextBlock { Text = "Not culled yet. Click Start Culling to let the AI look at it.", FontSize = 11.5, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap }); return; }
        detail.Children.Add(Ui.Row(Ui.Label($"{c.score:F0}", 30, Ui.Text, FontWeight.Bold), Ui.Label("/ 100", 12, Ui.Dim)));
        void line(string k, string v) { var d = new DockPanel(); var a = Ui.Label(k, 11.5, Ui.Dim); a.Width = 120; d.Children.Add(a); d.Children.Add(Ui.Label(v, 11.5)); detail.Children.Add(d); }
        line("Sharpness", $"{c.sharpness:F1}" + (c.faces > 0 ? $" (subject {c.subjectSharpness:F1})" : ""));
        line("Brightness", $"{c.brightness * 100:F0} %");
        line("Clipped", $"{c.clipped * 100:F1} %");
        line("Faces", c.faces == 0 ? "none" : $"{c.faces}" + (c.eyesClosed > 0 ? $", {c.eyesClosed} with closed eyes" : ""));
        line("Similar group", c.group > 0 ? $"#{c.group} ({c.groupSize} photos)" + (c.best ? " – best" : "") : "none");
        line("Problems", c.issues.Count == 0 ? "none" : string.Join(", ", c.issues.Select(IssueName)));
    }

    // MARK: running the culler
    public void Run(List<string> ids, CullOptions o, Action<string>? completion = null)
    {
        var lib = S.Library; if (lib == null || job != null) return;
        var photos = ids.Select(lib.Photo).Where(p => p != null).Select(p => p!).ToList();
        var seen = new HashSet<string>();
        var jobs = photos.Where(p => seen.Add(p.file)).Select(p => (p.id, p.file, path: lib.PathFor(p), date: p.captured)).ToList();
        if (jobs.Count == 0) return;
        var cts = new CancellationTokenSource(); job = cts;
        progress.IsVisible = true; progress.Value = 0; progressText.Text = $"Looking at {jobs.Count} photos…";
        BuildLeft();
        int total = jobs.Count, done = 0;
        Task.Run(() =>
        {
            var raws = new Culler.Raw?[total];
            try
            {
                Parallel.For(0, total, new ParallelOptions { CancellationToken = cts.Token, MaxDegreeOfParallelism = Math.Max(2, Environment.ProcessorCount - 1) }, i =>
                {
                    try { raws[i] = Culler.Analyze(jobs[i].path, jobs[i].date); } catch { }
                    int d = Interlocked.Increment(ref done);
                    if (d % 3 == 0 || d == total) Dispatcher.UIThread.Post(() => { progress.Value = (double)d / total; progressText.Text = $"Looking at photos… {d} of {total}"; });
                });
            }
            catch (OperationCanceledException) { }
            var order = Enumerable.Range(0, total).Where(i => raws[i] != null).ToList();
            var infos = cts.IsCancellationRequested ? new List<CullInfo>() : Culler.Finish(order.Select(i => raws[i]!).ToList(), o.Strictness);
            var byFile = new Dictionary<string, CullInfo>();
            for (int k = 0; k < order.Count && k < infos.Count; k++) byFile[jobs[order[k]].file] = infos[k];
            Dispatcher.UIThread.Post(() =>
            {
                job = null; progress.IsVisible = false; progressText.Text = "";
                if (cts.IsCancellationRequested) { S.Flash("Culling cancelled"); completion?.Invoke("Culling was cancelled."); BuildLeft(); return; }
                var summary = Apply(byFile, ids, o, total, total - order.Count);
                progressText.Text = summary;
                S.Flash(summary); completion?.Invoke(summary);
                BuildLeft(); BuildResults(); BuildDetail();
            });
        });
    }

    string Apply(Dictionary<string, CullInfo> byFile, List<string> ids, CullOptions o, int analysed, int failed)
    {
        var lib = S.Library!; var idSet = ids.ToHashSet();
        int offset = lib.Photos.Where(p => !idSet.Contains(p.id)).Select(p => p.cull?.group ?? 0).DefaultIfEmpty(0).Max();
        int picks = 0, rejects = 0, blur = 0, eyes = 0; var groups = new HashSet<int>();
        foreach (var id in ids)
        {
            var p = lib.Photo(id); if (p == null || !byFile.TryGetValue(p.file, out var info0)) continue;
            var info = SettingsJson.Decode<CullInfo>(SettingsJson.Encode(info0))!;
            if (info.group > 0) { info.group += offset; groups.Add(info.group); }
            if (info.issues.Contains("blur")) blur++;
            if (info.issues.Contains("eyes")) eyes++;
            var d = Culler.Decision(info, o);
            lib.Update(id, ph =>
            {
                ph.cull = info;
                if (d.flag is int f && !(o.KeepManual && ph.flag != 0)) ph.flag = f;
                if (d.stars is int s && !(o.KeepManual && ph.rating != 0)) ph.rating = s;
            });
            var fl = lib.Photo(id)?.flag; if (fl == 1) picks++; else if (fl == -1) rejects++;
        }
        lib.ScheduleSave();
        var parts = new List<string> { $"Culled {analysed - failed} photos", $"{picks} picks", $"{rejects} rejects" };
        if (groups.Count > 0) parts.Add($"{groups.Count} similar groups");
        if (blur > 0) parts.Add($"{blur} blurry");
        if (eyes > 0) parts.Add($"{eyes} closed eyes");
        if (failed > 0) parts.Add($"{failed} could not be read");
        return string.Join(" · ", parts);
    }
}
