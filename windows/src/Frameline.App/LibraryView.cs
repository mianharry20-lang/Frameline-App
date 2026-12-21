using Avalonia.VisualTree;
using Avalonia.Styling;
using Avalonia.Platform.Storage;
using Avalonia.Controls.Primitives;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Templates;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;

namespace Frameline.App;

/// Library module: sources on the left, a virtualised grid of photos, metadata and quick develop on the right.
public sealed class LibraryView : Grid
{
    bool showAllPeople;
    readonly AppState S = AppState.Current;
    readonly ListBox grid;
    readonly StackPanel sources = new() { Margin = new Thickness(0, 0, 0, 8) };
    readonly StackPanel right = new();
    readonly TextBlock status = Ui.Label("", 11.5, Ui.Dim);
    readonly TextBox search = new() { Watermark = "Search names, keywords, camera…", Width = 230, FontSize = 12 };
    double thumb = Prefs.Num("thumbSize", 190);
    int columns = 5;
    List<Photo> visible = new();
    string? anchor;

    public LibraryView()
    {
        ColumnDefinitions = new ColumnDefinitions("230,*,280");
        RowDefinitions = new RowDefinitions("Auto,*,Auto");
        Background = Ui.Panel;

        // left: sources
        var left = new ScrollViewer { Content = sources };
        Grid.SetRowSpan(left, 3); Children.Add(left);

        // top bar: filters
        var top = new WrapPanel { Margin = new Thickness(10, 8), Orientation = Orientation.Horizontal };
        search.TextChanged += (_, _) => { S.Filter.Text = search.Text ?? ""; Reload(); };
        top.Children.Add(search);
        top.Children.Add(Gap());
        var rating = Ui.Combo(new[] { ("0", "Any rating"), ("1", "★ or more"), ("2", "★★ or more"), ("3", "★★★ or more"), ("4", "★★★★ or more"), ("5", "★★★★★") }, "0", v => { S.Filter.MinRating = int.Parse(v); Reload(); }, 130);
        top.Children.Add(rating);
        var flag = Ui.Combo(new[] { ("0", "All flags"), ("1", "Picks"), ("2", "Unflagged"), ("3", "Hide rejected"), ("4", "Rejected") }, "0", v => { S.Filter.Flag = int.Parse(v); Reload(); }, 130);
        top.Children.Add(flag);
        var label = Ui.Combo(new[] { ("", "Any label"), ("red", "Red"), ("yellow", "Yellow"), ("green", "Green"), ("blue", "Blue"), ("purple", "Purple") }, "", v => { S.Filter.Label = v; Reload(); }, 130);
        top.Children.Add(label);
        top.Children.Add(Gap());
        var sort = Ui.Combo(new[] { ("Captured", "Capture time"), ("Imported", "Import time"), ("Name", "File name"), ("Rating", "Rating") }, S.Sort.ToString(), v => { S.Sort = Enum.Parse<SortOrder>(v); Reload(); }, 130);
        top.Children.Add(sort);
        var desc = new ToggleButton { Content = "↓", FontSize = 12, Margin = new Thickness(4, 0) };
        ToolTip.SetTip(desc, "Reverse order");
        desc.IsCheckedChanged += (_, _) => { S.SortDescending = desc.IsChecked == true; Reload(); };
        top.Children.Add(desc);
        Grid.SetColumn(top, 1); Children.Add(top);

        // grid of rows (virtualised)
        grid = new ListBox
        {
            Background = Ui.Bg, SelectionMode = SelectionMode.Single,
            ItemTemplate = new FuncDataTemplate<Photo[]>((row, _) => MakeRow(row), true),
        };
        grid.ItemsPanel = new FuncTemplate<Panel?>(() => new VirtualizingStackPanel());
        ScrollViewer.SetHorizontalScrollBarVisibility(grid, Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled);
        grid.Styles.Add(new Avalonia.Styling.Style(x => x.OfType<ListBoxItem>())
        {
            Setters = { new Avalonia.Styling.Setter(ListBoxItem.PaddingProperty, new Thickness(0)), new Avalonia.Styling.Setter(ListBoxItem.BackgroundProperty, Brushes.Transparent) }
        });
        grid.SizeChanged += (_, _) => { int c = Math.Max(1, (int)((grid.Bounds.Width - 20) / (thumb + 8))); if (c != columns) { columns = c; Rebuild(); } };
        DragDrop.SetAllowDrop(grid, true);
        grid.AddHandler(DragDrop.DropEvent, (_, e) =>
        {
            var files = e.DataTransfer.TryGetFiles()?.Select(f => f.TryGetLocalPath()).Where(p => p != null).Select(p => p!).ToList();
            if (files is { Count: > 0 }) S.ImportPaths(files);
        });
        Grid.SetColumn(grid, 1); Grid.SetRow(grid, 1); Children.Add(grid);

        // bottom bar
        var bottom = new DockPanel { Margin = new Thickness(10, 4), LastChildFill = true };
        var size = new Slider { Minimum = 110, Maximum = 360, Value = thumb, Width = 140 };
        size.PropertyChanged += (_, e) => { if (e.Property != Slider.ValueProperty) return; thumb = size.Value; Prefs.Set("thumbSize", thumb); columns = Math.Max(1, (int)((grid.Bounds.Width - 20) / (thumb + 8))); Rebuild(); };
        var sz = Ui.Row(Ui.Label("Size", 11, Ui.Dim), size);
        DockPanel.SetDock(sz, Dock.Right); bottom.Children.Add(sz);
        bottom.Children.Add(status);
        Grid.SetColumn(bottom, 1); Grid.SetRow(bottom, 2); Children.Add(bottom);

        // right: info, quick develop, keywords
        var rs = new ScrollViewer { Content = right };
        Grid.SetColumn(rs, 2); Grid.SetRowSpan(rs, 3); Children.Add(rs);

        S.LibraryChanged += () => { if (IsVisible) Reload(); };
        S.ActiveChanged += () => { if (IsVisible) { RefreshSelection(); BuildRight(); } };
        PropertyChanged += (_, e) => { if (e.Property == IsVisibleProperty && IsVisible) Reload(); };
        Reload();
    }

    static Control Gap() => new Border { Width = 10 };

    // MARK: sources
    void BuildSources()
    {
        sources.Children.Clear();
        var lib = S.Library; if (lib == null) return;
        void header(string t) => sources.Children.Add(new TextBlock { Text = t, FontSize = 11, Foreground = Ui.Dim, FontWeight = FontWeight.SemiBold, Margin = new Thickness(12, 14, 0, 4) });
        void item(string key, string title, int count)
        {
            bool on = S.Filter.Source == key;
            var row = new DockPanel { Background = on ? Ui.AccentSoft : Brushes.Transparent, Height = 26, Cursor = new Cursor(StandardCursorType.Hand) };
            var c = Ui.Label(count.ToString(), 11, Ui.Dim); c.Margin = new Thickness(0, 0, 12, 0);
            DockPanel.SetDock(c, Dock.Right); row.Children.Add(c);
            var t = Ui.Label(title, 12.5); t.Margin = new Thickness(16, 0, 0, 0); row.Children.Add(t);
            row.PointerPressed += (_, _) => { S.Filter.Source = key; Reload(); };
            if (lib.Collections.FirstOrDefault(x => x.id == key) is { } col)
            {
                var menu = new ContextMenu();
                menu.Items.Add(MenuItem("Add Selected Photos", () => { col.photoIDs = col.photoIDs.Concat(S.Targets).Distinct().ToList(); lib.NotifyChanged(); }));
                menu.Items.Add(MenuItem("Remove Selected Photos", () => { var t2 = S.Targets.ToHashSet(); col.photoIDs.RemoveAll(t2.Contains); lib.NotifyChanged(); }));
                menu.Items.Add(MenuItem("Rename…", async () => { var n = await Dialogs.Prompt("Rename Collection", "New name", col.name); if (n != null) { col.name = n; lib.NotifyChanged(); } }));
                menu.Items.Add(MenuItem("Delete Collection", () => { lib.Collections.Remove(col); if (S.Filter.Source == col.id) S.Filter.Source = "all"; lib.NotifyChanged(); }));
                row.ContextMenu = menu;
            }
            sources.Children.Add(row);
        }
        header("CATALOG");
        item("all", "All Photographs", lib.Photos.Count);
        item("last", "Previous Import", S.Count("last"));
        item("picks", "Picks", S.Count("picks"));
        item("rejects", "Rejected", S.Count("rejects"));
        item("edited", "Edited", S.Count("edited"));
        item("raw", "RAW Files", S.Count("raw"));
        item("vc", "Virtual Copies", S.Count("vc"));
        if (lib.Photos.Any(p => p.cull != null))
        {
            header("AI CULLING");
            item("cull-best", "Best of Each Moment", S.Count("cull-best"));
            item("cull-keep", "Keepers", S.Count("cull-keep"));
            item("cull-issues", "Has Problems", S.Count("cull-issues"));
        }
        header("PEOPLE");
        if (Ai.Instance != null)
        {
            var allPeople = lib.People.Select(pp => (pp, n: FaceGroups.PhotosOf(lib, pp.id).Count())).Where(x => x.n > 0).OrderByDescending(x => x.n).ToList();
            // people seen in one photo only are usually guests in the background: listed only when asked
            var people = showAllPeople ? allPeople : allPeople.Where(x => x.n >= 2 || !x.pp.name.StartsWith("Person ")).ToList();
            if (allPeople.Count > 0)
                sources.Children.Add(new TextBlock { Text = "Each face is a person Bildfang found. Right-click to name, merge or fix.", FontSize = 10.5, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(16, 0, 10, 4) });
            foreach (var (pp, n) in people.Take(60))
            {
                string key = "person:" + pp.id;
                item(key, pp.name, n);
                var row = (Control)sources.Children[^1];
                if (row is DockPanel dp && dp.Children.Count >= 2 && dp.Children[^1] is TextBlock tt)
                {
                    tt.Margin = new Thickness(6, 0, 0, 0);
                    var face = PersonFaces.View(lib, pp.id);
                    face.Margin = new Thickness(14, 0, 0, 0);
                    DockPanel.SetDock(face, Dock.Left);
                    dp.Children.Insert(dp.Children.Count - 1, face);
                }
                var menu = new ContextMenu();
                var person = pp;
                menu.Items.Add(MenuItem("Rename…", async () => { var nn = await Dialogs.Prompt("Name this person", "Name (e.g. Bride, Groom, Ali)", person.name); if (!string.IsNullOrWhiteSpace(nn)) { person.name = nn.Trim(); lib.NotifyChanged(); } }));
                var merge = new MenuItem { Header = "Same person as…" };
                foreach (var (other, _) in people.Where(x => x.pp.id != person.id).Take(30))
                {
                    var o = other;
                    merge.Items.Add(MenuItem(o.name, () => { FaceGroups.Merge(lib, person.id, o.id); if (S.Filter.Source == key) S.Filter.Source = "person:" + o.id; lib.NotifyChanged(); }));
                }
                if (merge.Items.Count > 0) menu.Items.Add(merge);
                menu.Items.Add(MenuItem("Not this person in the selected photos", () => { foreach (var id in S.Targets) lib.Update(id, q => FaceGroups.Remove(q, person.id)); lib.NotifyChanged(); }));
                menu.Items.Add(MenuItem("Make a Collection of these photos", () => { lib.Collections.Add(new PhotoCollection { name = person.name, photoIDs = FaceGroups.PhotosOf(lib, person.id).Select(x => x.id).ToList() }); lib.NotifyChanged(); }));
                row.ContextMenu = menu;
            }
            if (allPeople.Count > people.Count || showAllPeople)
            {
                var more = new TextBlock { Text = showAllPeople ? "Show main people only" : $"Show {allPeople.Count - people.Count} more (seen once)", FontSize = 11, Foreground = Ui.Accent, Margin = new Thickness(16, 2, 8, 2), Cursor = new Cursor(StandardCursorType.Hand) };
                more.PointerPressed += (_, _) => { showAllPeople = !showAllPeople; Reload(); };
                sources.Children.Add(more);
            }
            int unscanned = lib.Photos.Count(p => p.faces == null);
            var find = Ui.Button(unscanned > 0 ? $"Find People ({unscanned} new photos)" : "Find People", () => S.FindPeopleInLibrary());
            ToolTip.SetTip(find, "On-device AI groups the faces in your photos into people. Right-click a person to name them.");
            find.Margin = new Thickness(12, 6, 12, 0); find.FontSize = 11;
            sources.Children.Add(find);
        }
        else sources.Children.Add(new TextBlock { Text = "Needs the AI models.", FontSize = 11, Foreground = Ui.Dim, Margin = new Thickness(16, 0, 8, 0) });

        header("COLLECTIONS");
        foreach (var c in lib.Collections.OrderBy(c => c.name)) item(c.id, c.name, c.photoIDs.Count(id => lib.Photo(id) != null));
        var add = Ui.Button("+ New Collection (with selected)", async () =>
        {
            var n = await Dialogs.Prompt("New Collection", "Name of the collection"); if (n == null) return;
            var c = new PhotoCollection { name = n, photoIDs = S.Targets.ToList() };
            lib.Collections.Add(c); lib.NotifyChanged();
        });
        add.Margin = new Thickness(12, 6, 12, 0); add.FontSize = 11;
        sources.Children.Add(add);
        var gal = Ui.Button("Client Gallery (with selected)…", () => _ = ProofingDialog.Show());
        ToolTip.SetTip(gal, "A page your client opens on any phone to heart the photos they want – no internet or account needed.");
        gal.Margin = new Thickness(12, 4, 12, 0); gal.FontSize = 11;
        sources.Children.Add(gal);
        var picks = Ui.Button("Import Client Picks…", () => _ = ProofingDialog.ImportPicks());
        picks.Margin = new Thickness(12, 4, 12, 0); picks.FontSize = 11;
        sources.Children.Add(picks);

        header("ALBUMS");
        foreach (var al in Album.List(lib))
        {
            var row = new DockPanel { Height = 24, Cursor = new Cursor(StandardCursorType.Hand), Background = Brushes.Transparent };
            var c = Ui.Label($"{al.spreads.Count} spreads", 11, Ui.Dim); c.Margin = new Thickness(0, 0, 12, 0);
            DockPanel.SetDock(c, Dock.Right); row.Children.Add(c);
            var t = Ui.Label(al.name, 12); t.Margin = new Thickness(16, 0, 0, 0); row.Children.Add(t);
            var a = al;
            row.PointerPressed += (_, e) => { if (e.GetCurrentPoint(row).Properties.IsLeftButtonPressed) AlbumWindow.Open(existing: a); };
            var menu = new ContextMenu();
            menu.Items.Add(MenuItem("Open", () => AlbumWindow.Open(existing: a)));
            menu.Items.Add(MenuItem("Delete Album", async () =>
            {
                if (await Dialogs.Choose("Delete Album", $"Delete the album “{a.name}”? Your photos stay in the library.", "Delete", "Cancel") == 0) { Album.Delete(lib, a); Reload(); }
            }));
            row.ContextMenu = menu;
            sources.Children.Add(row);
        }
        var newAlbum = Ui.Button("+ New Album (with selected)", () => { AlbumWindow.Open(); Reload(); });
        ToolTip.SetTip(newAlbum, "Lays the selected photos out on album spreads automatically. Swap photos, try other layouts, export for print.");
        newAlbum.Margin = new Thickness(12, 6, 12, 0); newAlbum.FontSize = 11;
        sources.Children.Add(newAlbum);

        header("KEYWORDS");
        var words = lib.Photos.SelectMany(p => p.keywords).GroupBy(k => k).OrderBy(g => g.Key).ToList();
        if (words.Count == 0) sources.Children.Add(new TextBlock { Text = "No keywords yet. Add them on the right.", FontSize = 11, Foreground = Ui.Dim, Margin = new Thickness(16, 0, 8, 0), TextWrapping = TextWrapping.Wrap });
        foreach (var g in words)
        {
            bool on = S.Filter.Keyword == g.Key;
            var row = new DockPanel { Background = on ? Ui.AccentSoft : Brushes.Transparent, Height = 24, Cursor = new Cursor(StandardCursorType.Hand) };
            var c = Ui.Label(g.Count().ToString(), 11, Ui.Dim); c.Margin = new Thickness(0, 0, 12, 0);
            DockPanel.SetDock(c, Dock.Right); row.Children.Add(c);
            var t = Ui.Label(g.Key, 12); t.Margin = new Thickness(16, 0, 0, 0); row.Children.Add(t);
            string k = g.Key;
            row.PointerPressed += (_, _) => { S.Filter.Keyword = S.Filter.Keyword == k ? "" : k; Reload(); };
            sources.Children.Add(row);
        }

        header("LIBRARY");
        sources.Children.Add(new TextBlock { Text = lib.Root, FontSize = 10.5, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(16, 0, 8, 4) });
        var b1 = Ui.Button("Show in Explorer", () => Platform.Open(lib.Root)); b1.FontSize = 11; b1.Margin = new Thickness(12, 2, 0, 2);
        var b2 = Ui.Button("Change Location…", () => _ = MainWindow.Instance.ChooseLibrary()); b2.FontSize = 11; b2.Margin = new Thickness(12, 2, 0, 2);
        sources.Children.Add(b1); sources.Children.Add(b2);
    }

    static MenuItem MenuItem(string t, Action a) { var m = new MenuItem { Header = t }; m.Click += (_, _) => a(); return m; }

    // MARK: grid
    public void Reload()
    {
        visible = S.Visible();
        BuildSources();
        Rebuild();
        BuildRight();
    }

    void Rebuild()
    {
        var rows = new List<Photo[]>();
        for (int i = 0; i < visible.Count; i += columns) rows.Add(visible.Skip(i).Take(columns).ToArray());
        grid.ItemsSource = rows;
        var lib = S.Library;
        status.Text = lib == null ? "" : $"{visible.Count} of {lib.Photos.Count} photos" + (S.Selection.Count > 1 ? $" · {S.Selection.Count} selected" : "");
        if (visible.Count == 0 && lib != null)
        {
            grid.ItemsSource = null;
        }
        empty ??= MakeEmpty();
        empty.IsVisible = visible.Count == 0;
    }

    Control? empty;
    Control MakeEmpty()
    {
        var p = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Spacing = 10 };
        p.Children.Add(Ui.Label("No photos here", 18, Ui.Dim));
        p.Children.Add(new TextBlock { Text = "Import photos, or drag them onto this window.", Foreground = Ui.Dim, HorizontalAlignment = HorizontalAlignment.Center });
        var r = Ui.Row(Ui.Button("Import Photos…", () => _ = ImportDialog(), prominent: true), Ui.Button("Clear Filter", () => { S.Filter = new LibraryFilter(); search.Text = ""; Reload(); }));
        r.HorizontalAlignment = HorizontalAlignment.Center;
        p.Children.Add(r);
        Grid.SetColumn(p, 1); Grid.SetRow(p, 1); Children.Add(p);
        return p;
    }

    readonly Dictionary<string, Border> cells = new();
    Control MakeRow(Photo[] row)
    {
        var sp = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(8, 4) };
        foreach (var p in row) sp.Children.Add(MakeCell(p));
        return sp;
    }

    Control MakeCell(Photo p)
    {
        var lib = S.Library!;
        var img = new Image { Stretch = Stretch.Uniform, Width = thumb - 12, Height = thumb - 40 };
        var bmp = Thumbs.Get(lib, p, b => img.Source = b);
        if (bmp != null) img.Source = bmp;
        var stars = Ui.Label(p.rating > 0 ? new string('★', p.rating) : "", 11, Ui.Gold);
        var name = Ui.Label(p.DisplayName, 11, Ui.Dim); name.MaxWidth = thumb - 70;
        var badges = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, HorizontalAlignment = HorizontalAlignment.Right };
        if (p.flag == 1) badges.Children.Add(Ui.Label("⚑", 12, Ui.Pick));
        if (p.flag == -1) badges.Children.Add(Ui.Label("✕", 12, Ui.Reject));
        if (p.Edited) badges.Children.Add(Ui.Label("±", 12, Ui.Dim));
        if (p.isRaw) badges.Children.Add(Ui.Label("RAW", 9, Ui.Dim, FontWeight.Bold));
        if (p.cull?.best == true) badges.Children.Add(Ui.Label("◆", 11, Ui.Accent));
        if (p.label != "") badges.Children.Add(new Border { Width = 9, Height = 9, CornerRadius = new CornerRadius(5), Background = LabelBrush(p.label), VerticalAlignment = VerticalAlignment.Center });
        var info = new DockPanel { Margin = new Thickness(4, 2, 4, 0) };
        DockPanel.SetDock(badges, Dock.Right); info.Children.Add(badges);
        var left = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 }; left.Children.Add(stars); left.Children.Add(name);
        info.Children.Add(left);
        var stack = new StackPanel(); stack.Children.Add(img); stack.Children.Add(info);
        var cell = new Border
        {
            Width = thumb, Height = thumb, Padding = new Thickness(6), CornerRadius = new CornerRadius(10), Child = stack,
            Background = Ui.Card, BorderThickness = new Thickness(2), Opacity = p.flag == -1 ? 0.45 : 1,
        };
        cells[p.id] = cell;
        Style(cell, p.id);
        cell.PointerPressed += (_, e) =>
        {
            var pt = e.GetCurrentPoint(cell);
            if (pt.Properties.IsRightButtonPressed) { if (!S.Selection.Contains(p.id)) { S.Selection.Clear(); S.Selection.Add(p.id); S.SetActive(p.id); RefreshSelection(); } return; }
            if (e.ClickCount == 2) { S.SetActive(p.id); S.Module = Module.Develop; return; }
            Click(p.id, e.KeyModifiers);
        };
        cell.ContextMenu = MakeMenu(p);
        return cell;
    }

    public static IBrush LabelBrush(string l) => l switch
    {
        "red" => Brushes.IndianRed, "yellow" => Brushes.Gold, "green" => Brushes.MediumSeaGreen, "blue" => Brushes.CornflowerBlue, "purple" => Brushes.MediumPurple, _ => Brushes.Transparent,
    };

    void Style(Border cell, string id)
    {
        bool active = id == S.ActiveID, sel = S.Selection.Contains(id);
        cell.BorderBrush = active ? Ui.Accent : sel ? Ui.Accent2 : Brushes.Transparent;
        cell.Background = active || sel ? Ui.CardSelected : Ui.Card;
    }
    void RefreshSelection()
    {
        foreach (var (id, c) in cells.ToList()) { if (TopLevel.GetTopLevel(c) == null) { cells.Remove(id); continue; } Style(c, id); }
        var lib = S.Library;
        if (lib != null) status.Text = $"{visible.Count} of {lib.Photos.Count} photos" + (S.Selection.Count > 1 ? $" · {S.Selection.Count} selected" : "");
    }

    void Click(string id, KeyModifiers mods)
    {
        if (mods.HasFlag(KeyModifiers.Shift) && anchor != null)
        {
            int a = visible.FindIndex(p => p.id == anchor), b = visible.FindIndex(p => p.id == id);
            if (a >= 0 && b >= 0) { S.Selection.Clear(); for (int i = Math.Min(a, b); i <= Math.Max(a, b); i++) S.Selection.Add(visible[i].id); }
        }
        else if (mods.HasFlag(KeyModifiers.Control))
        {
            if (S.Selection.Count == 0 && S.ActiveID != null) S.Selection.Add(S.ActiveID);
            if (!S.Selection.Add(id)) S.Selection.Remove(id);
            anchor = id;
        }
        else { S.Selection.Clear(); S.Selection.Add(id); anchor = id; }
        S.SetActive(id);
        RefreshSelection(); BuildRight();
    }

    public void SelectAll() { S.Selection = visible.Select(p => p.id).ToHashSet(); RefreshSelection(); BuildRight(); }
    public void SelectNone() { S.Selection.Clear(); RefreshSelection(); BuildRight(); }

    ContextMenu MakeMenu(Photo p)
    {
        var m = new ContextMenu();
        m.Items.Add(MenuItem("Edit in Develop", () => { S.SetActive(p.id); S.Module = Module.Develop; }));
        var flag = new MenuItem { Header = "Flag" };
        flag.Items.Add(MenuItem("Pick (P)", () => S.SetFlag(1))); flag.Items.Add(MenuItem("Reject (X)", () => S.SetFlag(-1))); flag.Items.Add(MenuItem("Unflag (U)", () => S.SetFlag(0)));
        m.Items.Add(flag);
        var rate = new MenuItem { Header = "Rating" };
        for (int i = 0; i <= 5; i++) { int r = i; rate.Items.Add(MenuItem(i == 0 ? "None (0)" : new string('★', i) + $" ({i})", () => S.SetRating(r))); }
        m.Items.Add(rate);
        var lab = new MenuItem { Header = "Colour Label" };
        foreach (var (k, t) in new[] { ("red", "Red (6)"), ("yellow", "Yellow (7)"), ("green", "Green (8)"), ("blue", "Blue (9)"), ("purple", "Purple") }) lab.Items.Add(MenuItem(t, () => S.SetLabel(k)));
        m.Items.Add(lab);
        m.Items.Add(new Separator());
        m.Items.Add(PresetMenu());
        m.Items.Add(MenuItem("Auto Tone", () => S.AutoTone()));
        m.Items.Add(MenuItem("Night Mode (noise reduction)", () => S.NightMode()));
        m.Items.Add(MenuItem("Balance Tone", () => S.BalanceTone()));
        if (Ai.Instance != null) m.Items.Add(MenuItem("Portrait Retouch…", () => _ = RetouchDialog.Show()));
        m.Items.Add(MenuItem("Multi-Camera Sync…", () => _ = CameraSyncDialog.Show()));
        m.Items.Add(MenuItem("Client Gallery…", () => _ = ProofingDialog.Show()));
        m.Items.Add(MenuItem("Make Album…", () => { AlbumWindow.Open(); Reload(); }));
        m.Items.Add(MenuItem("Copy Settings…", async () => { var g = await Dialogs.Groups("Copy Settings", "Copy"); if (g != null) S.CopySettings(g.Value.groups); }));
        m.Items.Add(MenuItem("Paste Settings", () => S.PasteSettings()));
        m.Items.Add(MenuItem("Sync Settings…", async () => { var g = await Dialogs.Groups("Sync Settings from the active photo", "Synchronize"); if (g != null) S.SyncSettings(g.Value.groups); }));
        m.Items.Add(MenuItem("Reset Settings", () => S.ResetSettings()));
        m.Items.Add(new Separator());
        m.Items.Add(MenuItem("AI Cull Selected…", () => { Prefs.Set("cull.scope", "selected"); S.Module = Module.Cull; }));
        if (p.cull != null) m.Items.Add(MenuItem("Clear AI Cull Results", () => { foreach (var id in S.Targets) S.Library!.Update(id, q => q.cull = null); }));
        m.Items.Add(MenuItem("Create Virtual Copy", () => { S.SetActive(p.id); S.VirtualCopy(); }));
        m.Items.Add(MenuItem("Show in Explorer", () => Platform.Reveal(S.Library!.PathFor(p))));
        m.Items.Add(new Separator());
        m.Items.Add(MenuItem("Export…", () => _ = ExportDialog.Show()));
        m.Items.Add(MenuItem("Remove…", () => _ = MainWindow.Instance.RemoveSelected()));
        return m;
    }

    MenuItem PresetMenu()
    {
        var root = new MenuItem { Header = "Apply Preset" };
        foreach (var (top, items) in PresetTree.Build(S.Library))
        {
            var t = new MenuItem { Header = top };
            foreach (var (sub, list) in items)
            {
                var parent = t;
                if (sub != null) { parent = new MenuItem { Header = sub }; t.Items.Add(parent); }
                foreach (var it in list) { var it2 = it; parent.Items.Add(MenuItem(it.Name, () => S.ApplyPreset(it2.Dict, it2.Name, it2.Look))); }
            }
            root.Items.Add(t);
        }
        root.Items.Add(new Separator());
        root.Items.Add(MenuItem("Install Presets…", () => _ = MainWindow.Instance.InstallPresets()));
        return root;
    }

    // MARK: right panel
    TextBox? caption;
    void BuildRight()
    {
        right.Children.Clear();
        var p = S.Active;
        var info = new Section("Photo");
        right.Children.Add(info);
        if (p == null) { info.Add(Ui.Label("No photo selected", 11.5, Ui.Dim)); return; }
        void line(string k, string v) { if (string.IsNullOrEmpty(v)) return; var d = new DockPanel(); var a = Ui.Label(k, 11, Ui.Dim); a.Width = 80; d.Children.Add(a); d.Children.Add(Ui.Label(v, 11.5)); info.Add(d); }
        line("File", p.DisplayName);
        line("Size", p.width > 0 ? $"{p.width} × {p.height}" : "");
        line("Captured", p.captured.ToLocalTime().ToString("g"));
        line("Camera", p.exif.camera);
        line("Lens", p.exif.lens);
        line("Exposure", p.exif.Summary);
        var flags = Ui.Row(
            Ui.Button("⚑ Pick", () => S.SetFlag(1)), Ui.Button("✕ Reject", () => S.SetFlag(-1)), Ui.Button("Unflag", () => S.SetFlag(0)));
        info.Add(flags);
        var stars = new StackPanel { Orientation = Orientation.Horizontal };
        for (int i = 1; i <= 5; i++) { int r = i; var b = new Button { Content = i <= p.rating ? "★" : "☆", FontSize = 15, Padding = new Thickness(4, 0), Background = Brushes.Transparent, Foreground = Ui.Gold }; b.Click += (_, _) => S.SetRating(p.rating == r ? 0 : r); stars.Children.Add(b); }
        info.Add(stars);
        if (p.cull is { } c)
        {
            var txt = $"AI score {c.score:F0}" + (c.best ? " · best of its moment" : "") + (c.issues.Count > 0 ? " · " + string.Join(", ", c.issues.Select(CullView.IssueName)) : "");
            info.Add(new TextBlock { Text = txt, FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4) });
        }

        var qd = new Section("Quick Develop");
        right.Children.Add(qd);
        qd.Add(Ui.Row(Ui.Button("Auto Tone", () => S.AutoTone()), Ui.Button("Balance", () => S.BalanceTone()), Ui.Button("B&W", () => S.Apply(S.Targets, "Black & White", s => { s.bw = !s.bw; return s; }))));
        void quick(string name, Func<DevelopSettings, double, DevelopSettings> step, double small, double big)
        {
            var d = new DockPanel { Margin = new Thickness(0, 1) };
            var l = Ui.Label(name, 11.5, Ui.Dim); l.Width = 80; d.Children.Add(l);
            foreach (var (t, v) in new[] { ("◀◀", -big), ("◀", -small), ("▶", small), ("▶▶", big) })
            {
                var b = new Button { Content = t, FontSize = 10, Padding = new Thickness(6, 2), Margin = new Thickness(2, 0) };
                double vv = v; b.Click += (_, _) => S.Apply(S.Targets, "Quick " + name, s => step(s, vv));
                d.Children.Add(b);
            }
            qd.Add(d);
        }
        quick("Exposure", (s, v) => { s.exposure = Math.Clamp(s.exposure + v, -5, 5); return s; }, 1.0 / 3, 1);
        quick("Contrast", (s, v) => { s.contrast = Math.Clamp(s.contrast + v, -100, 100); return s; }, 5, 20);
        quick("Highlights", (s, v) => { s.highlights = Math.Clamp(s.highlights + v, -100, 100); return s; }, 5, 20);
        quick("Shadows", (s, v) => { s.shadows = Math.Clamp(s.shadows + v, -100, 100); return s; }, 5, 20);
        quick("Temp", (s, v) => { s.temp = Math.Clamp(s.temp + v, -100, 100); return s; }, 5, 20);
        quick("Vibrance", (s, v) => { s.vibrance = Math.Clamp(s.vibrance + v, -100, 100); return s; }, 5, 20);
        qd.Add(Ui.Row(Ui.Button("Copy…", async () => { var g = await Dialogs.Groups("Copy Settings", "Copy"); if (g != null) S.CopySettings(g.Value.groups); }), Ui.Button("Paste", () => S.PasteSettings()), Ui.Button("Previous", () => S.ApplyPrevious()), Ui.Button("Reset", () => S.ResetSettings())));
        if (S.Selection.Count > 1)
            qd.Add(Ui.Button($"Sync Settings to {S.Selection.Count - 1} photos…", async () => { var g = await Dialogs.Groups("Sync Settings from the active photo", "Synchronize"); if (g != null) S.SyncSettings(g.Value.groups); }));

        var kw = new Section("Keywords");
        right.Children.Add(kw);
        var wrap = new WrapPanel();
        foreach (var k in p.keywords)
        {
            var chip = new Button { Content = k + "  ✕", FontSize = 11, Padding = new Thickness(8, 2), Margin = new Thickness(0, 2, 4, 2) };
            string kk = k; chip.Click += (_, _) => S.RemoveKeyword(kk);
            ToolTip.SetTip(chip, "Remove keyword");
            wrap.Children.Add(chip);
        }
        if (p.keywords.Count == 0) wrap.Children.Add(Ui.Label("No keywords", 11, Ui.Dim));
        kw.Add(wrap);
        var add = new TextBox { Watermark = "Add keywords, separated by commas", FontSize = 11.5, Margin = new Thickness(0, 4) };
        add.KeyDown += (_, e) => { if (e.Key == Key.Enter && !string.IsNullOrWhiteSpace(add.Text)) { S.AddKeywords(add.Text.Split(',')); add.Text = ""; } };
        kw.Add(add);

        var cap = new Section("Caption");
        right.Children.Add(cap);
        caption = new TextBox { Text = p.caption, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 70, FontSize = 11.5 };
        string pid = p.id;
        caption.LostFocus += (_, _) => { var t = caption.Text ?? ""; var ph = S.Library?.Photo(pid); if (ph != null && ph.caption != t) S.Library!.Update(pid, q => q.caption = t); };
        cap.Add(caption);
    }

    public async Task ImportDialog()
    {
        if (S.Library == null) { await MainWindow.Instance.ChooseLibrary(); if (S.Library == null) return; }
        int c;
        while (true)
        {
            bool cp = AppState.ImportCopies;
            string how = cp ? "The photos are COPIED into your Bildfang library (uses space on this computer)."
                            : "The photos are NOT copied: Bildfang edits them where they are (NAS / external disk) and saves only the edits. Keep that folder connected while you work.";
            c = await Dialogs.Choose("Add Photos", "Add single photos, or whole folders (with the folders inside them)?\n\n" + how,
                "Choose Photos…", "Choose Folders…", cp ? "Copying: ON (turn off)" : "Copying: OFF (turn on)", "Cancel");
            if (c != 2) break;
            AppState.ImportCopies = !cp;
        }
        List<string> paths = c switch
        {
            0 => await Dialogs.OpenFiles("Choose photos to import", true, ("Photos", Codec.RawExtensions.Concat(Codec.BitmapExtensions).ToArray()), ("All files", new[] { "*" })),
            1 => await Dialogs.OpenFolders("Choose folders to import"),
            _ => new(),
        };
        if (paths.Count > 0) S.ImportPaths(paths);
    }
}

/// Presets grouped for menus and the Develop tree: category → optional sub-folder → presets.
public static class PresetTree
{
    public sealed record Item(string Name, JsonObjectRef Ref, bool Look, string? UserID)
    {
        public System.Text.Json.Nodes.JsonObject Dict => Ref.Get();
    }
    public sealed record JsonObjectRef(Func<System.Text.Json.Nodes.JsonObject> Get);

    public static List<(string top, List<(string? sub, List<Item> items)>)> Build(Library? lib)
    {
        var all = new List<(string folder, Item item)>();
        foreach (var b in Presets.Builtin) { var bb = b; all.Add((b.Folder, new Item(b.Name, new JsonObjectRef(() => bb.Dict), true, null))); }
        if (lib != null) foreach (var u in lib.Presets) { var uu = u; all.Add((u.folder, new Item(u.name, new JsonObjectRef(() => uu.Dict), false, u.id))); }
        var tops = Presets.SortTops(all.Select(a => Presets.Split(a.folder).top).Distinct());
        var result = new List<(string, List<(string?, List<Item>)>)>();
        foreach (var t in tops)
        {
            var inTop = all.Where(a => Presets.Split(a.folder).top == t).ToList();
            var subs = inTop.GroupBy(a => Presets.Split(a.folder).sub).OrderBy(g => g.Key == null ? "" : g.Key)
                .Select(g => (g.Key, g.Select(x => x.item).ToList())).ToList();
            result.Add((t, subs));
        }
        return result;
    }
}
