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
    public static readonly IBrush Bg = new SolidColorBrush(Color.Parse("#16171A"));
    public static readonly IBrush Panel = new SolidColorBrush(Color.Parse("#1E2024"));
    public static readonly IBrush Panel2 = new SolidColorBrush(Color.Parse("#26292E"));
    public static readonly IBrush Line = new SolidColorBrush(Color.Parse("#33363C"));
    public static readonly IBrush Text = new SolidColorBrush(Color.Parse("#E8E8EA"));
    public static readonly IBrush Dim = new SolidColorBrush(Color.Parse("#9A9DA4"));
    public static readonly IBrush Accent = new SolidColorBrush(Color.Parse("#E0A458"));
    public static readonly IBrush AccentSoft = new SolidColorBrush(Color.Parse("#40E0A458"));
    public static readonly IBrush Pick = new SolidColorBrush(Color.Parse("#4CC38A"));
    public static readonly IBrush Reject = new SolidColorBrush(Color.Parse("#E5534B"));
    public static readonly IBrush Canvas = new SolidColorBrush(Color.Parse("#101113"));

    public static TextBlock Label(string t, double size = 12, IBrush? color = null, FontWeight w = FontWeight.Normal) =>
        new() { Text = t, FontSize = size, Foreground = color ?? Text, FontWeight = w, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };

    public static Button Button(string t, Action click, string? tip = null, bool prominent = false)
    {
        var b = new Button { Content = t, FontSize = 12, Padding = new Thickness(10, 4), Margin = new Thickness(0, 0, 6, 0) };
        if (prominent) { b.Background = Accent; b.Foreground = Brushes.Black; }
        if (tip != null) ToolTip.SetTip(b, tip);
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
        var c = new ComboBox { Width = width, FontSize = 12, ItemsSource = list.Select(i => i.title).ToList() };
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

    public static Border Card(Control child, double pad = 10) => new() { Background = Panel, CornerRadius = new CornerRadius(6), Padding = new Thickness(pad), Child = child };
}

/// A Lightroom-style slider: label, value, double-click to reset; live while dragging, commit on release.
public sealed class FSlider : Grid
{
    readonly Slider slider;
    readonly TextBox valueBox;
    readonly Func<double> get;
    readonly Action<double> set;
    readonly double def;
    readonly int decimals;
    readonly string label;
    bool updating;
    public Action<string>? Committed;

    public FSlider(string label, Func<double> get, Action<double> set, double min = -100, double max = 100, double def = 0, double step = 1, int decimals = 0, IBrush? gradient = null)
    {
        this.get = get; this.set = set; this.def = def; this.decimals = decimals; this.label = label;
        ColumnDefinitions = new ColumnDefinitions("96,*,50");
        Margin = new Thickness(0, 1);
        var l = Ui.Label(label, 11.5, Ui.Dim);
        l.DoubleTapped += (_, _) => Reset();
        ToolTip.SetTip(l, "Double-click to reset");
        slider = new Slider { Minimum = min, Maximum = max, SmallChange = step, LargeChange = step * 10, Margin = new Thickness(4, -6), VerticalAlignment = VerticalAlignment.Center };
        if (gradient != null) slider.Background = gradient;
        valueBox = new TextBox { FontSize = 11, MinHeight = 22, Height = 22, Padding = new Thickness(4, 1), HorizontalContentAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center, BorderThickness = new Thickness(0), Background = Brushes.Transparent };
        Children.Add(l); Grid.SetColumn(slider, 1); Children.Add(slider); Grid.SetColumn(valueBox, 2); Children.Add(valueBox);
        slider.DoubleTapped += (_, _) => Reset();
        slider.PropertyChanged += (_, e) =>
        {
            if (e.Property != RangeBase.ValueProperty || updating) return;
            double v = Math.Round(slider.Value / step) * step;
            set(v); valueBox.Text = Format(v);
            AppState.Current.Interacting = dragging;
            if (!dragging) { AppState.Current.Interacting = false; Commit(); }
            else AppState.Current.Live();
        };
        slider.AddHandler(PointerPressedEvent, (_, _) => { dragging = true; AppState.Current.Interacting = true; }, Avalonia.Interactivity.RoutingStrategies.Tunnel, true);
        slider.AddHandler(PointerReleasedEvent, (_, _) => { if (!dragging) return; dragging = false; AppState.Current.Interacting = false; Commit(); }, Avalonia.Interactivity.RoutingStrategies.Tunnel, true);
        slider.AddHandler(PointerCaptureLostEvent, (_, _) => { if (!dragging) return; dragging = false; AppState.Current.Interacting = false; Commit(); }, Avalonia.Interactivity.RoutingStrategies.Bubble, true);
        valueBox.KeyDown += (_, e) => { if (e.Key == Key.Enter) ApplyText(); };
        valueBox.LostFocus += (_, _) => ApplyText();
        Refresh();
    }
    bool dragging;
    void Commit() { AppState.Current.ScheduleRender(); Committed?.Invoke(label); }
    void Reset() { set(def); Refresh(); Commit(); }
    void ApplyText()
    {
        if (double.TryParse(valueBox.Text?.Replace(',', '.').Replace("+", ""), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v))
        {
            v = Math.Clamp(v, slider.Minimum, slider.Maximum);
            if (Math.Abs(v - get()) > 1e-9) { set(v); Refresh(); Commit(); return; }
        }
        Refresh();
    }
    string Format(double v) => (v > 0 && slider.Minimum < 0 ? "+" : "") + v.ToString("F" + decimals, System.Globalization.CultureInfo.InvariantCulture);
    public void Refresh()
    {
        updating = true;
        double v = get(); slider.Value = v; valueBox.Text = Format(v);
        updating = false;
    }
}

/// A collapsible panel with an optional on/off switch (like Lightroom's panel switches).
public sealed class Section : StackPanel
{
    public readonly StackPanel Body = new() { Spacing = 0, Margin = new Thickness(10, 2, 10, 10) };
    readonly TextBlock arrow;
    public Section(string title, string? offKey = null, bool open = true, Control? accessory = null)
    {
        var header = new DockPanel { Background = Ui.Panel2, Height = 30, LastChildFill = true };
        arrow = Ui.Label(open ? "▾" : "▸", 11, Ui.Dim);
        arrow.Margin = new Thickness(8, 0, 4, 0);
        DockPanel.SetDock(arrow, Dock.Left); header.Children.Add(arrow);
        if (offKey != null)
        {
            var cb = new CheckBox { IsChecked = true, Margin = new Thickness(0, 0, 6, 0), MinWidth = 0, Padding = new Thickness(0) };
            ToolTip.SetTip(cb, "Turn this panel's settings on or off");
            DockPanel.SetDock(cb, Dock.Right); header.Children.Add(cb);
            void sync() { cb.Tag = "x"; cb.IsChecked = !AppState.Current.Settings.off.GetValueOrDefault(offKey); cb.Tag = null; }
            cb.IsCheckedChanged += (_, _) =>
            {
                if (cb.Tag != null) return;
                var s = AppState.Current.Settings;
                if (cb.IsChecked == true) s.off.Remove(offKey); else s.off[offKey] = true;
                AppState.Current.Commit(cb.IsChecked == true ? title + " On" : title + " Off");
            };
            Refreshers.Add(sync); sync();
        }
        if (accessory != null) { DockPanel.SetDock(accessory, Dock.Right); header.Children.Add(accessory); }
        header.Children.Add(Ui.Label(title, 12.5, Ui.Text, FontWeight.SemiBold));
        header.PointerPressed += (_, e) => { if (e.Source is TextBlock || e.Source == header) Toggle(); };
        Children.Add(header);
        Children.Add(Body);
        Body.IsVisible = open;
        Margin = new Thickness(0, 0, 0, 2);
    }
    public readonly List<Action> Refreshers = new();
    void Toggle() { Body.IsVisible = !Body.IsVisible; arrow.Text = Body.IsVisible ? "▾" : "▸"; }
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
