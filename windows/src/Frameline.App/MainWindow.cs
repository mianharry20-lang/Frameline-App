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
    readonly Border toast = new() { IsVisible = false, Background = new SolidColorBrush(Color.FromArgb(230, 30, 32, 36)), CornerRadius = new CornerRadius(8), Padding = new Thickness(16, 8), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 0, 110), IsHitTestVisible = false };
    readonly TextBlock toastText = new() { Foreground = Brushes.White, FontSize = 13 };
    readonly Border busy = new() { IsVisible = false, Background = new SolidColorBrush(Color.FromArgb(230, 30, 32, 36)), CornerRadius = new CornerRadius(8), Padding = new Thickness(16, 10), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 60, 0, 0) };
    readonly TextBlock busyText = new() { Foreground = Brushes.White, FontSize = 13 };
    readonly List<ToggleButton> tabs = new();
    DispatcherTimer? toastTimer;

    public MainWindow(AppState state, bool startEmpty = false)
    {
        Instance = this; S = state;
        Title = "Frameline"; Width = 1480; Height = 920; MinWidth = 1100; MinHeight = 680;
        Background = Ui.Bg;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        try { Icon = new WindowIcon(Avalonia.Platform.AssetLoader.Open(new Uri("avares://Frameline/Assets/icon-256.png"))); } catch { }

        Library = new LibraryView(); Develop = new DevelopView { IsVisible = false }; Cull = new CullView { IsVisible = false };
        var root = new DockPanel();
        var top = new DockPanel { Background = Ui.Panel, Height = 46 };
        var brand = Ui.Label("Frameline", 16, Ui.Accent, FontWeight.Bold); brand.Margin = new Thickness(16, 0, 24, 0);
        DockPanel.SetDock(brand, Dock.Left); top.Children.Add(brand);
        var tabRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 0, 16, 0) };
        foreach (var (t, m, key) in new[] { ("Library", Module.Library, "G"), ("Develop", Module.Develop, "D"), ("AI Culling", Module.Cull, "C") })
        {
            var b = new ToggleButton { Content = t, FontSize = 13, Padding = new Thickness(16, 6), IsChecked = m == Module.Library };
            ToolTip.SetTip(b, $"{t} ({key})");
            var mm = m; b.Click += (_, _) => S.Module = mm;
            tabs.Add(b); tabRow.Children.Add(b);
        }
        top.Children.Add(tabRow);
        DockPanel.SetDock(top, Dock.Top); root.Children.Add(top);
        var body = new Grid();
        body.Children.Add(Library); body.Children.Add(Develop); body.Children.Add(Cull);
        toast.Child = toastText; busy.Child = busyText;
        body.Children.Add(toast); body.Children.Add(busy);
        root.Children.Add(body);
        Content = root;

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
            var saved = Prefs.Str("library");
            if (saved != null && Directory.Exists(saved)) S.OpenLibrary(saved);
            else await ChooseLibrary(first: true);
        };
    }

    Module shown = Module.Library;
    void SyncModule()
    {
        if (S.Module == shown) return;
        shown = S.Module;
        Library.IsVisible = shown == Module.Library; Develop.IsVisible = shown == Module.Develop; Cull.IsVisible = shown == Module.Cull;
        for (int i = 0; i < tabs.Count; i++) tabs[i].IsChecked = i == (int)shown;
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
        var msg = "Where should Frameline keep your library (the copied photos and all edits)?\n\nThis is a separate “Frameline Windows” library: the Mac library is not touched." +
            (gd != null ? "\n\nGoogle Drive keeps it backed up, but your clients’ photos are then also stored in your Google account." : "");
        int c = await Dialogs.Choose("Frameline Library", msg, options.ToArray());
        string? folder = null;
        string label = c >= 0 && c < options.Count ? options[c] : "";
        if (label.StartsWith("Google")) folder = Path.Combine(gd!, LibraryLocations.FolderName);
        else if (label.StartsWith("Pictures")) folder = Path.Combine(LibraryLocations.Pictures, LibraryLocations.FolderName);
        else if (label.StartsWith("Choose")) { var f = await Dialogs.OpenFolder("Choose a folder for the Frameline library"); if (f != null) folder = Path.GetFileName(f) == LibraryLocations.FolderName ? f : Path.Combine(f, LibraryLocations.FolderName); }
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
