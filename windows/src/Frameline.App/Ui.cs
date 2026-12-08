using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform;


namespace Frameline.App;

/// Colours and small building blocks shared by all screens (code-only UI).
public static class Ui
{
    // "Crystal" palette, the same as the Mac app: neutral photo stage, cool glass chrome, ice-blue / violet accent.
    static SolidColorBrush B(string hex) => new(Color.Parse(hex));
    public static readonly IBrush Bg = B("#1B1C1F");                 // neutral stage behind photos (never tinted)
    public static readonly IBrush Panel = B("#D91D1F25");            // glass panel over the backdrop
    public static readonly IBrush Panel2 = B("#0DFFFFFF");           // panel header
    public static readonly IBrush Bar = B("#B3111318");              // title bar
    public static readonly IBrush Fill = B("#13FFFFFF");
    public static readonly IBrush FillStrong = B("#21FFFFFF");
    public static readonly IBrush Line = B("#17FFFFFF");
    public static readonly IBrush GlassEdge = B("#24FFFFFF");
    public static readonly IBrush Text = B("#E6E6E8");
    public static readonly IBrush Strong = Brushes.White;
    public static readonly IBrush Dim = B("#999BA1");
    public static readonly IBrush Faint = B("#40FFFFFF");
    public static readonly IBrush Card = B("#0FFFFFFF");
    public static readonly IBrush CardSelected = B("#D940546B");
    public static readonly Color AccentColor = Color.Parse("#6BC7FF"), Accent2Color = Color.Parse("#9E8FFF");
    public static readonly IBrush Accent = new SolidColorBrush(AccentColor);
    public static readonly IBrush Accent2 = new SolidColorBrush(Accent2Color);
    public static readonly IBrush AccentGradient = new LinearGradientBrush
    {
        StartPoint = new RelativePoint(0, 0.5, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 0.5, RelativeUnit.Relative),
        GradientStops = { new GradientStop(AccentColor, 0), new GradientStop(Accent2Color, 1) },
    };
    public static readonly IBrush AccentSoft = B("#24FFFFFF");
    public static readonly IBrush DialogBg = B("#1E2027");
    public static readonly IBrush Gold = B("#F2BD4D");
    public static readonly IBrush Pick = B("#4CC38A");
    public static readonly IBrush Reject = B("#E5534B");
    public static readonly IBrush Canvas = B("#1B1C1F");
    /// The app-wide backdrop: the Mac's dark cool wash (navy to violet).
    public static IBrush Backdrop(byte alpha = 255) => new LinearGradientBrush
    {
        StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 1, RelativeUnit.Relative),
        GradientStops = { new GradientStop(Color.FromArgb(alpha, 0x12, 0x17, 0x22), 0), new GradientStop(Color.FromArgb(alpha, 0x19, 0x15, 0x26), 1) },
    };

    public static TextBlock Label(string t, double size = 12, IBrush? color = null, FontWeight w = FontWeight.Normal) =>
        new() { Text = L.T(t), FontSize = size, Foreground = color ?? Text, FontWeight = w, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };

    public static Button Button(string t, Action click, string? tip = null, bool prominent = false)
    {
        var b = new Button { Content = L.T(t), FontSize = 11.5, FontWeight = FontWeight.Medium, Padding = new Thickness(10, 4), Margin = new Thickness(0, 0, 6, 0) };
        if (prominent) b.Classes.Add("accent");
        if (tip != null) ToolTip.SetTip(b, L.T(tip));
        b.Click += (_, _) => click();
        return b;
    }

    public static StackPanel Row(params Control[] items)
    {
        var s = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, Margin = new Thickness(0, 3) };
        foreach (var i in items) s.Children.Add(i);
        return s;
    }

    public static ComboBox Combo(IEnumerable<(string key, string title)> items, string current, Action<string> changed, double width = 160)
    {
        var list = items.ToList();
        var c = new ComboBox { Width = width, FontSize = 12, ItemsSource = list.Select(i => L.T(i.title)).ToList() };
        c.SelectedIndex = Math.Max(0, list.FindIndex(i => i.key == current));
        c.SelectionChanged += (_, _) => { if (c.SelectedIndex >= 0 && c.Tag == null) changed(list[c.SelectedIndex].key); };
        return c;
    }
    public static void SetCombo(ComboBox c, IEnumerable<(string key, string title)> items, string current)
    {
        c.Tag = "x"; c.SelectedIndex = Math.Max(0, items.ToList().FindIndex(i => i.key == current)); c.Tag = null;
    }

    /// Fast conversion of a linear float image to an Avalonia bitmap.
    public static WriteableBitmap ToBitmap(ImageF img)
    {
        var bmp = new WriteableBitmap(new PixelSize(img.W, img.H), new Vector(96, 96), PixelFormat.Bgra8888, AlphaFormat.Opaque);
        using var fb = bmp.Lock();
        unsafe
        {
            byte* basePtr = (byte*)fb.Address; int stride = fb.RowBytes; var P = img.P; int W = img.W;
            ImageF.Rows(img.H, y =>
            {
                byte* row = basePtr + y * stride;
                for (int x = 0; x < W; x++)
                {
                    int i = (y * W + x) * 3;
                    row[x * 4] = Srgb.ToByte(P[i + 2]); row[x * 4 + 1] = Srgb.ToByte(P[i + 1]); row[x * 4 + 2] = Srgb.ToByte(P[i]); row[x * 4 + 3] = 255;
                }
            });
        }
        return bmp;
    }

    public static Border CardOf(Control child, double pad = 10) => new() { Background = Card, CornerRadius = new CornerRadius(10), BorderBrush = GlassEdge, BorderThickness = new Thickness(0.8), Padding = new Thickness(pad), Child = child };
}

/// The Mac slider track: thin capsule, accent gradient filled from the default value, white thumb.
/// Drawn directly (no templates), so a panel with dozens of sliders stays light.
public sealed class SliderTrack : Control
{
    public double Min = -100, Max = 100, Value, Default, Step = 1;
    public IBrush? Gradient;
    public bool Dragging { get; private set; }
    public event Action<double>? Moved;
    public event Action? Started, Ended, ResetRequested;
    static readonly IBrush shadow = new SolidColorBrush(Color.FromArgb(90, 0, 0, 0));
    static readonly Pen ring = new(new SolidColorBrush(Color.FromArgb(40, 0, 0, 0)), 0.5);
    static readonly Pen activeRing = new(Ui.Accent, 2);
    double anchorValue, anchorX;

    public SliderTrack() { Height = 16; Cursor = new Cursor(StandardCursorType.Hand); ClipToBounds = false; }

    double Frac(double v) => Max > Min ? Math.Clamp((v - Min) / (Max - Min), 0, 1) : 0;
    public override void Render(DrawingContext ctx)
    {
        double w = Math.Max(1, Bounds.Width - 12), x0 = 6, cy = Bounds.Height / 2;
        double th = Gradient == null ? 3 : 4;
        ctx.DrawRectangle(Gradient ?? Ui.FillStrong, null, new Rect(x0, cy - th / 2, w, th), th / 2, th / 2);
        double f = Frac(Value), z = Frac(Default);
        if (Gradient == null && Math.Abs(f - z) > 1e-6)
            ctx.DrawRectangle(Ui.AccentGradient, null, new Rect(x0 + Math.Min(f, z) * w, cy - 1.5, Math.Abs(f - z) * w, 3), 1.5, 1.5);
        var c = new Point(x0 + f * w, cy);
        ctx.DrawEllipse(shadow, null, c + new Vector(0, 1), 6.5, 6.5);
        ctx.DrawEllipse(Brushes.White, Dragging ? activeRing : ring, c, 5.5, 5.5);
    }

    double ValueAt(double x, bool fine)
    {
        double w = Math.Max(1, Bounds.Width - 12);
        double v = fine ? anchorValue + (x - anchorX) / w * (Max - Min) * 0.15 : Min + Math.Clamp((x - 6) / w, 0, 1) * (Max - Min);
        v = Math.Round(v / Step) * Step;
        return Math.Clamp(v, Min, Max);
    }
    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e);
        if (!e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
        if (e.ClickCount == 2) { ResetRequested?.Invoke(); e.Handled = true; return; }
        var x = e.GetPosition(this).X;
        anchorValue = Value; anchorX = x;
        Dragging = true; e.Pointer.Capture(this); Started?.Invoke();
        if (!e.KeyModifiers.HasFlag(KeyModifiers.Alt)) Set(ValueAt(x, false));
        InvalidateVisual(); e.Handled = true;
    }
    protected override void OnPointerMoved(PointerEventArgs e)
    {
        base.OnPointerMoved(e);
        if (!Dragging) return;
        Set(ValueAt(e.GetPosition(this).X, e.KeyModifiers.HasFlag(KeyModifiers.Alt)));
    }
    protected override void OnPointerReleased(PointerReleasedEventArgs e) { base.OnPointerReleased(e); Finish(e.Pointer); }
    protected override void OnPointerCaptureLost(PointerCaptureLostEventArgs e) { base.OnPointerCaptureLost(e); Finish(null); }
    void Finish(IPointer? p)
    {
        if (!Dragging) return;
        Dragging = false; p?.Capture(null); InvalidateVisual(); Ended?.Invoke();
    }
    void Set(double v)
    {
        if (Math.Abs(v - Value) < 1e-9) return;
        Value = v; InvalidateVisual(); Moved?.Invoke(v);
    }
    public void Show(double v) { if (Math.Abs(v - Value) < 1e-9) return; Value = v; InvalidateVisual(); }
}

/// A Lightroom-style slider, laid out like the Mac app: label and value on top, the track below.
/// Live while dragging, commit on release, double-click the label or the track to reset.
public sealed class FSlider : Grid
{
    readonly SliderTrack track;
    readonly TextBox valueBox;
    readonly Func<double> get;
    readonly Action<double> set;
    readonly double def;
    readonly int decimals;
    readonly string label;
    public Action<string>? Committed;

    public FSlider(string label, Func<double> get, Action<double> set, double min = -100, double max = 100, double def = 0, double step = 1, int decimals = 0, IBrush? gradient = null)
    {
        this.get = get; this.set = set; this.def = def; this.decimals = decimals; this.label = label;
        ColumnDefinitions = new ColumnDefinitions("*,56");
        RowDefinitions = new RowDefinitions("Auto,Auto");
        Margin = new Thickness(0, 2, 0, 4);
        var l = Ui.Label(label, 11, Ui.Text);
        l.DoubleTapped += (_, _) => Reset();
        ToolTip.SetTip(l, "Double-click to reset");
        track = new SliderTrack { Min = min, Max = max, Default = def, Step = step, Gradient = gradient, Margin = new Thickness(-6, 1, -6, 0) };
        valueBox = new TextBox { FontSize = 11, MinHeight = 18, Height = 18, Padding = new Thickness(2, 0), HorizontalContentAlignment = HorizontalAlignment.Right, VerticalContentAlignment = VerticalAlignment.Center, BorderThickness = new Thickness(0), Background = Brushes.Transparent, Foreground = Ui.Text };
        valueBox.Classes.Add("value");
        Children.Add(l); Grid.SetColumn(valueBox, 1); Children.Add(valueBox);
        Grid.SetRow(track, 1); Grid.SetColumnSpan(track, 2); Children.Add(track);
        track.Started += () => AppState.Current.Interacting = true;
        track.Moved += v => { set(v); valueBox.Text = Format(v); AppState.Current.Live(); };
        track.Ended += () => { AppState.Current.Interacting = false; Commit(); };
        track.ResetRequested += Reset;
        valueBox.KeyDown += (_, e) => { if (e.Key == Key.Enter) ApplyText(); };
        valueBox.LostFocus += (_, _) => ApplyText();
        Refresh();
    }
    void Commit() { AppState.Current.ScheduleRender(); Committed?.Invoke(label); }
    void Reset() { set(def); Refresh(); Commit(); }
    void ApplyText()
    {
        if (double.TryParse(valueBox.Text?.Replace(',', '.').Replace("+", ""), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v) && double.IsFinite(v))
        {
            v = Math.Clamp(v, track.Min, track.Max);
            if (Math.Abs(v - get()) > 1e-9) { set(v); Refresh(); Commit(); return; }
        }
        Refresh();
    }
    string Format(double v) => (v > 0 && track.Min < 0 ? "+" : "") + v.ToString("F" + decimals, System.Globalization.CultureInfo.InvariantCulture);
    public void Refresh()
    {
        double v = get(); track.Show(v);
        if (!valueBox.IsFocused) valueBox.Text = Format(v);
    }
}

/// The Mac's small panel switch.
public sealed class Switch : Control
{
    bool on = true;
    public bool IsOn { get => on; set { if (on == value) return; on = value; InvalidateVisual(); } }
    public event Action<bool>? Toggled;
    public Switch() { Width = 28; Height = 16; Cursor = new Cursor(StandardCursorType.Hand); VerticalAlignment = VerticalAlignment.Center; }
    public override void Render(DrawingContext ctx)
    {
        var r = new Rect(0, 0, 28, 16);
        ctx.DrawRectangle(on ? Ui.AccentGradient : Ui.FillStrong, null, r, 8, 8);
        ctx.DrawEllipse(Brushes.White, null, new Point(on ? 20 : 8, 8), 6, 6);
    }
    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        base.OnPointerPressed(e); e.Handled = true;
        IsOn = !IsOn; Toggled?.Invoke(on);
    }
}

/// A collapsible panel with an optional on/off switch (like Lightroom's panel switches).
public sealed class Section : StackPanel
{
    public readonly StackPanel Body = new() { Spacing = 2, Margin = new Thickness(12, 8, 12, 10) };
    readonly TextBlock arrow;
    public Section(string title, string? offKey = null, bool open = true, Control? accessory = null)
    {
        var header = new DockPanel { Background = Ui.Panel2, Height = 32, LastChildFill = true };
        arrow = Ui.Label(open ? "⌄" : "›", 12, Ui.Dim, FontWeight.Bold);
        arrow.Width = 14; arrow.TextAlignment = TextAlignment.Center;
        arrow.Margin = new Thickness(10, open ? -5 : 0, 4, 0);
        DockPanel.SetDock(arrow, Dock.Left); header.Children.Add(arrow);
        if (offKey != null)
        {
            var sw = new Switch { Margin = new Thickness(0, 0, 12, 0) };
            ToolTip.SetTip(sw, "Turn this panel's settings on or off");
            DockPanel.SetDock(sw, Dock.Right); header.Children.Add(sw);
            void sync() { sw.IsOn = !AppState.Current.Settings.off.GetValueOrDefault(offKey); Body.Opacity = sw.IsOn ? 1 : 0.45; }
            sw.Toggled += on =>
            {
                var s = AppState.Current.Settings;
                if (on) s.off.Remove(offKey); else s.off[offKey] = true;
                Body.Opacity = on ? 1 : 0.45;
                AppState.Current.Commit(on ? title + " On" : title + " Off");
            };
            Refreshers.Add(sync); sync();
        }
        if (accessory != null) { DockPanel.SetDock(accessory, Dock.Right); header.Children.Add(accessory); }
        header.Children.Add(Ui.Label(title, 12, Ui.Text, FontWeight.SemiBold));
        header.Cursor = new Cursor(StandardCursorType.Hand);
        header.PointerPressed += (_, e) => { if (e.Source is TextBlock || e.Source == header) Toggle(); };
        Children.Add(header);
        Children.Add(Body);
        Children.Add(new Border { Height = 1, Background = Ui.Line });
        Body.IsVisible = open;
    }
    public readonly List<Action> Refreshers = new();
    void Toggle() { Body.IsVisible = !Body.IsVisible; arrow.Text = Body.IsVisible ? "⌄" : "›"; arrow.Margin = new Thickness(10, Body.IsVisible ? -5 : 0, 4, 0); }
    public void Add(Control c) => Body.Children.Add(c);
}

/// Small helper to make gradient brushes for sliders.
public static class Grad
{
    public static IBrush Of(params string[] colors)
    {
        var g = new LinearGradientBrush { StartPoint = new RelativePoint(0, 0.5, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 0.5, RelativeUnit.Relative) };
        for (int i = 0; i < colors.Length; i++) g.GradientStops.Add(new GradientStop(Color.Parse(colors[i]), colors.Length == 1 ? 0 : (double)i / (colors.Length - 1)));
        return g;
    }
    public static IBrush Hue(double h, double s = 0.8, double v = 0.9) => new SolidColorBrush(HsvColor.ToRgb(h % 360, s, v));
    public static string HueHex(double h, double s = 0.8, double v = 0.9) { var c = HsvColor.ToRgb(((h % 360) + 360) % 360, s, v); return $"#{c.R:X2}{c.G:X2}{c.B:X2}"; }
}
