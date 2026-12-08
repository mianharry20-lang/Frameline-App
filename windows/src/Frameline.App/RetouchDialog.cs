using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;

namespace Frameline.App;

/// Portrait Retouch: smooth skin, brighter eyes, whiter teeth — for one photo or many.
public static class RetouchDialog
{
    public static async Task Show()
    {
        var S = AppState.Current;
        if (S.Library == null) return;
        if (Ai.Instance == null) { S.Flash("Retouch needs the AI models, which are not installed"); return; }
        var ids = S.Targets;
        if (ids.Count == 0) { S.Flash("Choose photos to retouch first"); return; }
        double skin = Prefs.Num("retouch.skin", 45), eyes = Prefs.Num("retouch.eyes", 30), teeth = Prefs.Num("retouch.teeth", 30);
        var p = new StackPanel { Spacing = 6 };
        p.Children.Add(Ui.Label("Portrait Retouch", 18, Ui.Text, FontWeight.SemiBold));
        p.Children.Add(new TextBlock { Text = $"On-device AI finds each face and makes three masks you can still fine-tune. {(ids.Count == 1 ? "This photo." : $"{ids.Count} selected photos.")}", FontSize = 11.5, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap });
        p.Children.Add(new FSlider("Smooth skin", () => skin, v => skin = v, 0, 100, 45));
        p.Children.Add(new FSlider("Brighten eyes", () => eyes, v => eyes = v, 0, 100, 30));
        p.Children.Add(new FSlider("Whiten teeth", () => teeth, v => teeth = v, 0, 100, 30));
        p.Children.Add(new TextBlock { Text = L.T("Running it again replaces the earlier retouch masks."), FontSize = 11, Foreground = Ui.Dim });
        bool ok = false;
        var w = new Window { Title = L.T("Portrait Retouch"), Width = 460, SizeToContent = SizeToContent.Height, Background = Ui.DialogBg, WindowStartupLocation = WindowStartupLocation.CenterOwner, Content = new Border { Padding = new Thickness(18), Child = p } };
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0), Spacing = 6 };
        row.Children.Add(Ui.Button("Cancel", () => w.Close()));
        row.Children.Add(Ui.Button(ids.Count == 1 ? "Retouch" : $"Retouch {ids.Count} Photos", () => { ok = true; w.Close(); }, prominent: true));
        p.Children.Add(row);
        await w.ShowDialog(MainWindow.Instance);
        if (!ok) return;
        Prefs.Set("retouch.skin", skin); Prefs.Set("retouch.eyes", eyes); Prefs.Set("retouch.teeth", teeth);
        S.PortraitRetouch(ids, skin, eyes, teeth);
    }
}
