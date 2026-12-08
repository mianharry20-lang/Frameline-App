using Frameline.Imaging;

namespace Frameline.Engine;

/// Ready-made sizes for social media, and how a photo is fitted into them. Same as the Mac app.
public static class Social
{
    public static readonly (int id, string title, int w, int h)[] Sizes =
    {
        (0, "Original shape", 0, 0),
        (1, "Instagram portrait 4:5 (1080×1350)", 1080, 1350),
        (2, "Story / Reel 9:16 (1080×1920)", 1080, 1920),
        (3, "Square 1:1 (1080×1080)", 1080, 1080),
        (4, "Landscape 1.91:1 (1080×566)", 1080, 566),
    };
    public static readonly (int id, string title)[] Fits = { (0, "Fill (crop the edges)"), (1, "Whole photo, blurred border"), (2, "Whole photo, white border") };

    /// The photo framed for size `id` (0 = unchanged).
    public static ImageF Frame(ImageF img, int id, int fit)
    {
        var s = Sizes.FirstOrDefault(z => z.id == id);
        if (s.w == 0) return img;
        int W = s.w, H = s.h;
        if (fit == 0) return Fill(img, W, H);
        double k = Math.Min((double)W / img.W, (double)H / img.H);
        int w = Math.Max(1, (int)Math.Round(img.W * k)), h = Math.Max(1, (int)Math.Round(img.H * k));
        ImageF bg;
        if (fit == 1)
        {
            bg = Filters.Blur(Fill(img, W / 8, H / 8), 3).Resize(W, H);
            for (int i = 0; i < bg.P.Length; i++) bg.P[i] *= 0.55f;
        }
        else bg = ImageF.Solid(W, H, 1, 1, 1);
        var ph = img.Resize(w, h);
        int ox = (W - w) / 2, oy = (H - h) / 2;
        for (int y = 0; y < h; y++) Array.Copy(ph.P, y * w * 3, bg.P, ((oy + y) * W + ox) * 3, w * 3);
        return bg;
    }

    /// Cropped around the centre to W:H, then scaled to W×H.
    public static ImageF Fill(ImageF img, int W, int H)
    {
        W = Math.Max(1, W); H = Math.Max(1, H);
        double k = Math.Max((double)W / img.W, (double)H / img.H);
        int cw = Math.Clamp((int)Math.Round(W / k), 1, img.W), ch = Math.Clamp((int)Math.Round(H / k), 1, img.H);
        return img.Crop((img.W - cw) / 2, (img.H - ch) / 2, cw, ch).Resize(W, H);
    }

    public static readonly (int id, string title)[] Positions =
        { (0, "Bottom right"), (1, "Bottom left"), (2, "Bottom centre"), (3, "Top right"), (4, "Top left"), (5, "Centre") };

    /// Top-left corner of a w×h mark placed at `pos` in a W×H picture with margin m.
    public static (double x, double y) Place(int pos, double W, double H, double w, double h, double m) => pos switch
    {
        1 => (m, H - h - m),
        2 => ((W - w) / 2, H - h - m),
        3 => (W - w - m, m),
        4 => (m, m),
        5 => ((W - w) / 2, (H - h) / 2),
        _ => (W - w - m, H - h - m),
    };
}
