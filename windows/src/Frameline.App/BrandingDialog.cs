using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;

namespace Frameline.App;

/// "Make Bildfang yours": studio name, tagline and logo, shown only inside the app.
public static class BrandingDialog
{
    public static bool IsOpen { get; private set; }

    public static async Task Show(bool firstStart = false)
    {
        if (IsOpen) return;
        IsOpen = true;
        try
        {
            string? newLogo = null; bool removeLogo = false;
            var panel = new StackPanel { Spacing = 10 };
            panel.Children.Add(Ui.Label("Make Bildfang yours", 18, Ui.Strong, FontWeight.Bold));
            panel.Children.Add(new TextBlock
            {
                Text = "Add your studio name and logo. They appear in Bildfang's top bar and on the welcome screen each time it opens. "
                     + "They are only shown inside the app and are not added to your photos.",
                TextWrapping = TextWrapping.Wrap, FontSize = 12.5, Foreground = Ui.Dim,
            });
            // logo
            var preview = new Image { Width = 84, Height = 84, Stretch = Stretch.Uniform };
            var placeholder = Ui.Label("No logo", 11, Ui.Dim); placeholder.HorizontalAlignment = HorizontalAlignment.Center;
            var box = new Border { Width = 96, Height = 96, CornerRadius = new CornerRadius(14), Background = Ui.Fill, BorderBrush = Ui.GlassEdge, BorderThickness = new Thickness(0.8), Child = new Grid { Children = { placeholder, preview } } };
            void ShowLogo(Avalonia.Media.Imaging.Bitmap? b) { preview.Source = b; placeholder.IsVisible = b == null; }
            ShowLogo(Branding.Logo());
            var logoBtns = new StackPanel { Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
            logoBtns.Children.Add(Ui.Button("Choose Logo…", async () =>
            {
                var f = await Dialogs.OpenFiles("Choose your logo", false, ("Images", new[] { "png", "jpg", "jpeg", "webp", "bmp" }));
                if (f.Count == 0) return;
                try { using var s = File.OpenRead(f[0]); ShowLogo(new Avalonia.Media.Imaging.Bitmap(s)); newLogo = f[0]; removeLogo = false; }
                catch { await Dialogs.Info("Logo", "This picture could not be read. Try a PNG or JPEG."); }
            }, "PNG with a transparent background looks best"));
            logoBtns.Children.Add(Ui.Button("Remove", () => { ShowLogo(null); newLogo = null; removeLogo = true; }));
            logoBtns.Children.Add(Ui.Label("PNG with transparency looks best", 10.5, Ui.Dim));
            var logoRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14 };
            logoRow.Children.Add(box); logoRow.Children.Add(logoBtns);
            panel.Children.Add(logoRow);
            // name + tagline
            var name = new TextBox { Text = Branding.Name, Watermark = "e.g. SBH – Shot by Haris", MaxLength = 60 };
            var tag = new TextBox { Text = Branding.Tagline, Watermark = "e.g. Wedding & Portrait Photography", MaxLength = 80 };
            panel.Children.Add(Ui.Label("Studio name", 12, Ui.Text, FontWeight.SemiBold)); panel.Children.Add(name);
            panel.Children.Add(Ui.Label("Tagline (optional)", 12, Ui.Text, FontWeight.SemiBold)); panel.Children.Add(tag);
            var splash = new CheckBox { Content = "Show the welcome screen when Bildfang starts", IsChecked = Branding.SplashOn, FontSize = 12.5 };
            panel.Children.Add(splash);

            var w = new Window
            {
                Title = "Studio Branding", Width = 470, SizeToContent = SizeToContent.Height, CanResize = false, Background = Ui.DialogBg,
                WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false,
                Content = new Border { Padding = new Thickness(22), Child = panel },
            };
            bool saved = false;
            var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 8, 0, 0) };
            row.Children.Add(Ui.Button(firstStart ? "Skip" : "Cancel", () => w.Close()));
            row.Children.Add(Ui.Button("Save", () => { saved = true; w.Close(); }, prominent: true));
            panel.Children.Add(row);
            w.Opened += (_, _) => name.Focus();
            await w.ShowDialog(MainWindow.Instance);

            Branding.Asked = true;
            if (!saved) return;
            Branding.Name = name.Text ?? ""; Branding.Tagline = tag.Text ?? ""; Branding.SplashOn = splash.IsChecked == true;
            if (removeLogo) Branding.RemoveLogo();
            if (newLogo != null && !Branding.SetLogo(newLogo)) await Dialogs.Info("Logo", "The logo could not be saved. Try a PNG or JPEG.");
            Branding.NotifyChanged();
        }
        finally { IsOpen = false; }
    }
}
