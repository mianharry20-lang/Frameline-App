using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Themes.Fluent;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Controls.Presenters;
using Avalonia.Controls.Primitives;

namespace Frameline.App;

public static class Program
{
    public static string[] Args = Array.Empty<string>();

    [STAThread]
    public static int Main(string[] args)
    {
        Args = args;
        L.Load();
        Ai.Start();
        // Writes this computer's Computer ID (shown on the activation screen) into a file; used by the build machine.
        int c = Array.IndexOf(args, "--computer-id");
        if (c >= 0 && c + 1 < args.Length) { File.WriteAllText(args[c + 1], Frameline.Licensing.License.ComputerId(Frameline.Licensing.License.ThisMachine())); return 0; }
        return BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
    }
    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App>().UsePlatformDetect().WithInterFont().LogToTrace();
}

public sealed class App : Application
{
    public override void Initialize()
    {
        Styles.Add(new FluentTheme());
        RequestedThemeVariant = Avalonia.Styling.ThemeVariant.Dark;
        Theme.Apply(this);
    }
    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime d)
        {
            int i = Array.IndexOf(Program.Args, "--selftest");
            var (license, _) = Frameline.Licensing.LicenseStore.Current();
            if (license != Frameline.Licensing.LicenseState.Valid)
            {
                if (i >= 0)
                {
                    string f = i + 1 < Program.Args.Length ? Program.Args[i + 1] : Path.Combine(Path.GetTempPath(), "bildfang-selftest.txt");
                    File.WriteAllText(f, "FAIL not activated: " + license + "\nRESULT FAIL\n");
                    d.ShutdownMode = ShutdownMode.OnExplicitShutdown;
                    Avalonia.Threading.Dispatcher.UIThread.Post(() => d.Shutdown(3));
                    base.OnFrameworkInitializationCompleted();
                    return;
                }
                // not activated: the free trial runs the full app for 7 days, then the window locks
                var trial = TrialStore.Current();
                if (trial.Phase == Frameline.Licensing.TrialPhase.Active)
                {
                    var tw = new MainWindow(new AppState(), trial: trial);
                    d.MainWindow = tw;
                    WatchTrial(d);
                }
                else Lock(d, license, trial);
                base.OnFrameworkInitializationCompleted();
                return;
            }
            var state = new AppState();
            if (i >= 0)
            {
                string outFile = i + 1 < Program.Args.Length ? Program.Args[i + 1] : Path.Combine(Path.GetTempPath(), "bildfang-selftest.txt");
                var w = new MainWindow(state, startEmpty: true);
                d.MainWindow = w;
                w.Opened += async (_, _) => { int code = await SelfTest.Run(state, w, outFile); d.Shutdown(code); };
            }
            else if (Array.IndexOf(Program.Args, "--shot") is int si && si >= 0 && si + 1 < Program.Args.Length)
            {
                // build machine: a picture of the main window (e.g. to check the Urdu interface)
                var w = new MainWindow(state) { Width = 1440, Height = 900 };
                d.MainWindow = w;
                w.Opened += async (_, _) =>
                {
                    await Task.Delay(3000);
                    try
                    {
                        var px = new Avalonia.PixelSize((int)w.Bounds.Width, (int)w.Bounds.Height);
                        using var rtb = new Avalonia.Media.Imaging.RenderTargetBitmap(px);
                        rtb.Render(w);
                        rtb.Save(Program.Args[si + 1]);
                    }
                    catch (Exception e) { File.WriteAllText(Program.Args[si + 1] + ".txt", e.ToString()); }
                    d.Shutdown(0);
                };
            }
            else d.MainWindow = new MainWindow(state);
        }
        base.OnFrameworkInitializationCompleted();
    }

    /// Shows the activation window instead of the app; once the keys are in, the app opens.
    static void Lock(IClassicDesktopStyleApplicationLifetime d, Frameline.Licensing.LicenseState license, Frameline.Licensing.TrialStatus trial)
    {
        var aw = new ActivationWindow(license, trial);
        aw.Activated += () =>
        {
            var main = new MainWindow(new AppState());
            d.MainWindow = main; main.Show(); aw.Close();
        };
        var old = d.MainWindow;
        d.MainWindow = aw;
        if (old != null) { aw.Show(); old.Close(); }
    }

    /// While the trial runs, checks every 20 minutes whether it has ended (the app may stay open for days).
    static void WatchTrial(IClassicDesktopStyleApplicationLifetime d)
    {
        var timer = new Avalonia.Threading.DispatcherTimer { Interval = TimeSpan.FromMinutes(20) };
        timer.Tick += (_, _) =>
        {
            if (Frameline.Licensing.LicenseStore.Current().state == Frameline.Licensing.LicenseState.Valid) { timer.Stop(); return; }
            var t = TrialStore.Current();
            if (d.MainWindow is MainWindow m) m.ShowTrial(t);
            if (t.Phase == Frameline.Licensing.TrialPhase.Ended)
            {
                timer.Stop();
                Lock(d, Frameline.Licensing.LicenseState.Missing, t);
            }
        };
        timer.Start();
    }
}

/// The Mac "Crystal" look for the standard controls: glass fills, hairline rims, ice-blue accent.
static class Theme
{
    public static void Apply(Application app)
    {
        var r = app.Resources;
        Color A(string hex) => Color.Parse(hex);
        r["SystemAccentColor"] = Ui.AccentColor;
        r["SystemAccentColorLight1"] = A("#8AD3FF"); r["SystemAccentColorLight2"] = A("#A9DFFF"); r["SystemAccentColorLight3"] = A("#C8EBFF");
        r["SystemAccentColorDark1"] = A("#4FB0EC"); r["SystemAccentColorDark2"] = A("#3696D2"); r["SystemAccentColorDark3"] = A("#1F7AB4");
        r["ControlCornerRadius"] = new CornerRadius(6);
        r["OverlayCornerRadius"] = new CornerRadius(10);
        var clear = Brushes.Transparent;
        void set(string key, object v) => r[key] = v;
        foreach (var k in new[] { "ButtonBorderBrush", "ButtonBorderBrushPointerOver", "ButtonBorderBrushPressed", "ButtonBorderBrushDisabled",
                                  "ToggleButtonBorderBrush", "ToggleButtonBorderBrushPointerOver", "ToggleButtonBorderBrushPressed",
                                  "ToggleButtonBorderBrushChecked", "ToggleButtonBorderBrushCheckedPointerOver", "ToggleButtonBorderBrushCheckedPressed" }) set(k, clear);
        set("ButtonBackground", Ui.FillStrong); set("ButtonBackgroundPointerOver", new SolidColorBrush(A("#33FFFFFF"))); set("ButtonBackgroundPressed", Ui.Fill);
        set("ButtonForeground", Ui.Text); set("ButtonForegroundPointerOver", Ui.Strong); set("ButtonForegroundPressed", Ui.Text);
        set("ToggleButtonBackground", Ui.FillStrong); set("ToggleButtonBackgroundPointerOver", new SolidColorBrush(A("#33FFFFFF"))); set("ToggleButtonBackgroundPressed", Ui.Fill);
        set("ToggleButtonForeground", Ui.Text); set("ToggleButtonForegroundPointerOver", Ui.Strong);
        set("ToggleButtonBackgroundChecked", Ui.AccentGradient); set("ToggleButtonBackgroundCheckedPointerOver", Ui.AccentGradient); set("ToggleButtonBackgroundCheckedPressed", Ui.AccentGradient);
        set("ToggleButtonForegroundChecked", Brushes.White); set("ToggleButtonForegroundCheckedPointerOver", Brushes.White); set("ToggleButtonForegroundCheckedPressed", Brushes.White);
        set("ComboBoxBackground", Ui.Fill); set("ComboBoxBackgroundPointerOver", Ui.FillStrong); set("ComboBoxBorderBrush", Ui.GlassEdge); set("ComboBoxBorderBrushPointerOver", Ui.GlassEdge);
        set("ComboBoxDropDownBackground", Ui.DialogBg); set("ComboBoxDropDownBorderBrush", Ui.GlassEdge);
        set("TextControlBackground", Ui.Fill); set("TextControlBackgroundPointerOver", Ui.FillStrong); set("TextControlBackgroundFocused", new SolidColorBrush(A("#40000000")));
        set("TextControlBorderBrush", Ui.GlassEdge); set("TextControlBorderBrushPointerOver", Ui.GlassEdge); set("TextControlBorderBrushFocused", Ui.Accent);
        set("SliderTrackFill", Ui.FillStrong); set("SliderTrackFillPointerOver", Ui.FillStrong); set("SliderTrackValueFill", Ui.AccentGradient); set("SliderTrackValueFillPointerOver", Ui.AccentGradient);
        set("SliderThumbBackground", Brushes.White); set("SliderThumbBackgroundPointerOver", Brushes.White); set("SliderThumbBackgroundPressed", Brushes.White);
        set("MenuFlyoutPresenterBackground", Ui.DialogBg); set("MenuFlyoutPresenterBorderBrush", Ui.GlassEdge);
        set("ToolTipBackground", Ui.DialogBg); set("ToolTipBorderBrush", Ui.GlassEdge); set("ToolTipForeground", Ui.Text);
        set("CheckBoxCheckBackgroundFillChecked", Ui.Accent); set("CheckBoxCheckBackgroundFillCheckedPointerOver", Ui.Accent);
        set("CheckBoxCheckBackgroundStrokeChecked", Ui.Accent); set("CheckBoxCheckGlyphForegroundChecked", Brushes.White);
        set("ListBoxItemBackgroundSelected", Ui.FillStrong); set("ListBoxItemBackgroundSelectedPointerOver", Ui.FillStrong);

        // the prominent button: accent gradient, white text, in every state
        foreach (var state in new[] { "", ":pointerover", ":pressed" })
        {
            var st = new Style(x => (state == "" ? x.OfType<Button>().Class("accent") : x.OfType<Button>().Class("accent").Class(state)).Template().OfType<ContentPresenter>().Name("PART_ContentPresenter"));
            st.Setters.Add(new Setter(ContentPresenter.BackgroundProperty, Ui.AccentGradient));
            st.Setters.Add(new Setter(ContentPresenter.ForegroundProperty, Brushes.White));
            app.Styles.Add(st);
        }
        // module tabs: transparent until selected
        foreach (var state in new[] { "", ":pointerover", ":pressed" })
        {
            var st = new Style(x => (state == "" ? x.OfType<ToggleButton>().Class("tab") : x.OfType<ToggleButton>().Class("tab").Class(state)).Not(y => y.Class(":checked")).Template().OfType<ContentPresenter>().Name("PART_ContentPresenter"));
            st.Setters.Add(new Setter(ContentPresenter.BackgroundProperty, state == ":pointerover" ? Ui.Fill : Brushes.Transparent));
            st.Setters.Add(new Setter(ContentPresenter.ForegroundProperty, state == ":pointerover" ? Ui.Strong : Ui.Dim));
            app.Styles.Add(st);
        }
        var font = new Style(x => x.OfType<TopLevel>());
        font.Setters.Add(new Setter(Avalonia.Controls.Documents.TextElement.FontFamilyProperty, new FontFamily("Segoe UI Variable Text, Segoe UI, Inter, sans-serif")));
        app.Styles.Add(font);
    }
}
