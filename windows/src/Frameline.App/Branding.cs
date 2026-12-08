using SkiaSharp;

namespace Frameline.App;

/// Studio branding: the photographer's own studio name, tagline and logo, shown only inside Bildfang
/// (top bar and welcome screen). Nothing is added to exported photos by this. Same as the Mac app.
public static class Branding
{
    public static string Name { get => Prefs.Str("brand.name") ?? ""; set => Prefs.Set("brand.name", (value ?? "").Trim()); }
    public static string Tagline { get => Prefs.Str("brand.tagline") ?? ""; set => Prefs.Set("brand.tagline", (value ?? "").Trim()); }
    public static bool Asked { get => Prefs.Bool("brand.asked", false); set => Prefs.Set("brand.asked", value); }
    public static bool SplashOn { get => Prefs.Bool("brand.splash", true); set => Prefs.Set("brand.splash", value); }
    public static string LogoPath => Path.Combine(Prefs.Dir, "brand-logo.png");

    /// Build-machine runs (self test, screenshot) never show the welcome screen or ask questions.
    public static bool Automated => Program.Args.Any(a => a is "--selftest" or "--shot");

    public static event Action? Changed;
    public static void NotifyChanged() => Changed?.Invoke();

    /// Copies a logo into Bildfang's folder, at most 512 px on the long side, as PNG (transparency kept).
    public static bool SetLogo(string file)
    {
        try
        {
            using var src = SKBitmap.Decode(file);
            if (src == null || src.Width < 1 || src.Height < 1) return false;
            double k = Math.Min(1, 512.0 / Math.Max(src.Width, src.Height));
            int w = Math.Max(1, (int)Math.Round(src.Width * k)), h = Math.Max(1, (int)Math.Round(src.Height * k));
            using var dst = k < 1 ? src.Resize(new SKImageInfo(w, h, SKColorType.Rgba8888, SKAlphaType.Premul), new SKSamplingOptions(SKCubicResampler.Mitchell)) : src.Copy();
            if (dst == null) return false;
            using var img = SKImage.FromBitmap(dst);
            using var data = img.Encode(SKEncodedImageFormat.Png, 100);
            Directory.CreateDirectory(Prefs.Dir);
            File.WriteAllBytes(LogoPath, data.ToArray());
            return true;
        }
        catch { return false; }
    }
    public static void RemoveLogo() { try { File.Delete(LogoPath); } catch { } }

    public static Avalonia.Media.Imaging.Bitmap? Logo()
    {
        try { if (!File.Exists(LogoPath)) return null; using var s = File.OpenRead(LogoPath); return new Avalonia.Media.Imaging.Bitmap(s); }
        catch { return null; }
    }

    /// A different line every start, in order.
    public static string NextQuote()
    {
        int i = (int)Prefs.Num("brand.quoteIndex", 0);
        if (i < 0 || i >= Quotes.Length) i = 0;
        Prefs.Set("brand.quoteIndex", (double)((i + 1) % Quotes.Length));
        return Quotes[i];
    }

    public static readonly string[] Quotes =
    {
        "Every shoot is a story only you can tell.",
        "Light is free. What you do with it is your craft.",
        "The best photo of today hasn't been taken yet.",
        "Patience turns a good frame into a great one.",
        "Your eye is the one lens no one else owns.",
        "Small edits, done with care, make big memories.",
        "A couple trusted you with their day. Make it shine.",
        "Shoot with your heart, edit with your head.",
        "Great work is a thousand small decisions done well.",
        "Today's clients are tomorrow's referrals.",
        "Consistency builds a style. Style builds a name.",
        "Find the moment between the moments.",
        "Every photo you deliver is your business card.",
        "Calm hands, clear eyes, strong frames.",
        "You don't just take photos. You keep time.",
        "Work quietly. Let your gallery speak.",
        "The light changes. Your standards don't.",
        "One more careful look before you export.",
        "Done is good. Done beautifully is better.",
        "Memories fade. Your photographs won't.",
        "Be proud of the work only you could make.",
        "Strong brands are built one happy client at a time.",
        "Slow down. The best frame is often the next one.",
        "Make the ordinary look like it was meant to be remembered.",
    };
}
