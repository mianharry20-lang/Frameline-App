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

namespace Frameline.App;

/// Develop module: presets / snapshots / history on the left, the photo in the middle, the panels on the right.
public sealed class DevelopView : Grid
{
    readonly AppState S = AppState.Current;
    public readonly PhotoCanvas Canvas = new();
    readonly List<FSlider> sliders = new();
    readonly List<Action> refreshers = new();
    readonly StackPanel left = new(), toolPanel = new(), filmstrip = new() { Orientation = Orientation.Horizontal, Spacing = 4, Margin = new Thickness(6, 4) };
    readonly StackPanel presetsBody = new(), snapshotsBody = new(), historyBody = new();
    readonly WrapPanel toolbar = new() { Margin = new Thickness(8, 6) };
    readonly TextBlock balanceNote = Ui.Label("", 11, Ui.Dim);
    int curveChannel, mixerMode, gradeRegion;

    public DevelopView()
    {
        ColumnDefinitions = new ColumnDefinitions("240,*,330");
        RowDefinitions = new RowDefinitions("Auto,*,Auto");
        Background = Ui.Panel;

        // left: presets, snapshots, history
        left.Children.Add(new Section("Presets", accessory: new StackPanel()) { });
        var presets = (Section)left.Children[0];
        presets.Add(presetsBody);
        var snaps = new Section("Snapshots"); snaps.Add(snapshotsBody); left.Children.Add(snaps);
        var hist = new Section("History"); hist.Add(historyBody); left.Children.Add(hist);
        var ls = new ScrollViewer { Content = left };
        Grid.SetRowSpan(ls, 3); Children.Add(ls);

        // toolbar above the photo
        BuildToolbar();
        Grid.SetColumn(toolbar, 1); Children.Add(toolbar);
        Grid.SetColumn(Canvas, 1); Grid.SetRow(Canvas, 1); Children.Add(Canvas);
        var fs = new ScrollViewer { Content = filmstrip, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, Height = 92 };
        Grid.SetColumn(fs, 1); Grid.SetRow(fs, 2); Children.Add(fs);

        // right: histogram, tools, panels
        var right = new StackPanel();
        right.Children.Add(new Border { Child = new HistogramView(), Margin = new Thickness(10, 10, 10, 4) });
        right.Children.Add(ToolButtons());
        right.Children.Add(toolPanel);
        BuildPanels(right);
        var rs = new ScrollViewer { Content = right };
        Grid.SetColumn(rs, 2); Grid.SetRowSpan(rs, 3); Children.Add(rs);

        S.SettingsChanged += Refresh;
        S.ActiveChanged += () => { Refresh(); BuildFilmstrip(); BuildSnapshots(); };
        S.Changed += () => { BuildToolPanel(); BuildHistory(); RefreshToolbar(); };
        S.LibraryChanged += () => { if (IsVisible) { BuildPresets(); BuildSnapshots(); } };
        PropertyChanged += (_, e) => { if (e.Property == IsVisibleProperty && IsVisible) { BuildPresets(); BuildFilmstrip(); BuildSnapshots(); Refresh(); } };
        BuildPresets(); BuildSnapshots(); BuildHistory(); BuildToolPanel();
    }

    void Refresh()
    {
        foreach (var s in sliders) s.Refresh();
        foreach (var r in refreshers) r();
        BuildHistory(); BuildToolPanel(); RefreshToolbar();
    }

    FSlider Sl(StackPanel into, string label, Func<double> get, Action<double> set, double min = -100, double max = 100, double def = 0, double step = 1, int dec = 0, IBrush? grad = null)
    {
        var s = new FSlider(label, get, set, min, max, def, step, dec, grad) { Committed = l => S.Commit(l) };
        sliders.Add(s); into.Children.Add(s); return s;
    }
    FSlider Sl(Section into, string label, Func<double> get, Action<double> set, double min = -100, double max = 100, double def = 0, double step = 1, int dec = 0, IBrush? grad = null)
        => Sl(into.Body, label, get, set, min, max, def, step, dec, grad);
    DevelopSettings St => S.Settings;
    static TextBlock Sub(string t) => new() { Text = L.T(t), FontSize = 11, Foreground = Ui.Dim, FontWeight = FontWeight.SemiBold, Margin = new Thickness(0, 8, 0, 2) };

    // MARK: toolbar
    ToggleButton? beforeBtn, splitBtn;
    void BuildToolbar()
    {
        beforeBtn = new ToggleButton { Content = "Before (\\)", FontSize = 12, Margin = new Thickness(0, 0, 6, 0) };
        beforeBtn.IsCheckedChanged += (_, _) => { if (beforeBtn.Tag != null) return; S.Before = beforeBtn.IsChecked == true; S.ScheduleRender(); S.Raise(); };
        splitBtn = new ToggleButton { Content = L.T("Split (Y)"), FontSize = 12, Margin = new Thickness(0, 0, 6, 0) };
        splitBtn.IsCheckedChanged += (_, _) => { if (splitBtn.Tag != null) return; S.Split = splitBtn.IsChecked == true; S.ScheduleRender(); S.Raise(); };
        ToolTip.SetTip(splitBtn, "Before / after slider: drag the line on the photo");
        toolbar.Children.Add(beforeBtn); toolbar.Children.Add(splitBtn);
        var zoom = new ComboBox { FontSize = 12, Width = 90, ItemsSource = new[] { "Fit", "25 %", "50 %", "100 %", "200 %", "400 %", "800 %" }, SelectedIndex = 0 };
        zoom.SelectionChanged += (_, _) => { if (zoom.Tag != null) return; double[] z = { 0, 0.25, 0.5, 1, 2, 4, 8 }; Canvas.SetZoom(zoom.SelectedIndex <= 0 ? null : z[zoom.SelectedIndex]); };
        toolbar.Children.Add(zoom);
        toolbar.Children.Add(new Border { Width = 12 });
        toolbar.Children.Add(Ui.Button("◀", () => S.Step(-1), "Previous photo (←)"));
        toolbar.Children.Add(Ui.Button("▶", () => S.Step(1), "Next photo (→)"));
        toolbar.Children.Add(new Border { Width = 12 });
        toolbar.Children.Add(Ui.Button("Undo", () => S.Undo(), "Ctrl+Z"));
        toolbar.Children.Add(Ui.Button("Redo", () => S.Redo(), "Ctrl+Shift+Z"));
        toolbar.Children.Add(new Border { Width = 12 });
        toolbar.Children.Add(Ui.Button("Export…", () => _ = ExportDialog.Show(), "Ctrl+Shift+E", prominent: true));
    }
    void RefreshToolbar()
    {
        if (beforeBtn == null || splitBtn == null) return;
        beforeBtn.Tag = "x"; beforeBtn.IsChecked = S.Before; beforeBtn.Tag = null;
        splitBtn.Tag = "x"; splitBtn.IsChecked = S.Split; splitBtn.Tag = null;
    }

    Control ToolButtons()
    {
        var row = new UniformGrid { Columns = 4, Margin = new Thickness(10, 4) };
        void tool(string t, Tool k, string tip)
        {
            var b = new ToggleButton { Content = t, FontSize = 11.5, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Center, Margin = new Thickness(2) };
            ToolTip.SetTip(b, tip);
            b.IsCheckedChanged += (_, _) => { if (b.Tag != null) return; S.Tool = b.IsChecked == true ? k : Tool.None; };
            S.Changed += () => { b.Tag = "x"; b.IsChecked = S.Tool == k; b.Tag = null; };
            row.Children.Add(b);
        }
        tool("Crop", Tool.Crop, "Crop & Straighten (R)");
        tool("Spot", Tool.Spot, "Spot Removal / Healing (Q)");
        tool("Masks", Tool.Mask, "Masking: brush, gradients, AI subject / sky / people (M)");
        tool("WB", Tool.WB, "White balance picker (W): click something grey or white");
        return row;
    }

    // MARK: tool panels (crop, spot, masks)
    void BuildToolPanel()
    {
        toolPanel.Children.Clear();
        switch (S.Tool)
        {
            case Tool.Crop: toolPanel.Children.Add(CropPanel()); break;
            case Tool.Spot: toolPanel.Children.Add(SpotPanel()); break;
            case Tool.Mask: toolPanel.Children.Add(MaskPanel()); break;
        }
    }

    Control CropPanel()
    {
        var sec = new Section("Crop & Straighten");
        var asp = Ui.Combo(AppState.Aspects, St.aspect, a => S.SetAspect(a), 200);
        sec.Add(Ui.Row(Ui.Label("Aspect", 11.5, Ui.Dim), asp, Ui.Button("⟲", () => S.SwapCropOrientation(), "Swap portrait / landscape (X)")));
        var ang = new FSlider("Angle", () => St.angle, v => St.angle = v, -45, 45, 0, 0.1, 1) { Committed = _ => S.ScheduleRender() };
        sec.Add(ang);
        var flip = new CheckBox { Content = L.T("Flip horizontal"), IsChecked = St.flipH, FontSize = 12 };
        flip.IsCheckedChanged += (_, _) => { St.flipH = flip.IsChecked == true; S.ScheduleRender(); };
        sec.Add(flip);
        sec.Add(new TextBlock { Text = L.T("Drag the corners to crop, inside to move, outside to rotate."), FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4) });
        sec.Add(Ui.Row(Ui.Button("Reset", () => { St.crop = new CropRect(); St.angle = 0; St.flipH = false; S.ScheduleRender(); S.Raise(); }),
            Ui.Button("Cancel", () => S.CancelCrop()), Ui.Button("Done", () => S.Tool = Tool.None, "Enter", prominent: true)));
        return sec;
    }

    Control SpotPanel()
    {
        var sec = new Section("Spot Removal");
        var mode = Ui.Combo(new[] { ("heal", "Heal"), ("clone", "Clone") }, S.SpotHeal ? "heal" : "clone", v => S.SpotHeal = v == "heal", 120);
        sec.Add(Ui.Row(Ui.Label("New spots", 11.5, Ui.Dim), mode));
        sec.Add(new FSlider("Size", () => S.SpotSize * 1000, v => S.SpotSize = v / 1000, 4, 150, 20));
        var sp = St.spots.FirstOrDefault(x => x.id == S.SelectedSpot);
        if (sp != null)
        {
            sec.Add(Sub("SELECTED SPOT"));
            sec.Add(new FSlider("Spot size", () => sp.r * 1000, v => sp.r = v / 1000, 4, 150, 20) { Committed = _ => S.Commit("Spot Size") });
            sec.Add(new FSlider("Feather", () => sp.feather, v => sp.feather = v, 0, 100, 50) { Committed = _ => S.Commit("Spot Feather") });
            var heal = new CheckBox { Content = L.T("Heal (match colour and light)"), IsChecked = sp.heal, FontSize = 12 };
            heal.IsCheckedChanged += (_, _) => { sp.heal = heal.IsChecked == true; S.Commit("Spot Heal"); };
            sec.Add(heal);
            sec.Add(Ui.Button("Delete Spot", () => { St.spots.Remove(sp); S.SelectedSpot = null; S.Commit("Delete Spot"); }));
        }
        sec.Add(new TextBlock { Text = "Click a spot to remove it. Drag the dashed circle to choose where the fix comes from.", FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4) });
        sec.Add(Ui.Row(Ui.Button("Clear All", () => { St.spots.Clear(); S.SelectedSpot = null; S.Commit("Clear Spots"); }), Ui.Button("Done", () => S.Tool = Tool.None, prominent: true)));
        return sec;
    }

    Control MaskPanel()
    {
        var sec = new Section("Masks");
        var add = new WrapPanel();
        void addBtn(string t, Action a, string tip) { var b = Ui.Button(t, a, tip); b.FontSize = 11; b.Margin = new Thickness(0, 0, 4, 4); add.Children.Add(b); }
        if (Ai.Instance != null)   // AI masks appear only when the AI models are installed
        {
            addBtn("Subject", () => S.CreateAIMask(MaskKind.Subject), "AI: the main subject");
            addBtn("Sky", () => S.CreateAIMask(MaskKind.Sky), "AI: the sky");
            addBtn("People", () => _ = PeoplePicker(), "AI: each person, or parts like skin, eyes, hair, clothes");
            addBtn("Retouch…", () => _ = RetouchDialog.Show(), "AI: smooth skin, brighter eyes, whiter teeth (also for many photos)");
        }
        addBtn("Brush", () => S.AddShapeMask(MaskKind.Brush), "Paint the area");
        addBtn("Linear", () => S.AddShapeMask(MaskKind.Linear), "Linear gradient");
        addBtn("Radial", () => S.AddShapeMask(MaskKind.Radial), "Radial gradient");
        addBtn("Luminance", () => S.AddShapeMask(MaskKind.Luminance), "Bright or dark parts");
        addBtn("Colour", () => S.AddShapeMask(MaskKind.Color), "One colour");
        sec.Add(add);
        var overlay = new CheckBox { Content = L.T("Show overlay (O)"), IsChecked = S.ShowMaskOverlay, FontSize = 11.5 };
        overlay.IsCheckedChanged += (_, _) => { S.ShowMaskOverlay = overlay.IsChecked == true; S.ScheduleRender(); };
        sec.Add(overlay);
        foreach (var m in St.masks)
        {
            bool on = m.id == S.SelectedMask;
            var row = new DockPanel { Background = on ? Ui.AccentSoft : Brushes.Transparent, Height = 26, Cursor = new Cursor(StandardCursorType.Hand) };
            var eye = new Button { Content = m.hidden ? "◌" : "●", FontSize = 11, Padding = new Thickness(6, 0), Background = Brushes.Transparent };
            ToolTip.SetTip(eye, "Show / hide this mask's effect");
            var mm = m; eye.Click += (_, _) => { mm.hidden = !mm.hidden; S.Commit(mm.hidden ? "Hide Mask" : "Show Mask"); };
            DockPanel.SetDock(eye, Dock.Right); row.Children.Add(eye);
            var t = Ui.Label(m.name, 12); t.Margin = new Thickness(6, 0); row.Children.Add(t);
            row.PointerPressed += (_, _) => { S.SelectedMask = mm.id; S.Raise(); S.ScheduleRender(); };
            sec.Add(row);
        }
        var cur = S.CurrentMask;
        if (cur == null) { sec.Add(new TextBlock { Text = "Add a mask above, then change its sliders. Only that part of the photo changes.", FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6) }); return sec; }
        var m2 = cur;
        Action<string> c = l => S.Commit(l);
        FSlider sl(string l, Func<double> g, Action<double> s, double min = -100, double max = 100, double def = 0, double step = 1, int dec = 0, IBrush? grad = null)
        { var f = new FSlider(l, g, s, min, max, def, step, dec, grad) { Committed = c }; sec.Add(f); return f; }
        sec.Add(Sub(m2.name.ToUpperInvariant()));
        var name = new TextBox { Text = m2.name, FontSize = 11.5 };
        name.LostFocus += (_, _) => { if (!string.IsNullOrWhiteSpace(name.Text) && name.Text != m2.name) { m2.name = name.Text.Trim(); S.Commit("Rename Mask"); } };
        sec.Add(name);
        var inv = new CheckBox { Content = L.T("Invert"), IsChecked = m2.invert, FontSize = 11.5 };
        inv.IsCheckedChanged += (_, _) => { m2.invert = inv.IsChecked == true; S.Commit("Invert Mask"); };
        sec.Add(inv);
        switch (m2.kind)
        {
            case MaskKind.Brush:
                sec.Add(Ui.Combo(new[] { ("paint", "Paint"), ("erase", "Erase (Alt)") }, S.BrushErase ? "erase" : "paint", v => S.BrushErase = v == "erase", 140));
                sec.Add(new FSlider("Brush size", () => S.BrushSize * 1000, v => S.BrushSize = v / 1000, 5, 300, 40));
                sec.Add(new FSlider("Flow", () => S.BrushFlow * 100, v => S.BrushFlow = v / 100, 5, 100, 80));
                sl("Feather", () => m2.feather, v => m2.feather = v, 0, 100, 30);
                sec.Add(Ui.Button("Clear brush strokes", () => { m2.dabs.Clear(); S.Commit("Clear Brush"); }));
                break;
            case MaskKind.Radial:
                sl("Feather", () => m2.feather, v => m2.feather = v, 0, 100, 50);
                sl("Angle", () => m2.angle, v => m2.angle = v, -180, 180, 0);
                break;
            case MaskKind.Linear:
                sec.Add(new TextBlock { Text = "Drag on the photo: the effect is full at the solid line and fades out at the dashed one.", FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap });
                break;
            case MaskKind.People:
                sl("Edge softness", () => m2.feather, v => m2.feather = v, 0, 100, 10);
                break;
            case MaskKind.Subject:
            case MaskKind.Sky:
                sl("Edge softness", () => m2.feather, v => m2.feather = v, 0, 100, 15);
                break;
        }
        if (m2.kind is not (MaskKind.Luminance or MaskKind.Color))
        {
            var refine = Ui.Combo(new[] { ("0", "None"), ("1", "Luminance"), ("2", "Colour") }, m2.range.mode.ToString(), v => { m2.range.mode = int.Parse(v); S.Commit("Refine Mask"); }, 140);
            sec.Add(Ui.Row(Ui.Label("Refine", 11.5, Ui.Dim), refine));
        }
        if (m2.range.mode == 1)
        {
            sl("Range low", () => m2.range.lo, v => m2.range.lo = v, 0, 100, 0);
            sl("Range high", () => m2.range.hi, v => m2.range.hi = v, 0, 100, 100);
            sl("Smoothness", () => m2.range.smooth, v => m2.range.smooth = v, 0, 100, 30);
        }
        else if (m2.range.mode == 2)
        {
            sl("Hue", () => m2.range.hue, v => m2.range.hue = v, 0, 360, 210, grad: Grad.Of(Enumerable.Range(0, 7).Select(i => Grad.HueHex(i * 60)).ToArray()));
            sl("Hue range", () => m2.range.hueRange, v => m2.range.hueRange = v, 5, 180, 40);
            sl("Min. saturation", () => m2.range.satMin, v => m2.range.satMin = v, 0, 100, 10);
            sl("Smoothness", () => m2.range.smooth, v => m2.range.smooth = v, 0, 100, 30);
        }
        sec.Add(Sub("ADJUSTMENTS"));
        var a = m2.adj;
        sl("Exposure", () => a.exposure, v => a.exposure = v, -4, 4, 0, 0.01, 2);
        sl("Contrast", () => a.contrast, v => a.contrast = v);
        sl("Highlights", () => a.highlights, v => a.highlights = v);
        sl("Shadows", () => a.shadows, v => a.shadows = v);
        sl("Whites", () => a.whites, v => a.whites = v);
        sl("Blacks", () => a.blacks, v => a.blacks = v);
        sl("Temp", () => a.temp, v => a.temp = v, grad: Grad.Of("#4D80FF", "#FFD94D"));
        sl("Tint", () => a.tint, v => a.tint = v, grad: Grad.Of("#4DD94D", "#E659E6"));
        sl("Saturation", () => a.saturation, v => a.saturation = v);
        sl("Clarity", () => a.clarity, v => a.clarity = v);
        sl("Dehaze", () => a.dehaze, v => a.dehaze = v);
        sl("Sharpness", () => a.sharpness, v => a.sharpness = v);
        sl("Smooth skin", () => a.smooth, v => a.smooth = Math.Max(0, v));
        sec.Add(Ui.Row(
            Ui.Button("Duplicate", () => { var d = SettingsJson.Decode<Mask>(SettingsJson.Encode(m2))!; d.id = Guid.NewGuid().ToString().ToUpperInvariant(); d.name = m2.name + " copy"; St.masks.Add(d); S.SelectedMask = d.id; S.Commit("Duplicate Mask"); }),
            Ui.Button("Reset sliders", () => { m2.adj = new LocalAdjust(); S.Commit("Reset Mask"); }),
            Ui.Button("Delete", () => S.DeleteMask(m2.id))));
        return sec;
    }

    async Task PeoplePicker()
    {
        if (S.Proxy == null) return;
        if (Ai.Instance == null) { S.Flash("AI masks need the AI models, which are not installed"); return; }
        S.SetBusy("Finding people with on-device AI…");
        var src = S.Proxy;
        List<RectD> people;
        try { people = await Task.Run(() => Ai.Instance.FindPeople(src)); } catch (Exception e) { S.SetBusy(null); S.Flash(e.Message); return; }
        S.SetBusy(null);
        if (people.Count == 0) { S.Flash("No people found in this photo"); return; }
        var panel = new StackPanel { Spacing = 4 };
        panel.Children.Add(Ui.Label($"Found {people.Count} {(people.Count == 1 ? "person" : "people")}. Choose who, and which parts:", 12.5));
        var who = new List<CheckBox>();
        var wp = new WrapPanel();
        for (int i = 0; i < people.Count; i++) { var cb = new CheckBox { Content = $"Person {i + 1}", IsChecked = true, Width = 110 }; who.Add(cb); wp.Children.Add(cb); }
        panel.Children.Add(wp);
        var parts = new List<(CheckBox cb, string part)>();
        var pp = new WrapPanel();
        foreach (var p in PersonPart.All) { var cb = new CheckBox { Content = PersonPart.Title(p), IsChecked = p == PersonPart.Entire, Width = 140 }; parts.Add((cb, p)); pp.Children.Add(cb); }
        panel.Children.Add(pp);
        bool ok = false;
        var w = new Window { Title = L.T("People Mask"), Width = 480, SizeToContent = SizeToContent.Height, Background = Ui.DialogBg, WindowStartupLocation = WindowStartupLocation.CenterOwner, Content = new Border { Padding = new Thickness(16), Child = panel } };
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 10, 0, 0) };
        row.Children.Add(Ui.Button("Cancel", () => w.Close())); row.Children.Add(Ui.Button("Create Mask", () => { ok = true; w.Close(); }, prominent: true));
        panel.Children.Add(row);
        await w.ShowDialog(MainWindow.Instance);
        if (!ok) return;
        var sel = who.Select((cb, i) => (cb, i)).Where(x => x.cb.IsChecked == true).Select(x => x.i + 1).ToList();
        if (sel.Count == people.Count) sel.Clear();
        var pr = parts.Where(x => x.cb.IsChecked == true).Select(x => x.part).ToList();
        S.CreateAIMask(MaskKind.People, sel, pr);
    }

    // MARK: the panels
    void BuildPanels(StackPanel right)
    {
        // Basic
        var basic = new Section("Basic", "basic");
        var bw = Ui.Combo(new[] { ("color", "Colour"), ("bw", "Black & White") }, "color", v => { St.bw = v == "bw"; S.Commit(St.bw ? "Black & White" : "Colour"); }, 150);
        refreshers.Add(() => Ui.SetCombo(bw, new[] { ("color", "Colour"), ("bw", "Black & White") }, St.bw ? "bw" : "color"));
        basic.Add(Ui.Row(Ui.Label("Treatment", 11.5, Ui.Dim), bw));
        var wbItems = new[] { "As Shot", "Auto" }.Concat(WBPreset.All.Select(p => p.Name)).Append("Custom").Select(n => (n, n)).ToArray();
        var wb = Ui.Combo(wbItems, "As Shot", v => S.SetWhiteBalance(v), 150);
        refreshers.Add(() => Ui.SetCombo(wb, wbItems, S.WhiteBalanceName));
        basic.Add(Ui.Row(Ui.Label("WB", 11.5, Ui.Dim), wb, Ui.Button("Pick", () => S.Tool = Tool.WB, "White balance picker (W)")));
        Sl(basic, "Temp", () => St.temp, v => St.temp = v, grad: Grad.Of("#4D80FF", "#FFD94D"));
        Sl(basic, "Tint", () => St.tint, v => St.tint = v, grad: Grad.Of("#4DD94D", "#E659E6"));
        var toneRow = Ui.Row(Ui.Label("Tone", 11.5, Ui.Dim), Ui.Button("Balance", () => S.BalanceTone(), "Balance Tone: fixes blown highlights, crushed shadows and dark faces"), Ui.Button("Auto", () => S.AutoTone(), "Auto Tone (Ctrl+U)"));
        basic.Add(toneRow);
        Sl(basic, "Exposure", () => St.exposure, v => St.exposure = v, -5, 5, 0, 0.01, 2);
        Sl(basic, "Contrast", () => St.contrast, v => St.contrast = v);
        Sl(basic, "Highlights", () => St.highlights, v => St.highlights = v);
        Sl(basic, "Shadows", () => St.shadows, v => St.shadows = v);
        Sl(basic, "Whites", () => St.whites, v => St.whites = v);
        Sl(basic, "Blacks", () => St.blacks, v => St.blacks = v);
        Sl(basic, "Dynamic Range", () => St.dynamicRange, v => St.dynamicRange = v, 0, 100);
        var hdr = new CheckBox { Content = "HDR (brighter highlights on HDR screens; saved in TIFF export)", FontSize = 11.5 };
        hdr.IsCheckedChanged += (_, _) => { if (hdr.Tag != null) return; St.hdr = hdr.IsChecked == true; S.Commit(St.hdr ? "HDR On" : "HDR Off"); };
        refreshers.Add(() => { hdr.Tag = "x"; hdr.IsChecked = St.hdr; hdr.Tag = null; });
        basic.Add(hdr);
        Sl(basic, "HDR Highlights", () => St.hdrAmount, v => St.hdrAmount = v, 0, 100, 50);
        basic.Add(Sub("PRESENCE"));
        Sl(basic, "Texture", () => St.texture, v => St.texture = v);
        Sl(basic, "Clarity", () => St.clarity, v => St.clarity = v);
        Sl(basic, "Dehaze", () => St.dehaze, v => St.dehaze = v);
        Sl(basic, "Vibrance", () => St.vibrance, v => St.vibrance = v);
        Sl(basic, "Saturation", () => St.saturation, v => St.saturation = v);
        basic.Add(Ui.Row(Ui.Button("Previous", () => S.ApplyPrevious(), "Settings of the photo you edited before"),
            Ui.Button("Copy…", async () => { var g = await Dialogs.Groups("Copy Settings", "Copy"); if (g != null) S.CopySettings(g.Value.groups); }),
            Ui.Button("Paste", () => S.PasteSettings()), Ui.Button("Reset", () => S.ResetSettings())));
        right.Children.Add(basic);

        // Tone curve
        var curve = new Section("Tone Curve", "curve", open: false);
        var editor = new CurveEditor();
        var ch = Ui.Combo(new[] { ("0", "RGB"), ("1", "Red"), ("2", "Green"), ("3", "Blue") }, "0", v => { editor.Channel = int.Parse(v); editor.InvalidateVisual(); }, 100);
        var cp = Ui.Combo(Presets.CurvePresets.Select(p => (p.name, p.name)).Prepend(("", "Curve presets…")), "", v =>
        {
            if (v == "") return;
            var pts = Presets.CurvePresets.First(p => p.name == v).points.Select(q => new CurvePoint(q.x, q.y)).ToList();
            St.curveRGB = pts; S.Commit("Curve: " + v);
        }, 160);
        curve.Add(Ui.Row(ch, cp));
        curve.Add(editor);
        curve.Add(new TextBlock { Text = L.T("Click to add a point, drag to move, double-click to remove."), FontSize = 10.5, Foreground = Ui.Dim, Margin = new Thickness(0, 2, 0, 4) });
        curve.Add(Sub("REGIONS"));
        Sl(curve, "Highlights", () => St.pcHighlights, v => St.pcHighlights = v);
        Sl(curve, "Lights", () => St.pcLights, v => St.pcLights = v);
        Sl(curve, "Darks", () => St.pcDarks, v => St.pcDarks = v);
        Sl(curve, "Shadows", () => St.pcShadows, v => St.pcShadows = v);
        right.Children.Add(curve);

        // Colour mixer
        string[] bands = { "Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta" };
        double[] hues = { 0, 30, 60, 120, 180, 225, 270, 310 };
        var mixer = new Section("Colour Mixer", "hsl", open: false);
        Action? updateMixer = null;
        var mode = Ui.Combo(new[] { ("0", "Hue"), ("1", "Saturation"), ("2", "Luminance") }, "0", v => { mixerMode = int.Parse(v); updateMixer?.Invoke(); }, 130);
        var autoMix = Ui.Button("Auto B&W Mix", () => { St.hsl.lum = new double[] { 12, 8, 4, -8, -12, -18, -6, 6 }; S.Commit("Auto B&W Mix"); });
        mixer.Add(Ui.Row(mode, autoMix));
        var hueS = new List<FSlider>(); var satS = new List<FSlider>(); var lumS = new List<FSlider>();
        for (int i = 0; i < 8; i++)
        {
            int k = i; double h = hues[i];
            hueS.Add(Sl(mixer, bands[i], () => St.hsl.hue[k], v => St.hsl.hue[k] = v, grad: Grad.Of(Grad.HueHex(h - 30), Grad.HueHex(h), Grad.HueHex(h + 30))));
            satS.Add(Sl(mixer, bands[i], () => St.hsl.sat[k], v => St.hsl.sat[k] = v, grad: Grad.Of("#808080", Grad.HueHex(h, 1))));
            lumS.Add(Sl(mixer, bands[i], () => St.hsl.lum[k], v => St.hsl.lum[k] = v, grad: Grad.Of("#000000", Grad.HueHex(h), "#FFFFFF")));
        }
        void UpdateMixer()
        {
            bool bwm = St.bw; mode.IsVisible = !bwm; autoMix.IsVisible = bwm;
            for (int i = 0; i < 8; i++) { hueS[i].IsVisible = !bwm && mixerMode == 0; satS[i].IsVisible = !bwm && mixerMode == 1; lumS[i].IsVisible = bwm || mixerMode == 2; }
        }
        updateMixer = UpdateMixer; refreshers.Add(UpdateMixer); UpdateMixer();
        right.Children.Add(mixer);

        // Colour grading
        var grading = new Section("Colour Grading", "grading", open: false);
        var wheels = new StackPanel { Spacing = 4 };
        var region = Ui.Combo(new[] { ("0", "3-Way"), ("1", "Shadows"), ("2", "Midtones"), ("3", "Highlights"), ("4", "Global") }, "0", v => { gradeRegion = int.Parse(v); BuildWheels(); }, 140);
        grading.Add(region);
        grading.Add(wheels);
        void BuildWheels()
        {
            wheels.Children.Clear();
            var G = St.grading;
            (string, Func<GradeWheel>)[] all = { ("Shadows", () => St.grading.shadows), ("Midtones", () => St.grading.midtones), ("Highlights", () => St.grading.highlights), ("Global", () => St.grading.global) };
            if (gradeRegion == 0)
            {
                var top = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
                foreach (var (n, g) in all.Take(3))
                {
                    var col = new StackPanel { Spacing = 2 };
                    col.Children.Add(Ui.Label(n, 11, Ui.Dim));
                    col.Children.Add(new GradeWheelView(n, g, 88));
                    var lum = new FSlider("Lum", () => g().lum, v => g().lum = v) { Committed = l => S.Commit("Colour Grading"), Width = 92 };
                    lum.ColumnDefinitions = new ColumnDefinitions("0,*,0");
                    col.Children.Add(lum);
                    sliders.Add(lum);
                    top.Children.Add(col);
                }
                wheels.Children.Add(top);
            }
            else
            {
                var (n, g) = all[gradeRegion - 1];
                var wv = new GradeWheelView(n, g, 150) { HorizontalAlignment = HorizontalAlignment.Center };
                wheels.Children.Add(wv);
                Sl(wheels, "Hue", () => g().hue, v => g().hue = v, 0, 360, 0, grad: Grad.Of(Enumerable.Range(0, 7).Select(i => Grad.HueHex(i * 60)).ToArray()));
                Sl(wheels, "Saturation", () => g().sat, v => g().sat = v, 0, 100);
                Sl(wheels, "Luminance", () => g().lum, v => g().lum = v);
            }
        }
        BuildWheels();
        Sl(grading, "Blending", () => St.grading.blending, v => St.grading.blending = v, 0, 100, 50);
        Sl(grading, "Balance", () => St.grading.balance, v => St.grading.balance = v);
        right.Children.Add(grading);

        // Detail
        var detail = new Section("Detail", "detail", open: false);
        detail.Add(Sub("SHARPENING"));
        Sl(detail, "Amount", () => St.sharpenAmount, v => St.sharpenAmount = v, 0, 150, 40);
        Sl(detail, "Radius", () => St.sharpenRadius, v => St.sharpenRadius = v, 0.5, 3, 1, 0.1, 1);
        Sl(detail, "Detail", () => St.sharpenDetail, v => St.sharpenDetail = v, 0, 100, 25);
        Sl(detail, "Masking", () => St.sharpenMasking, v => St.sharpenMasking = v, 0, 100);
        detail.Add(Sub("NOISE REDUCTION"));
        detail.Add(Ui.Row(Ui.Button("Night Mode", () => S.NightMode(), "Measures the photo's noise and sets noise reduction to match; dark photos also get Auto Tone"),
            Ui.Label("auto denoise for dark / high-ISO photos", 10.5, Ui.Dim)));
        Sl(detail, "Denoise", () => St.denoise, v => St.denoise = v, 0, 100);
        Sl(detail, "Luminance", () => St.nrLuminance, v => St.nrLuminance = v, 0, 100);
        Sl(detail, "Colour", () => St.nrColor, v => St.nrColor = v, 0, 100, 25);
        right.Children.Add(detail);

        // Lens corrections
        var lens = new Section("Lens Corrections", "lens", open: false);
        var makes = LensDB.Makes.OrderBy(m => m).Select(m => (m, m)).Prepend(("", "None")).ToArray();
        ComboBox? lensBox = null;
        var make = Ui.Combo(makes, "", v => { FillLenses(v); }, 130);
        lensBox = new ComboBox { FontSize = 12, Width = 260 };
        List<LensProfile> shown = new();
        void FillLenses(string mk)
        {
            shown = LensDB.All.Where(l => l.Make == mk).OrderBy(l => l.Name).ToList();
            lensBox!.Tag = "x";
            lensBox.ItemsSource = shown.Select(l => l.Name).Prepend("None").ToList();
            lensBox.SelectedIndex = Math.Max(0, shown.FindIndex(l => l.Id == St.lensID) + 1);
            lensBox.Tag = null;
        }
        lensBox.SelectionChanged += (_, _) => { if (lensBox.Tag != null || lensBox.SelectedIndex < 0) return; S.SetLens(lensBox.SelectedIndex == 0 ? "" : shown[lensBox.SelectedIndex - 1].Id); };
        lens.Add(Ui.Row(Ui.Label("Profile", 11.5, Ui.Dim), Ui.Button("Auto", () => S.AutoDetectLens(), "Find the lens from the photo's information")));
        lens.Add(Ui.Row(Ui.Label("Make", 11.5, Ui.Dim), make));
        lens.Add(lensBox);
        var focal = Sl(lens, "Focal length (mm)", () => St.lensFocal, v => St.lensFocal = v, 8, 800, 50);
        Sl(lens, "Distortion amount", () => St.lensDistortionAmount, v => St.lensDistortionAmount = v, 0, 200, 100);
        Sl(lens, "Vignetting amount", () => St.lensVignettingAmount, v => St.lensVignettingAmount = v, 0, 200, 100);
        refreshers.Add(() =>
        {
            var lp = LensDB.Find(St.lensID);
            Ui.SetCombo(make, makes, lp?.Make ?? "");
            FillLenses(lp?.Make ?? "");
            focal.IsVisible = lp != null && lp.MaxFocal > lp.MinFocal;
        });
        var camCorr = new CheckBox { Content = L.T("Camera's built-in correction (RAW)"), FontSize = 11.5, IsChecked = true };
        camCorr.IsCheckedChanged += (_, _) => { if (camCorr.Tag != null) return; St.lensProfile = camCorr.IsChecked == true; S.Commit("Lens Profile"); };
        refreshers.Add(() => { camCorr.Tag = "x"; camCorr.IsChecked = St.lensProfile; camCorr.Tag = null; });
        lens.Add(camCorr);
        lens.Add(Sub("MANUAL"));
        Sl(lens, "Distortion", () => St.lensDistortion, v => St.lensDistortion = v);
        Sl(lens, "Vignetting", () => St.lensVignetting, v => St.lensVignetting = v);
        Sl(lens, "Remove chromatic aberration", () => St.caRemoval, v => St.caRemoval = v, 0, 100);
        right.Children.Add(lens);

        // Transform
        var tr = new Section("Transform", "transform", open: false);
        Sl(tr, "Vertical", () => St.tVertical, v => St.tVertical = v);
        Sl(tr, "Horizontal", () => St.tHorizontal, v => St.tHorizontal = v);
        Sl(tr, "Rotate", () => St.angle, v => St.angle = v, -45, 45, 0, 0.1, 1);
        Sl(tr, "Scale", () => St.tScale, v => St.tScale = v, 50, 150, 100);
        Sl(tr, "Offset X", () => St.tOffsetX, v => St.tOffsetX = v, -50, 50);
        Sl(tr, "Offset Y", () => St.tOffsetY, v => St.tOffsetY = v, -50, 50);
        right.Children.Add(tr);

        // Effects
        var fx = new Section("Effects", "effects", open: false);
        fx.Add(Sub("POST-CROP VIGNETTE"));
        Sl(fx, "Amount", () => St.vignetteAmount, v => St.vignetteAmount = v);
        Sl(fx, "Midpoint", () => St.vignetteMidpoint, v => St.vignetteMidpoint = v, 0, 100, 50);
        Sl(fx, "Feather", () => St.vignetteFeather, v => St.vignetteFeather = v, 0, 100, 50);
        fx.Add(Sub("GRAIN"));
        Sl(fx, "Amount", () => St.grainAmount, v => St.grainAmount = v, 0, 100);
        Sl(fx, "Size", () => St.grainSize, v => St.grainSize = v, 0, 100, 25);
        Sl(fx, "Roughness", () => St.grainRoughness, v => St.grainRoughness = v, 0, 100, 50);
        fx.Add(Sub("GLOW"));
        Sl(fx, "Amount", () => St.glowAmount, v => St.glowAmount = v, 0, 100);
        Sl(fx, "Size", () => St.glowSize, v => St.glowSize = v, 0, 100, 40);
        Sl(fx, "Threshold", () => St.glowThreshold, v => St.glowThreshold = v, 0, 100, 60);
        Sl(fx, "Warmth", () => St.glowWarmth, v => St.glowWarmth = v, grad: Grad.Of("#6699FF", "#FFBF59"));
        fx.Add(Sub("STARBURST"));
        Sl(fx, "Amount", () => St.starAmount, v => St.starAmount = v, 0, 100);
        Sl(fx, "Length", () => St.starLength, v => St.starLength = v, 0, 100, 40);
        Sl(fx, "Threshold", () => St.starThreshold, v => St.starThreshold = v, 0, 100, 80);
        Sl(fx, "Angle", () => St.starAngle, v => St.starAngle = v, 0, 90, 15);
        var pts = new[] { ("4", "4 points"), ("6", "6 points"), ("8", "8 points"), ("12", "12 points") };
        var points = Ui.Combo(pts, "6", v => { St.starPoints = int.Parse(v); S.Commit("Starburst Points"); }, 120);
        refreshers.Add(() => Ui.SetCombo(points, pts, ((int)St.starPoints).ToString()));
        fx.Add(Ui.Row(Ui.Label("Points", 11.5, Ui.Dim), points));
        right.Children.Add(fx);

        // Calibration
        var cal = new Section("Calibration", "calibration", open: false);
        Sl(cal, "Shadows tint", () => St.calibration.shadowTint, v => St.calibration.shadowTint = v, grad: Grad.Of("#22AA44", "#AA44CC"));
        cal.Add(Sub("RED PRIMARY"));
        Sl(cal, "Hue", () => St.calibration.redHue, v => St.calibration.redHue = v, grad: Grad.Of("#B040C0", "#E03030", "#F09020"));
        Sl(cal, "Saturation", () => St.calibration.redSat, v => St.calibration.redSat = v);
        cal.Add(Sub("GREEN PRIMARY"));
        Sl(cal, "Hue", () => St.calibration.greenHue, v => St.calibration.greenHue = v, grad: Grad.Of("#E0D030", "#30C040", "#30C0C0"));
        Sl(cal, "Saturation", () => St.calibration.greenSat, v => St.calibration.greenSat = v);
        cal.Add(Sub("BLUE PRIMARY"));
        Sl(cal, "Hue", () => St.calibration.blueHue, v => St.calibration.blueHue = v, grad: Grad.Of("#30C0C0", "#3050E0", "#9040D0"));
        Sl(cal, "Saturation", () => St.calibration.blueSat, v => St.calibration.blueSat = v);
        right.Children.Add(cal);

        foreach (var sec in right.Children.OfType<Section>()) refreshers.AddRange(sec.Refreshers);
    }

    // MARK: presets tree
    readonly HashSet<string> openFolders = new() { "Wedding" };
    void BuildPresets()
    {
        presetsBody.Children.Clear();
        var top = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, Margin = new Thickness(0, 0, 0, 4) };
        var adapt = new CheckBox { Content = L.T("Fit presets to each photo"), IsChecked = S.AdaptPresets, FontSize = 11 };
        ToolTip.SetTip(adapt, "After a preset, Balance Tone fixes this photo's highlights, shadows and faces");
        adapt.IsCheckedChanged += (_, _) => S.AdaptPresets = adapt.IsChecked == true;
        presetsBody.Children.Add(adapt);
        presetsBody.Children.Add(Ui.Row(
            Ui.Button("+ New…", async () =>
            {
                var g = await Dialogs.Groups("New Preset", "Create", true, S.Library?.Presets.Select(p => p.folder));
                if (g != null && g.Value.name != "") S.SavePreset(g.Value.name, g.Value.folder, g.Value.groups);
            }, "Save the current settings as a preset"),
            Ui.Button("Install…", () => _ = MainWindow.Instance.InstallPresets(), "Install Lightroom presets (.xmp, .lrtemplate, .zip)")));
        foreach (var (t, subs) in PresetTree.Build(S.Library))
        {
            string key = t;
            bool open = openFolders.Contains(key);
            var head = new TextBlock { Text = (open ? "▾ " : "▸ ") + t, FontSize = 12, FontWeight = FontWeight.SemiBold, Foreground = Ui.Text, Margin = new Thickness(0, 6, 0, 2), Cursor = new Cursor(StandardCursorType.Hand) };
            head.PointerPressed += (_, _) => { if (!openFolders.Remove(key)) openFolders.Add(key); BuildPresets(); };
            presetsBody.Children.Add(head);
            if (!open) continue;
            foreach (var (sub, items) in subs)
            {
                if (sub != null)
                {
                    string sk = t + "/" + sub; bool so = openFolders.Contains(sk);
                    var sh = new TextBlock { Text = (so ? "▾ " : "▸ ") + sub, FontSize = 11.5, Foreground = Ui.Dim, Margin = new Thickness(10, 3, 0, 1), Cursor = new Cursor(StandardCursorType.Hand) };
                    sh.PointerPressed += (_, _) => { if (!openFolders.Remove(sk)) openFolders.Add(sk); BuildPresets(); };
                    presetsBody.Children.Add(sh);
                    if (!so) continue;
                }
                foreach (var it in items)
                {
                    var row = new TextBlock { Text = it.Name, FontSize = 11.5, Foreground = Ui.Text, Margin = new Thickness(sub != null ? 22 : 12, 2, 0, 2), Cursor = new Cursor(StandardCursorType.Hand), TextTrimming = TextTrimming.CharacterEllipsis };
                    var it2 = it;
                    row.PointerPressed += (_, e) => { if (e.GetCurrentPoint(row).Properties.IsLeftButtonPressed) S.ApplyPreset(it2.Dict, it2.Name, it2.Look); };
                    if (it.UserID != null)
                    {
                        var lib = S.Library!;
                        var menu = new ContextMenu();
                        var upd = new MenuItem { Header = L.T("Update with Current Settings") };
                        upd.Click += async (_, _) => { var g = await Dialogs.Groups("Update Preset", "Update"); if (g == null) return; var u = lib.Presets.FirstOrDefault(p => p.id == it2.UserID); if (u != null) { u.json = SettingsJson.Pick(S.Settings, g.Value.groups).ToJsonString(); lib.SaveNow(); S.Flash("Preset updated"); } };
                        var del = new MenuItem { Header = L.T("Delete Preset") };
                        del.Click += (_, _) => { lib.Presets.RemoveAll(p => p.id == it2.UserID); lib.SaveNow(); BuildPresets(); };
                        var folder = lib.Presets.FirstOrDefault(p => p.id == it2.UserID)?.folder;
                        var delAll = new MenuItem { Header = $"Delete Whole Folder “{folder}”" };
                        delAll.Click += (_, _) => { lib.Presets.RemoveAll(p => p.folder == folder); lib.SaveNow(); BuildPresets(); };
                        menu.Items.Add(upd); menu.Items.Add(del); menu.Items.Add(delAll);
                        row.ContextMenu = menu;
                    }
                    presetsBody.Children.Add(row);
                }
            }
        }
    }

    void BuildSnapshots()
    {
        snapshotsBody.Children.Clear();
        var p = S.Active;
        snapshotsBody.Children.Add(Ui.Button("+ Snapshot", async () => { var n = await Dialogs.Prompt("New Snapshot", "Name", DateTime.Now.ToString("g")); if (n != null) S.NewSnapshot(n); BuildSnapshots(); }));
        if (p == null) return;
        foreach (var s in p.snapshots)
        {
            var row = new TextBlock { Text = s.name, FontSize = 11.5, Foreground = Ui.Text, Margin = new Thickness(6, 2), Cursor = new Cursor(StandardCursorType.Hand) };
            var s2 = s;
            row.PointerPressed += (_, e) => { if (!e.GetCurrentPoint(row).Properties.IsLeftButtonPressed) return; S.Settings = s2.settings.Clone(); S.Commit("Snapshot: " + s2.name); };
            var menu = new ContextMenu(); var del = new MenuItem { Header = L.T("Delete Snapshot") };
            del.Click += (_, _) => { S.Library?.Update(p.id, q => q.snapshots.RemoveAll(x => x.id == s2.id)); BuildSnapshots(); };
            menu.Items.Add(del); row.ContextMenu = menu;
            snapshotsBody.Children.Add(row);
        }
    }

    int historyShown = -2, historyCount = -1;
    void BuildHistory()
    {
        if (historyShown == S.HistoryIndex && historyCount == S.History.Count && historyBody.Children.Count > 0) return;
        historyShown = S.HistoryIndex; historyCount = S.History.Count;
        historyBody.Children.Clear();
        for (int i = S.History.Count - 1; i >= 0 && i >= S.History.Count - 60; i--)
        {
            int k = i;
            var row = new TextBlock { Text = S.History[i].label, FontSize = 11.5, Foreground = i == S.HistoryIndex ? Ui.Accent : i > S.HistoryIndex ? Ui.Dim : Ui.Text, Margin = new Thickness(6, 2), Cursor = new Cursor(StandardCursorType.Hand) };
            row.PointerPressed += (_, _) => S.GotoHistory(k);
            historyBody.Children.Add(row);
        }
    }

    void BuildFilmstrip()
    {
        filmstrip.Children.Clear();
        var lib = S.Library; if (lib == null) return;
        var list = S.Visible();
        int i = list.FindIndex(p => p.id == S.ActiveID);
        int from = Math.Max(0, i - 40), to = Math.Min(list.Count, from + 81);
        foreach (var p in list.Skip(from).Take(to - from))
        {
            var img = new Image { Width = 104, Height = 70, Stretch = Stretch.Uniform };
            var b = Thumbs.Get(lib, p, x => img.Source = x); if (b != null) img.Source = b;
            var cell = new Border { Child = img, BorderThickness = new Thickness(2), BorderBrush = p.id == S.ActiveID ? Ui.Accent : Brushes.Transparent, CornerRadius = new CornerRadius(6), Cursor = new Cursor(StandardCursorType.Hand) };
            var id = p.id;
            cell.PointerPressed += (_, _) => S.SetActive(id);
            filmstrip.Children.Add(cell);
        }
    }
}
