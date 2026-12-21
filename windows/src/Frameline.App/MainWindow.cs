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

public sealed class MainWindow : Window
{
    public static MainWindow Instance = null!;
    readonly AppState S;
    public readonly LibraryView Library;
    public readonly DevelopView Develop;
    public readonly CullView Cull;
    readonly Border toast = new() { IsVisible = false, Background = new SolidColorBrush(Color.FromArgb(235, 34, 37, 45)), BorderBrush = Ui.GlassEdge, BorderThickness = new Thickness(0.8), CornerRadius = new CornerRadius(12), Padding = new Thickness(16, 8), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 0, 110), IsHitTestVisible = false };
    readonly TextBlock toastText = new() { Foreground = Brushes.White, FontSize = 13 };
    readonly Border busy = new() { IsVisible = false, Background = new SolidColorBrush(Color.FromArgb(235, 34, 37, 45)), BorderBrush = Ui.GlassEdge, BorderThickness = new Thickness(0.8), CornerRadius = new CornerRadius(12), Padding = new Thickness(16, 10), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 60, 0, 0) };
    readonly TextBlock busyText = new() { Foreground = Brushes.White, FontSize = 13 };
    readonly List<(Module module, ToggleButton button)> tabs = new();
    DispatcherTimer? toastTimer;

    /// Shows or hides the free-trial bar.
    public void ShowTrial(Frameline.Licensing.TrialStatus? t)
    {
        trialBar.IsVisible = t is { Phase: Frameline.Licensing.TrialPhase.Active };
        if (t != null) trialText.Text = Frameline.Licensing.Trial.Message(t) + "  ·  everything works, nothing is limited";
    }

    void EnterKeys()
    {
        var aw = new ActivationWindow(Frameline.Licensing.LicenseState.Missing, TrialStore.Current(), duringTrial: true);
        aw.Activated += () => { aw.Close(); ShowTrial(null); Flash("Bildfang is activated. Thank you!"); };
        _ = aw.ShowDialog(this);
    }

    readonly Border trialBar = new() { IsVisible = false, Background = new SolidColorBrush(Color.FromArgb(38, 107, 199, 255)), BorderBrush = new SolidColorBrush(Color.FromArgb(70, 107, 199, 255)), BorderThickness = new Thickness(0, 0, 0, 0.8), Padding = new Thickness(16, 6) };
    readonly TextBlock trialText = new() { FontSize = 12.5, FontWeight = FontWeight.SemiBold, Foreground = Ui.Strong, VerticalAlignment = VerticalAlignment.Center };

    public MainWindow(AppState state, bool startEmpty = false, Frameline.Licensing.TrialStatus? trial = null)
    {
        Instance = this; S = state;
        Title = "Bildfang"; Width = 1480; Height = 920; MinWidth = 1100; MinHeight = 680;
        // the Mac look: a dark cool backdrop (Windows 11 Mica shows through a little) and the toolbar in the title bar
        Background = Ui.Backdrop();
        TransparencyLevelHint = new[] { WindowTransparencyLevel.Mica, WindowTransparencyLevel.None };
        ExtendClientAreaToDecorationsHint = true;
        ExtendClientAreaTitleBarHeightHint = 52;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        try { Icon = new WindowIcon(Avalonia.Platform.AssetLoader.Open(new Uri("avares://Bildfang/Assets/icon-256.png"))); } catch { }
        Opened += (_, _) => { if (ActualTransparencyLevel == WindowTransparencyLevel.Mica) Background = Ui.Backdrop(215); };

        Library = new LibraryView(); Develop = new DevelopView { IsVisible = false }; Cull = new CullView { IsVisible = false };
        var root = new DockPanel();
        var top = new Grid { Background = Ui.Bar, Height = 52, ColumnDefinitions = new ColumnDefinitions("*,Auto,*") };
        // brand
        var brand = brandPanel;
        RefreshBrand();
        Branding.Changed += RefreshBrand;
        brandPanel.PointerPressed += (_, e) => { if (e.ClickCount == 2) { e.Handled = true; _ = BrandingDialog.Show(); } };
        top.Children.Add(brand);
        // module switcher: a pill with the selected tab in the accent gradient
        var tabRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2 };
        foreach (var (t, m, key) in new[] { ("▦  Library", Module.Library, "G"), ("◈  AI Culling", Module.Cull, "C"), ("≡  Develop", Module.Develop, "D") })
        {
            var b = new ToggleButton { Content = t, FontSize = 13, FontWeight = FontWeight.SemiBold, Padding = new Thickness(18, 6), IsChecked = m == Module.Library, CornerRadius = new CornerRadius(14) };
            b.Classes.Add("tab");
            ToolTip.SetTip(b, $"{t.Substring(3)} ({key})");
            var mm = m; b.Click += (_, _) => { S.Module = mm; SyncModule(true); };
            tabs.Add((mm, b)); tabRow.Children.Add(b);
        }
        var pill = new Border { Child = tabRow, CornerRadius = new CornerRadius(17), Padding = new Thickness(2), Background = new SolidColorBrush(Color.FromArgb(70, 0, 0, 0)), BorderBrush = Ui.GlassEdge, BorderThickness = new Thickness(0.8), VerticalAlignment = VerticalAlignment.Center };
        Grid.SetColumn(pill, 1); top.Children.Add(pill);
        // import / export
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 16, 0) };
        var imp = Ui.Button("⤓  Import", () => _ = Library.ImportDialog(), "Add photos: edit them where they are (NAS / disk) or copy them in (Ctrl+Shift+I)"); imp.Margin = new Thickness(0);
        var exp = Ui.Button("⤴  Export", () => _ = ExportDialog.Show(), "Export the selected photos (Ctrl+Shift+E)"); exp.Margin = new Thickness(0);
        var more = new Button { Content = "⋯", FontSize = 15, Padding = new Thickness(10, 2), Background = Ui.Fill, Foreground = Ui.Text, CornerRadius = new CornerRadius(8) };
        ToolTip.SetTip(more, "More: studio branding, updates, version");
        var mf = new MenuFlyout();
        var brandItem = new MenuItem { Header = "Studio Branding…" }; brandItem.Click += (_, _) => _ = BrandingDialog.Show(); mf.Items.Add(brandItem);
        mf.Items.Add(new Separator());
        var upd = new MenuItem { Header = "Check for Updates…" }; upd.Click += (_, _) => _ = UpdateDialog.Show(); mf.Items.Add(upd);
        var autoUpd = new MenuItem { Header = "Check for Updates Automatically", ToggleType = MenuItemToggleType.CheckBox, IsChecked = UpdateDialog.Auto };
        autoUpd.Click += (_, _) => { UpdateDialog.Auto = !UpdateDialog.Auto; autoUpd.IsChecked = UpdateDialog.Auto; };
        mf.Items.Add(autoUpd);
        var ver = new MenuItem { Header = $"Bildfang {UpdateDialog.Current}", IsEnabled = false }; mf.Items.Add(ver);
        more.Flyout = mf;
        actions.Children.Add(imp); actions.Children.Add(exp); actions.Children.Add(more);
        Grid.SetColumn(actions, 2); top.Children.Add(actions);
        PropertyChanged += (_, e) => { if (e.Property == WindowDecorationMarginProperty) actions.Margin = new Thickness(0, 0, 16 + WindowDecorationMargin.Right, 0); };
        // the bar drags the window, double-click maximises (it sits where the title bar was)
        top.PointerPressed += (_, e) =>
        {
            if (e.Source != top && e.Source != brand && e.Source is not TextBlock) return;
            if (!e.GetCurrentPoint(top).Properties.IsLeftButtonPressed) return;
            if (e.ClickCount == 2) WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
            else BeginMoveDrag(e);
        };
        DockPanel.SetDock(top, Dock.Top); root.Children.Add(top);
        // free trial: days left, Buy now (opens the order page with this computer's ID) and Enter keys
        var trialRow = new DockPanel();
        var trialBtns = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var buyNow = Ui.Button("Buy now", () => { }, "Open the order page with this computer's ID filled in", prominent: true);
        buyNow.Click += async (_, _) =>
        {
            var link = TrialStore.BuyLink;
            if (link.Length > 0) { _ = Launcher.LaunchUriAsync(new Uri(link)); return; }
            EnterKeys();   // no website address yet: the activation window shows the ID, Copy and the steps
            await Task.CompletedTask;
        };
        var keys = Ui.Button("Enter keys", EnterKeys, "Activate with the product key and licence key from your email");
        trialBtns.Children.Add(buyNow); trialBtns.Children.Add(keys);
        DockPanel.SetDock(trialBtns, Dock.Right); trialRow.Children.Add(trialBtns); trialRow.Children.Add(trialText);
        trialBar.Child = trialRow;
        DockPanel.SetDock(trialBar, Dock.Top); root.Children.Add(trialBar);
        ShowTrial(trial);
        var body = new Grid();
        body.Children.Add(Library); body.Children.Add(Develop); body.Children.Add(Cull);
        toast.Child = toastText; busy.Child = busyText;
        body.Children.Add(toast); body.Children.Add(busy);
        root.Children.Add(body);
        var shell = new Grid();
        shell.Children.Add(root);
        Content = shell;

        S.Toast += Flash;
        S.Busy += m => { busy.IsVisible = m != null; busyText.Text = m ?? ""; };
        S.Changed += SyncModule;
        AddHandler(KeyDownEvent, OnKey, Avalonia.Interactivity.RoutingStrategies.Tunnel);
        DragDrop.SetAllowDrop(this, true);
        AddHandler(DragDrop.DropEvent, (_, e) =>
        {
            var files = e.DataTransfer.TryGetFiles()?.Select(f => f.TryGetLocalPath()).Where(p => p != null).Select(p => p!).ToList();
            if (files is not { Count: > 0 }) return;
            if (files.All(f => PresetImport.FileExtensions.Contains(Path.GetExtension(f).TrimStart('.').ToLowerInvariant()) && !Codec.IsRaw(f))) S.ImportPresets(files);
            else S.ImportPaths(files);
        });
        Closing += (_, _) => { S.Library?.SaveNow(); };
        if (!startEmpty) Opened += async (_, _) =>
        {
            bool splash = Branding.SplashOn && !Branding.Automated;
            if (splash) _ = RunSplash(shell, Branding.NextQuote());
            if (!Branding.Automated) _ = UpdateDialog.AutoCheck(() => splashOn || BrandingDialog.IsOpen || choosingLibrary || !IsActive);
            var saved = Prefs.Str("library");
            if (saved != null && Directory.Exists(saved)) S.OpenLibrary(saved);
            else { choosingLibrary = true; try { await ChooseLibrary(first: true); } finally { choosingLibrary = false; } }
            if (!splash) { await Task.Delay(800); await AskBrandingIfNeeded(); }
        };
    }

    // MARK: studio branding (top bar) and the welcome screen
    readonly StackPanel brandPanel = new() { Orientation = Orientation.Horizontal, Spacing = 9, Margin = new Thickness(16, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, Background = Brushes.Transparent };
    bool splashOn, choosingLibrary;

    static Avalonia.Media.Imaging.Bitmap? AppIcon()
    {
        try { return new Avalonia.Media.Imaging.Bitmap(Avalonia.Platform.AssetLoader.Open(new Uri("avares://Bildfang/Assets/icon-256.png"))); } catch { return null; }
    }

    void RefreshBrand()
    {
        brandPanel.Children.Clear();
        var custom = Branding.Logo();
        var pic = custom ?? AppIcon();
        if (pic != null)
        {
            var img = new Image { Width = custom != null ? 34 : 28, Height = 28, Stretch = Stretch.Uniform, Source = pic };
            brandPanel.Children.Add(custom != null ? img : new Border { CornerRadius = new CornerRadius(7), ClipToBounds = true, Child = img });
        }
        var names = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Spacing = -2 };
        bool own = Branding.Name != "";
        var title = Ui.Label(own ? Branding.Name : "Bildfang", 14, Ui.Strong, FontWeight.Bold); title.MaxWidth = 260;
        names.Children.Add(title);
        names.Children.Add(Ui.Label(own ? "Bildfang" : "by Haris", 9.5, Ui.Dim));
        brandPanel.Children.Add(names);
        ToolTip.SetTip(brandPanel, "Double-click to set your studio name and logo");
    }

    async Task AskBrandingIfNeeded()
    {
        if (Branding.Asked || Branding.Automated || S.Library == null || splashOn || BrandingDialog.IsOpen) return;
        await BrandingDialog.Show(firstStart: true);
    }

    /// Motivational line while the library opens (at least 2.6 s, at most 8 s), then the studio's welcome, then a fade.
    async Task RunSplash(Grid shell, string quote)
    {
        splashOn = true;
        var bg = new LinearGradientBrush
        {
            StartPoint = new RelativePoint(0, 0, RelativeUnit.Relative), EndPoint = new RelativePoint(1, 1, RelativeUnit.Relative),
            GradientStops = { new GradientStop(Color.Parse("#0D1119"), 0), new GradientStop(Color.Parse("#17122A"), 1) },
        };
        var layer = new Grid { Background = bg, Opacity = 1 };
        layer.Transitions = new Avalonia.Animation.Transitions { new Avalonia.Animation.DoubleTransition { Property = OpacityProperty, Duration = TimeSpan.FromMilliseconds(700) } };
        // phase 1: the quote
        var q = new StackPanel { Spacing = 22, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, MaxWidth = 760, Opacity = 0 };
        q.Transitions = new Avalonia.Animation.Transitions { new Avalonia.Animation.DoubleTransition { Property = OpacityProperty, Duration = TimeSpan.FromMilliseconds(600) } };
        q.Children.Add(new TextBlock { Text = "\u201C" + quote + "\u201D", FontFamily = new FontFamily("Georgia, Cambria, Times New Roman, serif"), FontSize = 30, FontStyle = FontStyle.Italic, Foreground = Brushes.White, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center });
        q.Children.Add(new ProgressBar { IsIndeterminate = true, Width = 140, Height = 3, MinHeight = 3, HorizontalAlignment = HorizontalAlignment.Center, Foreground = Ui.AccentGradient, Background = Ui.Fill });
        layer.Children.Add(q);
        shell.Children.Add(layer);
        await Task.Delay(30); q.Opacity = 1;
        var t0 = DateTime.UtcNow;
        bool hasSaved = Prefs.Str("library") is { } p && Directory.Exists(p);
        while (true)
        {
            double el = (DateTime.UtcNow - t0).TotalSeconds;
            if (el >= 8 || (el >= 2.6 && (S.Library != null || !hasSaved || choosingLibrary))) break;
            await Task.Delay(100);
        }
        // phase 2: welcome with the studio's logo and name
        q.Opacity = 0; await Task.Delay(450);
        layer.Children.Remove(q);
        var welcome = new StackPanel { Spacing = 14, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Opacity = 0 };
        welcome.Transitions = new Avalonia.Animation.Transitions { new Avalonia.Animation.DoubleTransition { Property = OpacityProperty, Duration = TimeSpan.FromMilliseconds(600) } };
        var custom = Branding.Logo();
        if ((custom ?? AppIcon()) is { } pic)
        {
            var img = new Image { Width = 150, Height = 150, Stretch = Stretch.Uniform, Source = pic, HorizontalAlignment = HorizontalAlignment.Center };
            welcome.Children.Add(custom != null ? img : new Border { CornerRadius = new CornerRadius(32), ClipToBounds = true, Child = img, HorizontalAlignment = HorizontalAlignment.Center });
        }
        welcome.Children.Add(new TextBlock { Text = Branding.Name != "" ? "Welcome, " + Branding.Name : "Welcome to Bildfang", FontSize = 30, FontWeight = FontWeight.SemiBold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, MaxWidth = 800 });
        if (Branding.Tagline != "") welcome.Children.Add(new TextBlock { Text = Branding.Tagline, FontSize = 15, Foreground = Ui.Dim, HorizontalAlignment = HorizontalAlignment.Center });
        layer.Children.Add(welcome);
        await Task.Delay(30); welcome.Opacity = 1;
        await Task.Delay(1700);
        // fade out into the app
        layer.Opacity = 0; await Task.Delay(750);
        shell.Children.Remove(layer);
        splashOn = false;
        await AskBrandingIfNeeded();
    }

    Module shown = Module.Library;
    void SyncModule() => SyncModule(false);
    void SyncModule(bool force)
    {
        if (S.Module == shown && !force) return;
        shown = S.Module;
        Library.IsVisible = shown == Module.Library; Develop.IsVisible = shown == Module.Develop; Cull.IsVisible = shown == Module.Cull;
        foreach (var (m, b) in tabs) b.IsChecked = m == shown;
    }

    public void Flash(string msg)
    {
        toastText.Text = msg; toast.IsVisible = true;
        toastTimer?.Stop();
        toastTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2.6) };
        toastTimer.Tick += (_, _) => { toast.IsVisible = false; toastTimer?.Stop(); };
        toastTimer.Start();
    }

    // MARK: library location
    public async Task ChooseLibrary(bool first = false)
    {
        var gd = LibraryLocations.GoogleDrive;
        var options = new List<string>();
        if (gd != null) options.Add("Google Drive (synced)");
        options.Add("Pictures folder (this PC only)");
        options.Add("Choose a folder…");
        if (!first) options.Add("Cancel");
        var msg = "Where should Bildfang keep your library (the copied photos and all edits)?\n\nThis is a separate “Bildfang Windows” library: the Mac library is not touched." +
            (gd != null ? "\n\nGoogle Drive keeps it backed up, but your clients’ photos are then also stored in your Google account." : "");
        int c = await Dialogs.Choose("Bildfang Library", msg, options.ToArray());
        string? folder = null;
        string label = c >= 0 && c < options.Count ? options[c] : "";
        if (label.StartsWith("Google")) folder = Path.Combine(gd!, LibraryLocations.FolderName);
        else if (label.StartsWith("Pictures")) folder = Path.Combine(LibraryLocations.Pictures, LibraryLocations.FolderName);
        else if (label.StartsWith("Choose")) { var f = await Dialogs.OpenFolder("Choose a folder for the Bildfang library"); if (f != null) folder = Path.GetFileName(f) == LibraryLocations.FolderName ? f : Path.Combine(f, LibraryLocations.FolderName); }
        if (folder == null) { if (first && S.Library == null) S.OpenLibrary(Path.Combine(LibraryLocations.Pictures, LibraryLocations.FolderName)); return; }
        try { Directory.CreateDirectory(folder); S.OpenLibrary(folder); S.Flash("Library: " + folder); }
        catch (Exception e) { await Dialogs.Info("Library", "That folder cannot be used: " + e.Message); }
    }

    public async Task InstallPresets()
    {
        if (S.Library == null) return;
        int c = await Dialogs.Choose("Install Presets", "Install Lightroom / Camera Raw presets: .xmp, .lrtemplate, DNG presets, or a .zip pack. Or choose a whole folder.", "Choose Files…", "Choose Folder…", "Cancel");
        var paths = c switch
        {
            0 => await Dialogs.OpenFiles("Choose presets", true, ("Presets", PresetImport.FileExtensions)),
            1 => await Dialogs.OpenFolders("Choose a folder of presets"),
            _ => new(),
        };
        if (paths.Count > 0) S.ImportPresets(paths);
    }

    public async Task RemoveSelected()
    {
        var n = S.Targets.Count; if (n == 0) return;
        int c = await Dialogs.Choose($"Remove {n} photo{(n == 1 ? "" : "s")}?", "“Remove” takes them out of the catalog and keeps the files. “Delete Files” also moves the original files to the Recycle Bin.", "Remove", "Delete Files", "Cancel");
        if (c is 0 or 1) S.Remove(c == 1);
    }

    // MARK: keyboard (single keys like Lightroom; ignored while typing)
    void OnKey(object? sender, KeyEventArgs e)
    {
        if (splashOn) { e.Handled = true; return; }
        if (FocusManager?.GetFocusedElement() is TextBox) return;
        bool ctrl = e.KeyModifiers.HasFlag(KeyModifiers.Control), shift = e.KeyModifiers.HasFlag(KeyModifiers.Shift);
        bool handled = true;
        switch (e.Key)
        {
            case Key.G when !ctrl: S.Module = Module.Library; break;
            case Key.D when !ctrl: if (S.Active != null) S.Module = Module.Develop; break;
            case Key.C when !ctrl && !shift: S.Module = Module.Cull; break;
            case Key.Z when ctrl && shift: S.Redo(); break;
            case Key.Z when ctrl: S.Undo(); break;
            case Key.Y when ctrl: S.Redo(); break;
            case Key.C when ctrl && shift: _ = CopyDialog(); break;
            case Key.V when ctrl && shift: S.PasteSettings(); break;
            case Key.V when ctrl && e.KeyModifiers.HasFlag(KeyModifiers.Alt): S.ApplyPrevious(); break;
            case Key.E when ctrl && shift: _ = ExportDialog.Show(); break;
            case Key.I when ctrl && shift: _ = Library.ImportDialog(); break;
            case Key.U when ctrl: S.AutoTone(); break;
            case Key.B when ctrl: S.BalanceTone(); break;
            case Key.A when ctrl && S.Module == Module.Library: Library.SelectAll(); break;
            case Key.D when ctrl && S.Module == Module.Library: Library.SelectNone(); break;
            case Key.OemQuotes when ctrl: S.VirtualCopy(); break;
            case Key.Delete or Key.Back: _ = RemoveSelected(); break;
            case Key.Left or Key.Up when !ctrl: S.Step(-1); break;
            case Key.Right or Key.Down when !ctrl: S.Step(1); break;
            case >= Key.D0 and <= Key.D5 when !ctrl: S.SetRating(e.Key - Key.D0); break;
            case >= Key.NumPad0 and <= Key.NumPad5 when !ctrl: S.SetRating(e.Key - Key.NumPad0); break;
            case Key.D6: S.SetLabel("red"); break;
            case Key.D7: S.SetLabel("yellow"); break;
            case Key.D8: S.SetLabel("green"); break;
            case Key.D9: S.SetLabel("blue"); break;
            case Key.P when !ctrl: S.SetFlag(1); break;
            case Key.X when !ctrl && S.Tool == Tool.Crop: S.SwapCropOrientation(); break;
            case Key.X when !ctrl: S.SetFlag(-1); break;
            case Key.U when !ctrl: S.SetFlag(0); break;
            case Key.R when !ctrl: if (S.Active != null) { S.Module = Module.Develop; S.Tool = S.Tool == Tool.Crop ? Tool.None : Tool.Crop; } break;
            case Key.Q when !ctrl: if (S.Active != null) { S.Module = Module.Develop; S.Tool = S.Tool == Tool.Spot ? Tool.None : Tool.Spot; } break;
            case Key.M when !ctrl: if (S.Active != null) { S.Module = Module.Develop; S.Tool = S.Tool == Tool.Mask ? Tool.None : Tool.Mask; } break;
            case Key.W when !ctrl: if (S.Active != null) { S.Module = Module.Develop; S.Tool = S.Tool == Tool.WB ? Tool.None : Tool.WB; } break;
            case Key.O when !ctrl && S.Tool == Tool.Mask: S.ShowMaskOverlay = !S.ShowMaskOverlay; S.ScheduleRender(); S.Raise(); break;
            case Key.OemBackslash or Key.Oem5 when !ctrl: S.Before = !S.Before; S.ScheduleRender(); S.Raise(); break;
            case Key.Y when !ctrl: S.Split = !S.Split; S.ScheduleRender(); S.Raise(); break;
            case Key.Z when !ctrl: if (S.Module == Module.Develop) Develop.Canvas.ToggleZoom(); break;
            case Key.OemPlus or Key.Add when ctrl: Develop.Canvas.ZoomBy(1.25); break;
            case Key.OemMinus or Key.Subtract when ctrl: Develop.Canvas.ZoomBy(0.8); break;
            case Key.Enter when S.Tool == Tool.Crop: S.Tool = Tool.None; break;
            case Key.Escape: if (S.Tool == Tool.Crop) S.CancelCrop(); else if (S.Tool != Tool.None) S.Tool = Tool.None; else handled = false; break;
            default: handled = false; break;
        }
        e.Handled = handled;
    }

    async Task CopyDialog() { var g = await Dialogs.Groups("Copy Settings", "Copy"); if (g != null) S.CopySettings(g.Value.groups); }
}
