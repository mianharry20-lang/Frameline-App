using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Frameline.Licensing;

namespace Frameline.App;

/// Shown instead of the app until a product key and a license key made for this computer are entered.
public sealed class ActivationWindow : Window
{
    public event Action? Activated;
    readonly TextBox product = new() { Watermark = "FRML-XXXXX-XXXXX-XXXXX-XXXXX", FontSize = 13 };
    readonly TextBox license = new() { Watermark = "Paste the license key from Haris", FontSize = 12.5, AcceptsReturn = false, TextWrapping = TextWrapping.Wrap, Height = 92, FontFamily = new FontFamily("Cascadia Mono, Consolas, monospace") };
    readonly TextBlock message = new() { FontSize = 12.5, TextWrapping = TextWrapping.Wrap, Foreground = Ui.Dim, Margin = new Thickness(0, 10, 0, 0) };

    public ActivationWindow(LicenseState state)
    {
        Title = "Activate Frameline"; Width = 560; SizeToContent = SizeToContent.Height; CanResize = false;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = Ui.Backdrop();
        try { Icon = new WindowIcon(Avalonia.Platform.AssetLoader.Open(new Uri("avares://Frameline/Assets/icon-256.png"))); } catch { }

        var cid = License.ComputerId(License.ThisMachine());
        var root = new StackPanel { Margin = new Thickness(28, 24), Spacing = 4 };
        var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Margin = new Thickness(0, 0, 0, 10) };
        try
        {
            head.Children.Add(new Border { CornerRadius = new CornerRadius(10), ClipToBounds = true, Child = new Image { Width = 44, Height = 44, Source = new Avalonia.Media.Imaging.Bitmap(Avalonia.Platform.AssetLoader.Open(new Uri("avares://Frameline/Assets/icon-256.png"))) } });
        }
        catch { }
        var titles = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        titles.Children.Add(Ui.Label("Activate Frameline", 19, Ui.Strong, FontWeight.Bold));
        titles.Children.Add(Ui.Label("by Haris", 11, Ui.Dim));
        head.Children.Add(titles);
        root.Children.Add(head);

        root.Children.Add(Caption("YOUR COMPUTER ID"));
        var idRow = new DockPanel();
        var copy = Ui.Button("Copy", () => { if (Clipboard is { } c) _ = Avalonia.Input.Platform.ClipboardExtensions.SetTextAsync(c, cid); }, "Copy the Computer ID"); copy.Margin = new Thickness(8, 0, 0, 0);
        DockPanel.SetDock(copy, Dock.Right); idRow.Children.Add(copy);
        idRow.Children.Add(new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(70, 0, 0, 0)), BorderBrush = Ui.GlassEdge, BorderThickness = new Thickness(0.8), CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 7),
            Child = new SelectableTextBlock { Text = cid, FontSize = 16, FontWeight = FontWeight.SemiBold, Foreground = Ui.Accent, FontFamily = new FontFamily("Cascadia Mono, Consolas, monospace") },
        });
        root.Children.Add(idRow);
        root.Children.Add(new TextBlock { Text = "Send this Computer ID to Haris to get your license key. Your license works only on this computer.", FontSize = 12, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 6) });

        root.Children.Add(Caption("PRODUCT KEY")); root.Children.Add(product);
        root.Children.Add(Caption("LICENSE KEY")); root.Children.Add(license);
        var go = Ui.Button("Activate", Activate, prominent: true); go.Margin = new Thickness(0, 14, 0, 0); go.Padding = new Thickness(22, 7); go.FontSize = 13;
        var quit = Ui.Button("Quit", Close); quit.Margin = new Thickness(8, 14, 0, 0); quit.Padding = new Thickness(16, 7);
        root.Children.Add(Ui.Row(go, quit));
        message.Text = state is LicenseState.Missing ? "" : License.Message(state);
        root.Children.Add(message);
        root.Children.Add(new TextBlock { Text = "The keys are checked on this computer only: Frameline sends nothing over the internet, and never your photos.", FontSize = 11, Foreground = Ui.Faint, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 14, 0, 0) });
        Content = root;

        var saved = LicenseStore.Load();
        if (saved.product != null) product.Text = saved.product;
        license.KeyDown += (_, e) => { if (e.Key == Avalonia.Input.Key.Enter) { e.Handled = true; Activate(); } };
    }

    static TextBlock Caption(string t) => new() { Text = t, FontSize = 10.5, FontWeight = FontWeight.SemiBold, Foreground = Ui.Dim, Margin = new Thickness(0, 10, 0, 4) };

    int attempts;
    async void Activate()
    {
        // a short, growing pause after wrong tries makes guessing keys pointless
        if (attempts > 2) await Task.Delay(Math.Min(10, attempts) * 400);
        var (state, info) = LicenseStore.Activate(product.Text ?? "", license.Text ?? "");
        if (state != LicenseState.Valid)
        {
            attempts++;
            message.Foreground = new SolidColorBrush(Color.Parse("#FF8A80"));
            message.Text = License.Message(state);
            return;
        }
        message.Foreground = Ui.Pick;
        message.Text = "Activated" + (info?.Expires is DateTime d ? $" until {d:d MMM yyyy}." : ".");
        Activated?.Invoke();
    }
}
