using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Frameline.Licensing;

namespace Frameline.App;

/// Shown instead of the app until a product key and a license key made for this computer are entered.
/// Made for beginners: two numbered steps, a Buy button that carries the Computer ID to the order page,
/// and one button that takes both keys out of the email the customer copied.
public sealed class ActivationWindow : Window
{
    public event Action? Activated;
    readonly TextBox product = new() { Watermark = "FRML-XXXXX-XXXXX-XXXXX-XXXXX", FontSize = 13 };
    readonly TextBox license = new() { Watermark = "License key", FontSize = 12.5, AcceptsReturn = false, TextWrapping = TextWrapping.Wrap, Height = 78, FontFamily = new FontFamily("Cascadia Mono, Consolas, monospace") };
    readonly TextBlock message = new() { FontSize = 12.5, TextWrapping = TextWrapping.Wrap, Foreground = Ui.Dim, Margin = new Thickness(0, 10, 0, 0) };
    readonly string cid = License.ComputerId(License.ThisMachine());
    bool splitting;

    public ActivationWindow(LicenseState state)
    {
        Title = "Activate Frameline"; Width = 580; SizeToContent = SizeToContent.Height; CanResize = false;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = Ui.Backdrop();
        try { Icon = new WindowIcon(Avalonia.Platform.AssetLoader.Open(new Uri("avares://Frameline/Assets/icon-256.png"))); } catch { }

        var root = new StackPanel { Margin = new Thickness(28, 24), Spacing = 4 };
        var head = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Margin = new Thickness(0, 0, 0, 4) };
        try
        {
            head.Children.Add(new Border { CornerRadius = new CornerRadius(10), ClipToBounds = true, Child = new Image { Width = 44, Height = 44, Source = new Avalonia.Media.Imaging.Bitmap(Avalonia.Platform.AssetLoader.Open(new Uri("avares://Frameline/Assets/icon-256.png"))) } });
        }
        catch { }
        var titles = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        titles.Children.Add(Ui.Label("Activate Frameline", 19, Ui.Strong, FontWeight.Bold));
        titles.Children.Add(Ui.Label("Two steps, about a minute", 11.5, Ui.Dim));
        head.Children.Add(titles);
        root.Children.Add(head);

        // ── step 1: Computer ID and buying
        root.Children.Add(Step("1", "Get your licence"));
        var idRow = new DockPanel();
        var copy = Ui.Button("Copy", () => { }, "Copy the Computer ID"); copy.Margin = new Thickness(8, 0, 0, 0);
        copy.Click += async (_, _) =>
        {
            if (Clipboard is { } c) await Avalonia.Input.Platform.ClipboardExtensions.SetTextAsync(c, cid);
            copy.Content = "Copied ✓";
        };
        DockPanel.SetDock(copy, Dock.Right); idRow.Children.Add(copy);
        idRow.Children.Add(new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(70, 0, 0, 0)), BorderBrush = Ui.GlassEdge, BorderThickness = new Thickness(0.8), CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 7),
            Child = new SelectableTextBlock { Text = cid, FontSize = 16, FontWeight = FontWeight.SemiBold, Foreground = Ui.Accent, FontFamily = new FontFamily("Cascadia Mono, Consolas, monospace") },
        });
        root.Children.Add(Ui.Label("Your Computer ID", 11, Ui.Dim));
        root.Children.Add(idRow);
        var buy = License.BuyLink(cid);
        if (buy.Length > 0)
        {
            var buyBtn = Ui.Button("Buy Frameline", () => _ = Launcher.LaunchUriAsync(new Uri(buy)), prominent: true);
            buyBtn.Padding = new Thickness(22, 7); buyBtn.FontSize = 13; buyBtn.Margin = new Thickness(0, 10, 0, 0);
            root.Children.Add(buyBtn);
            root.Children.Add(Hint("Opens the order page with your Computer ID already filled in. Pay there, and your keys come by email."));
        }
        else root.Children.Add(Hint("Press Copy and paste the ID into the order form on the Frameline website, or send it to Haris on WhatsApp. Your keys come by email."));

        // ── step 2: keys from the email
        root.Children.Add(Step("2", "Paste the keys from your email"));
        root.Children.Add(Hint("Open the email from Haris, select all of it (Ctrl+A), copy it (Ctrl+C), then press:"));
        var paste = Ui.Button("Paste keys from email", PasteFromEmail, prominent: true);
        paste.Padding = new Thickness(22, 7); paste.FontSize = 13; paste.Margin = new Thickness(0, 6, 0, 0);
        root.Children.Add(paste);

        // ── or by hand
        var manual = new StackPanel { Spacing = 4 };
        manual.Children.Add(Caption("PRODUCT KEY")); manual.Children.Add(product);
        manual.Children.Add(Caption("LICENSE KEY")); manual.Children.Add(license);
        var go = Ui.Button("Activate", Activate, prominent: true); go.Margin = new Thickness(0, 12, 0, 0); go.Padding = new Thickness(22, 7); go.FontSize = 13;
        manual.Children.Add(go);
        root.Children.Add(new Expander { Header = "Or type the keys yourself", Content = manual, Margin = new Thickness(0, 12, 0, 0), HorizontalAlignment = HorizontalAlignment.Stretch });

        message.Text = state is LicenseState.Missing ? "" : License.Message(state);
        message.IsVisible = message.Text.Length > 0;
        root.Children.Add(message);
        var quit = Ui.Button("Quit", Close); quit.Margin = new Thickness(0, 12, 0, 0); quit.Padding = new Thickness(16, 6);
        root.Children.Add(quit);
        root.Children.Add(new TextBlock { Text = "The keys are checked on this computer only: Frameline sends nothing over the internet, and never your photos.", FontSize = 11, Foreground = Ui.Faint, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 12, 0, 0) });
        Content = root;

        var saved = LicenseStore.Load();
        if (saved.product != null) product.Text = saved.product;
        license.KeyDown += (_, e) => { if (e.Key == Avalonia.Input.Key.Enter) { e.Handled = true; Activate(); } };
        // a whole email pasted into either box is split into the two keys
        product.TextChanged += (_, _) => Split(product.Text);
        license.TextChanged += (_, _) => Split(license.Text);
    }

    static TextBlock Caption(string t) => new() { Text = t, FontSize = 10.5, FontWeight = FontWeight.SemiBold, Foreground = Ui.Dim, Margin = new Thickness(0, 8, 0, 3) };
    static TextBlock Hint(string t) => new() { Text = t, FontSize = 12, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 2) };
    static Control Step(string n, string title)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Margin = new Thickness(0, 14, 0, 4) };
        row.Children.Add(new Border
        {
            Width = 24, Height = 24, CornerRadius = new CornerRadius(12), Background = Ui.AccentGradient, VerticalAlignment = VerticalAlignment.Center,
            Child = new TextBlock { Text = n, FontSize = 12.5, FontWeight = FontWeight.Bold, Foreground = new SolidColorBrush(Color.Parse("#0B1220")), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        });
        row.Children.Add(new TextBlock { Text = title, FontSize = 15, FontWeight = FontWeight.SemiBold, Foreground = Ui.Strong, VerticalAlignment = VerticalAlignment.Center });
        return row;
    }

    void Split(string? text)
    {
        if (splitting || string.IsNullOrEmpty(text) || text.Length < 60) return;
        var (p, l) = License.ExtractKeys(text, Mine);
        if (p == null || l == null) return;
        splitting = true;
        product.Text = p; license.Text = l;
        splitting = false;
    }

    async void PasteFromEmail()
    {
        string? text = null;
        try { if (Clipboard is { } c) text = await Avalonia.Input.Platform.ClipboardExtensions.TryGetTextAsync(c); } catch { }
        var (p, l) = License.ExtractKeys(text, Mine);
        if (p == null && l == null)
        {
            Fail("No keys were found in what you copied. Open the email from Haris, press Ctrl+A and then Ctrl+C, and try again.");
            return;
        }
        if (p != null) product.Text = p;
        if (l != null) license.Text = l;
        if (string.IsNullOrWhiteSpace(product.Text) || string.IsNullOrWhiteSpace(license.Text))
        {
            Fail(p == null ? "The licence key was found, but not the product key. Copy the whole email, or type the product key below."
                           : "The product key was found, but not the licence key. Copy the whole email, or paste the licence key below.");
            return;
        }
        Activate();
    }

    /// true when the key is the one made for this computer
    static bool Mine(string p, string l) => License.Check(p, l, License.ThisMachine(), License.PlatformWindows, DateTime.UtcNow).state == LicenseState.Valid;

    void Fail(string text)
    {
        message.Foreground = new SolidColorBrush(Color.Parse("#FF8A80"));
        message.Text = text; message.IsVisible = true;
    }

    int attempts;
    async void Activate()
    {
        // a short, growing pause after wrong tries makes guessing keys pointless
        if (attempts > 2) await Task.Delay(Math.Min(10, attempts) * 400);
        var (state, info) = LicenseStore.Activate(product.Text ?? "", license.Text ?? "");
        if (state != LicenseState.Valid)
        {
            attempts++;
            Fail(License.Message(state));
            return;
        }
        message.Foreground = Ui.Pick; message.IsVisible = true;
        message.Text = "Activated" + (info?.Expires is DateTime d ? $" until {d:d MMM yyyy}." : ".");
        Activated?.Invoke();
    }
}
