using Avalonia.VisualTree;
using Avalonia.Styling;
using Avalonia.Platform.Storage;
using Avalonia.Controls.Primitives;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;

namespace Frameline.App;

/// Small modal dialogs (text input, choices, setting groups) and file pickers.
public static class Dialogs
{
    public static Window Owner => MainWindow.Instance;

    static Window Make(string title, Control content, double width = 420)
    {
        var w = new Window
        {
            Title = title, Width = width, SizeToContent = SizeToContent.Height, CanResize = false, Background = Ui.DialogBg,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false,
            Content = new Border { Padding = new Thickness(18), Child = content },
        };
        return w;
    }

    public static async Task<string?> Prompt(string title, string message, string initial = "", string ok = "OK")
    {
        var box = new TextBox { Text = initial, Margin = new Thickness(0, 10) };
        string? result = null;
        var panel = new StackPanel();
        panel.Children.Add(Ui.Label(message, 12.5));
        panel.Children.Add(box);
        var w = Make(title, panel);
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        row.Children.Add(Ui.Button("Cancel", () => w.Close()));
        row.Children.Add(Ui.Button(ok, () => { result = box.Text; w.Close(); }, prominent: true));
        panel.Children.Add(row);
        box.KeyDown += (_, e) => { if (e.Key == Key.Enter) { result = box.Text; w.Close(); } };
        w.Opened += (_, _) => { box.Focus(); box.SelectAll(); };
        await w.ShowDialog(Owner);
        return string.IsNullOrWhiteSpace(result) ? null : result.Trim();
    }

    /// Returns the index of the chosen button, or -1 when closed.
    public static async Task<int> Choose(string title, string message, params string[] buttons)
    {
        int result = -1;
        var panel = new StackPanel();
        panel.Children.Add(new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap, FontSize = 12.5, Foreground = Ui.Text, Margin = new Thickness(0, 0, 0, 14) });
        var w = Make(title, panel, 460);
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        for (int i = 0; i < buttons.Length; i++) { int k = i; row.Children.Add(Ui.Button(buttons[i], () => { result = k; w.Close(); }, prominent: i == 0)); }
        panel.Children.Add(row);
        await w.ShowDialog(Owner);
        return result;
    }

    public static Task Info(string title, string message) => Choose(title, message, "OK");

    /// Lets the photographer choose setting groups (Copy / Sync / New Preset). Returns null when cancelled.
    public static async Task<(HashSet<string> groups, string name, string folder)?> Groups(string title, string ok, bool askName = false, IEnumerable<string>? folders = null)
    {
        var sel = SettingGroups.DefaultSelection;
        var panel = new StackPanel();
        TextBox? name = null; ComboBox? folder = null;
        if (askName)
        {
            name = new TextBox { Watermark = L.T("Preset name"), Margin = new Thickness(0, 0, 0, 8) };
            panel.Children.Add(name);
            var fl = (folders ?? Array.Empty<string>()).Distinct().ToList(); if (!fl.Contains("User Presets")) fl.Insert(0, "User Presets");
            folder = new ComboBox { ItemsSource = fl, SelectedIndex = 0, IsEditable = true, Width = 300, Margin = new Thickness(0, 0, 0, 8) };
            panel.Children.Add(Ui.Row(Ui.Label("Folder", 12, Ui.Dim), folder));
        }
        var boxes = new List<CheckBox>();
        var grid = new WrapPanel { Orientation = Orientation.Horizontal };
        foreach (var (g, _) in SettingGroups.All)
        {
            var cb = new CheckBox { Content = g, IsChecked = sel.Contains(g), Width = 200, FontSize = 12 };
            boxes.Add(cb); grid.Children.Add(cb);
        }
        panel.Children.Add(grid);
        var w = Make(title, panel, 460);
        bool okd = false;
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 12, 0, 0) };
        row.Children.Add(Ui.Button("Check All", () => boxes.ForEach(b => b.IsChecked = true)));
        row.Children.Add(Ui.Button("Check None", () => boxes.ForEach(b => b.IsChecked = false)));
        row.Children.Add(Ui.Button("Cancel", () => w.Close()));
        row.Children.Add(Ui.Button(ok, () => { okd = true; w.Close(); }, prominent: true));
        panel.Children.Add(row);
        await w.ShowDialog(Owner);
        if (!okd) return null;
        if (askName && string.IsNullOrWhiteSpace(name!.Text)) return null;
        var chosen = boxes.Where(b => b.IsChecked == true).Select(b => (string)b.Content!).ToHashSet();
        return (chosen, name?.Text?.Trim() ?? "", (folder?.SelectedItem as string ?? folder?.Text ?? "User Presets").Trim());
    }

    // MARK: file pickers
    public static async Task<List<string>> OpenFiles(string title, bool multiple, params (string name, string[] exts)[] types)
    {
        var sp = Owner.StorageProvider;
        var r = await sp.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = title, AllowMultiple = multiple,
            FileTypeFilter = types.Select(t => new FilePickerFileType(t.name) { Patterns = t.exts.Select(e => "*." + e).ToList() }).ToList(),
        });
        return r.Select(f => f.TryGetLocalPath()).Where(p => p != null).Select(p => p!).ToList();
    }
    public static async Task<string?> OpenFolder(string title)
    {
        var r = await Owner.StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions { Title = title, AllowMultiple = false });
        return r.FirstOrDefault()?.TryGetLocalPath();
    }
    public static async Task<List<string>> OpenFolders(string title)
    {
        var r = await Owner.StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions { Title = title, AllowMultiple = true });
        return r.Select(f => f.TryGetLocalPath()).Where(p => p != null).Select(p => p!).ToList();
    }
}
