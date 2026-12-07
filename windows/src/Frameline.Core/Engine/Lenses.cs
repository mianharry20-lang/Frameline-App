using Frameline.Imaging;

namespace Frameline.Engine;

/// Built-in lens profile: typical distortion and corner darkening for a kind of lens.
public sealed record LensProfile(string Id, string Make, string Name, double MinFocal, double MaxFocal,
    double K1Wide, double K2Wide, double K1Tele, double K2Tele, double VigWide, double VigTele, string[] Keys)
{
    public (double k1, double k2, double vig) At(double focal)
    {
        if (!(MaxFocal > MinFocal) || focal <= 0) return (K1Wide, K2Wide, VigWide);
        double t = Math.Clamp(Math.Log(focal / MinFocal) / Math.Log(MaxFocal / MinFocal), 0, 1);
        return (K1Wide + (K1Tele - K1Wide) * t, K2Wide + (K2Tele - K2Wide) * t, VigWide + (VigTele - VigWide) * t);
    }
}

public static class LensDB
{
    enum Kind { ultraWideZoom, wideZoom, standardZoom, superZoom, travelZoom, kitZoom, teleZoom, superTele, widePrime, prime35, prime50, portrait, tele, macro, phone }

    static LensProfile P(string make, string name, double f0, double f1, Kind kind, string[] keys)
    {
        var c = kind switch
        {
            Kind.ultraWideZoom => (-0.075, 0.020, 0.010, 0.000, 1.6, 1.0),
            Kind.wideZoom => (-0.060, 0.015, 0.015, 0.000, 1.4, 0.9),
            Kind.standardZoom => (-0.050, 0.012, 0.025, -0.004, 1.2, 0.8),
            Kind.superZoom => (-0.060, 0.015, 0.035, -0.006, 1.2, 0.8),
            Kind.travelZoom => (-0.080, 0.020, 0.040, -0.008, 1.3, 0.9),
            Kind.kitZoom => (-0.070, 0.018, 0.020, -0.003, 1.0, 0.7),
            Kind.teleZoom => (0.008, 0.000, 0.025, -0.004, 0.7, 0.8),
            Kind.superTele => (0.015, 0.000, 0.020, -0.003, 0.6, 0.7),
            Kind.widePrime => (-0.040, 0.010, -0.040, 0.010, 1.7, 1.7),
            Kind.prime35 => (-0.022, 0.006, -0.022, 0.006, 1.5, 1.5),
            Kind.prime50 => (-0.010, 0.003, -0.010, 0.003, 1.3, 1.3),
            Kind.portrait => (0.008, 0.000, 0.008, 0.000, 1.4, 1.4),
            Kind.tele => (0.012, 0.000, 0.012, 0.000, 0.9, 0.9),
            Kind.macro => (0.004, 0.000, 0.004, 0.000, 0.6, 0.6),
            _ => (-0.012, 0.004, -0.012, 0.004, 0.5, 0.5),
        };
        var id = (make + " " + name).ToLowerInvariant().Replace(" ", "-");
        return new LensProfile(id, make, name, f0, f1, c.Item1, c.Item2, c.Item3, c.Item4, c.Item5, c.Item6, keys);
    }

    public static readonly LensProfile[] All =
    {
        // Canon
        P("Canon", "RF 15-35mm F2.8 L IS USM", 15, 35, Kind.ultraWideZoom, new[] { "15-35" }),
        P("Canon", "RF 24-70mm F2.8 L IS USM", 24, 70, Kind.standardZoom, new[] { "24-70" }),
        P("Canon", "RF 24-105mm F4 L IS USM", 24, 105, Kind.superZoom, new[] { "24-105" }),
        P("Canon", "RF 24-240mm F4-6.3 IS USM", 24, 240, Kind.travelZoom, new[] { "24-240" }),
        P("Canon", "RF 70-200mm F2.8 L IS USM", 70, 200, Kind.teleZoom, new[] { "70-200" }),
        P("Canon", "RF 100-500mm F4.5-7.1 L IS USM", 100, 500, Kind.superTele, new[] { "100-500" }),
        P("Canon", "RF 35mm F1.8 Macro IS STM", 35, 35, Kind.prime35, new[] { "rf35mm", "35mm f1.8" }),
        P("Canon", "RF 50mm F1.2 L USM", 50, 50, Kind.prime50, new[] { "50mm f1.2" }),
        P("Canon", "RF 50mm F1.8 STM", 50, 50, Kind.prime50, new[] { "50mm f1.8" }),
        P("Canon", "RF 85mm F1.2 L USM", 85, 85, Kind.portrait, new[] { "85mm f1.2" }),
        P("Canon", "RF 100mm F2.8 L Macro IS USM", 100, 100, Kind.macro, new[] { "100mm f2.8 l macro" }),
        P("Canon", "EF 16-35mm f/2.8L III USM", 16, 35, Kind.ultraWideZoom, new[] { "16-35" }),
        P("Canon", "EF 24-70mm f/2.8L II USM", 24, 70, Kind.standardZoom, new[] { "24-70" }),
        P("Canon", "EF 70-200mm f/2.8L IS III USM", 70, 200, Kind.teleZoom, new[] { "70-200" }),
        P("Canon", "EF 50mm f/1.8 STM", 50, 50, Kind.prime50, new[] { "ef50mm", "50mm f/1.8" }),
        P("Canon", "EF-S 18-55mm f/3.5-5.6 IS STM", 18, 55, Kind.kitZoom, new[] { "18-55" }),
        // Nikon
        P("Nikon", "NIKKOR Z 14-24mm f/2.8 S", 14, 24, Kind.ultraWideZoom, new[] { "14-24" }),
        P("Nikon", "NIKKOR Z 24-70mm f/2.8 S", 24, 70, Kind.standardZoom, new[] { "24-70" }),
        P("Nikon", "NIKKOR Z 24-120mm f/4 S", 24, 120, Kind.superZoom, new[] { "24-120" }),
        P("Nikon", "NIKKOR Z 70-200mm f/2.8 VR S", 70, 200, Kind.teleZoom, new[] { "70-200" }),
        P("Nikon", "NIKKOR Z 35mm f/1.8 S", 35, 35, Kind.prime35, new[] { "35mm f/1.8" }),
        P("Nikon", "NIKKOR Z 50mm f/1.8 S", 50, 50, Kind.prime50, new[] { "50mm f/1.8" }),
        P("Nikon", "NIKKOR Z 85mm f/1.8 S", 85, 85, Kind.portrait, new[] { "85mm f/1.8" }),
        P("Nikon", "AF-S NIKKOR 24-70mm f/2.8E ED VR", 24, 70, Kind.standardZoom, new[] { "24-70" }),
        P("Nikon", "AF-S DX NIKKOR 18-55mm f/3.5-5.6G VR", 18, 55, Kind.kitZoom, new[] { "18-55" }),
        P("Nikon", "AF-S NIKKOR 50mm f/1.8G", 50, 50, Kind.prime50, new[] { "50mm f/1.8g" }),
        // Sony
        P("Sony", "FE 16-35mm F2.8 GM II", 16, 35, Kind.ultraWideZoom, new[] { "16-35" }),
        P("Sony", "FE 24-70mm F2.8 GM II", 24, 70, Kind.standardZoom, new[] { "24-70" }),
        P("Sony", "FE 24-105mm F4 G OSS", 24, 105, Kind.superZoom, new[] { "24-105" }),
        P("Sony", "FE 28-70mm F3.5-5.6 OSS", 28, 70, Kind.kitZoom, new[] { "28-70" }),
        P("Sony", "FE 70-200mm F2.8 GM OSS II", 70, 200, Kind.teleZoom, new[] { "70-200" }),
        P("Sony", "FE 200-600mm F5.6-6.3 G OSS", 200, 600, Kind.superTele, new[] { "200-600" }),
        P("Sony", "FE 24mm F1.4 GM", 24, 24, Kind.widePrime, new[] { "24mm f1.4" }),
        P("Sony", "FE 35mm F1.4 GM", 35, 35, Kind.prime35, new[] { "35mm f1.4" }),
        P("Sony", "FE 50mm F1.8", 50, 50, Kind.prime50, new[] { "50mm f1.8" }),
        P("Sony", "FE 85mm F1.4 GM", 85, 85, Kind.portrait, new[] { "85mm f1.4" }),
        P("Sony", "FE 90mm F2.8 Macro G OSS", 90, 90, Kind.macro, new[] { "90mm f2.8 macro" }),
        P("Sony", "E PZ 16-50mm F3.5-5.6 OSS", 16, 50, Kind.kitZoom, new[] { "16-50" }),
        // Fujifilm
        P("Fujifilm", "XF 10-24mm F4 R OIS WR", 10, 24, Kind.ultraWideZoom, new[] { "10-24" }),
        P("Fujifilm", "XF 16-55mm F2.8 R LM WR", 16, 55, Kind.standardZoom, new[] { "16-55" }),
        P("Fujifilm", "XF 18-55mm F2.8-4 R LM OIS", 18, 55, Kind.kitZoom, new[] { "18-55" }),
        P("Fujifilm", "XF 50-140mm F2.8 R LM OIS WR", 50, 140, Kind.teleZoom, new[] { "50-140" }),
        P("Fujifilm", "XF 23mm F1.4 R LM WR", 23, 23, Kind.prime35, new[] { "23mm" }),
        P("Fujifilm", "XF 33mm F1.4 R LM WR", 33, 33, Kind.prime50, new[] { "33mm" }),
        P("Fujifilm", "XF 56mm F1.2 R WR", 56, 56, Kind.portrait, new[] { "56mm" }),
        // Sigma / Tamron
        P("Sigma", "24-70mm F2.8 DG DN | Art", 24, 70, Kind.standardZoom, new[] { "24-70" }),
        P("Sigma", "14-24mm F2.8 DG DN | Art", 14, 24, Kind.ultraWideZoom, new[] { "14-24" }),
        P("Sigma", "35mm F1.4 DG DN | Art", 35, 35, Kind.prime35, new[] { "35mm f1.4" }),
        P("Sigma", "85mm F1.4 DG DN | Art", 85, 85, Kind.portrait, new[] { "85mm f1.4" }),
        P("Sigma", "18-35mm F1.8 DC HSM | Art", 18, 35, Kind.wideZoom, new[] { "18-35" }),
        P("Tamron", "28-75mm F/2.8 Di III VXD G2", 28, 75, Kind.standardZoom, new[] { "28-75" }),
        P("Tamron", "17-28mm F/2.8 Di III RXD", 17, 28, Kind.ultraWideZoom, new[] { "17-28" }),
        P("Tamron", "70-180mm F/2.8 Di III VXD", 70, 180, Kind.teleZoom, new[] { "70-180" }),
        P("Tamron", "28-200mm F/2.8-5.6 Di III RXD", 28, 200, Kind.travelZoom, new[] { "28-200" }),
        // Phones
        P("Apple", "iPhone main camera", 24, 26, Kind.phone, new[] { "iphone" }),
        // Generic
        P("Generic", "Ultra-wide zoom", 14, 35, Kind.ultraWideZoom, new string[0]),
        P("Generic", "Standard zoom (24-70)", 24, 70, Kind.standardZoom, new string[0]),
        P("Generic", "Kit zoom (18-55)", 18, 55, Kind.kitZoom, new string[0]),
        P("Generic", "Telephoto zoom (70-200)", 70, 200, Kind.teleZoom, new string[0]),
        P("Generic", "Wide prime (20-28 mm)", 24, 24, Kind.widePrime, new string[0]),
        P("Generic", "35 mm prime", 35, 35, Kind.prime35, new string[0]),
        P("Generic", "50 mm prime", 50, 50, Kind.prime50, new string[0]),
        P("Generic", "Portrait prime (85 mm)", 85, 85, Kind.portrait, new string[0]),
    };

    public static IEnumerable<string> Makes => All.Select(l => l.Make).Distinct();
    public static LensProfile? Find(string id) => string.IsNullOrEmpty(id) ? null : All.FirstOrDefault(l => l.Id == id);

    public static LensProfile? Match(string lens, string camera)
    {
        string l = (lens ?? "").ToLowerInvariant(), cam = (camera ?? "").ToLowerInvariant();
        if (l.Length == 0 && !cam.Contains("iphone")) return null;
        if (l.Contains("iphone") || cam.Contains("iphone")) return All.FirstOrDefault(p => p.Make == "Apple");
        var compact = l.Replace(" ", "");
        LensProfile? best = null; int bestScore = 0;
        foreach (var p in All.Where(p => p.Make != "Generic"))
        {
            int score = 0;
            foreach (var k in p.Keys) { var kc = k.Replace(" ", ""); if (compact.Contains(kc)) score += 10 + kc.Length; }
            if (score <= 0) continue;
            var mk = p.Make.ToLowerInvariant();
            if (l.Contains(mk) || cam.Contains(mk) || (mk == "fujifilm" && (l.StartsWith("xf") || cam.Contains("fuji")))) score += 5;
            if (mk == "sony" && (l.StartsWith("fe ") || l.StartsWith("e "))) score += 5;
            if (mk == "canon" && (l.StartsWith("rf") || l.StartsWith("ef"))) score += 5;
            if (mk == "nikon" && l.Contains("nikkor")) score += 5;
            if ((l.StartsWith("rf") && p.Name.StartsWith("EF")) || (l.StartsWith("ef") && p.Name.StartsWith("RF"))) score -= 4;
            if (best == null || score > bestScore) { best = p; bestScore = score; }
        }
        return best;
    }

    /// Straightens distortion (zooming in a little so the frame stays filled) and brightens dark corners.
    public static ImageF Apply(ImageF img, LensProfile p, double focal, double distortion, double vignette)
    {
        var v = p.At(focal);
        double k1 = v.k1 * distortion, k2 = v.k2 * distortion;
        double cx = img.W / 2.0, cy = img.H / 2.0, cl = Math.Sqrt(cx * cx + cy * cy);
        var outImg = img;
        if (Math.Abs(k1) + Math.Abs(k2) > 0.0001)
        {
            double sc = Math.Max(1, 1 + k1 + k2);
            var o = new ImageF(img.W, img.H);
            ImageF.Rows(img.H, y =>
            {
                for (int x = 0; x < img.W; x++)
                {
                    double dx = x + 0.5 - cx, dy = y + 0.5 - cy, nx = dx / cl, ny = dy / cl, r2 = nx * nx + ny * ny;
                    double f = (1 + k1 * r2 + k2 * r2 * r2) / sc;
                    img.Sample((float)(cx + dx * f), (float)(cy + dy * f), out var r, out var g, out var b);
                    int i = (y * img.W + x) * 3; o.P[i] = r; o.P[i + 1] = g; o.P[i + 2] = b;
                }
            });
            outImg = o;
        }
        double stops = v.vig * vignette;
        if (stops > 0.01)
        {
            var P = outImg.P; int W = outImg.W;
            ImageF.Rows(outImg.H, y =>
            {
                for (int x = 0; x < W; x++)
                {
                    double nx = (x + 0.5 - cx) / cl, ny = (y + 0.5 - cy) / cl, r2 = nx * nx + ny * ny;
                    float g = (float)Math.Pow(2, stops * r2 * (0.6 + 0.4 * r2));
                    int i = (y * W + x) * 3; P[i] *= g; P[i + 1] *= g; P[i + 2] *= g;
                }
            });
        }
        return outImg;
    }
}
