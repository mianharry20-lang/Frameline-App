using Frameline.Imaging;
using Frameline.Model;

namespace Frameline.Engine;

/// Night Mode: measures how noisy a photo really is and sets noise reduction to match; dark photos also get
/// Auto Tone. One click for evening receptions, mehndi nights and high-ISO shots.
public static class Night
{
    /// Noise level (standard deviation, sRGB-encoded 0…1) of the image as given — Immerkær's method on the
    /// flatter half of the picture, so edges and texture do not count as noise.
    public static double Noise(ImageF img)
    {
        int W = img.W, H = img.H;
        if (W < 8 || H < 8) return 0;
        var g = new float[W * H];
        for (int i = 0, j = 0; i < g.Length; i++, j += 3) g[i] = Srgb.EncodeF(ImageF.Luma(img.P[j], img.P[j + 1], img.P[j + 2]));
        int step = Math.Max(1, (int)Math.Sqrt((double)W * H / 400_000));
        var resp = new List<(float grad, float lap)>();
        for (int y = 1; y < H - 1; y += step)
            for (int x = 1; x < W - 1; x += step)
            {
                int i = y * W + x;
                float a = g[i - W - 1], b = g[i - W], c = g[i - W + 1], d = g[i - 1], e = g[i], f = g[i + 1], h0 = g[i + W - 1], k = g[i + W], l = g[i + W + 1];
                float lap = a - 2 * b + c - 2 * d + 4 * e - 2 * f + h0 - 2 * k + l;
                float gx = (c + 2 * f + l) - (a + 2 * d + h0), gy = (h0 + 2 * k + l) - (a + 2 * b + c);
                if (e < 0.02f || e > 0.98f) continue;           // clipped areas carry no noise
                resp.Add((MathF.Abs(gx) + MathF.Abs(gy), MathF.Abs(lap)));
            }
        if (resp.Count < 50) return 0;
        resp.Sort((p, q) => p.grad.CompareTo(q.grad));
        var flat = resp.Take(Math.Max(50, resp.Count / 2)).Select(r => (double)r.lap).ToList();
        return Math.Sqrt(Math.PI / 2) / 6 * flat.Average();
    }

    public sealed record Result(DevelopSettings Settings, double Noise, string Note);

    /// src is the undeveloped photo (any size); fullLong is the original's long edge in pixels.
    public static Result Apply(Engine e, ImageF src, DevelopSettings b, double fullLong, int iso)
    {
        var work = src.Long > 1600 ? src.Fit(1600) : src;
        double f = fullLong > 0 ? Math.Max(1, fullLong / work.Long) : 1;
        // downsizing averages noise away: scale back to what the full-size photo shows
        double sigma = Noise(work) * Math.Pow(f, 0.8);
        var lumaMean = work.Average(0, 0, work.W, work.H);
        double mean = Srgb.EncodeF((float)ImageF.Luma((float)lumaMean.r, (float)lumaMean.g, (float)lumaMean.b));
        var s = mean < 0.32 ? e.AutoTone(src, b) : b.Clone();
        // brightening makes noise stronger
        double eff = sigma * Math.Pow(2, Math.Max(0, s.exposure - b.exposure) / 2.2);
        double dn = Math.Clamp((eff - 0.003) * 2600, 0, 85);
        if (iso >= 6400) dn = Math.Max(dn, 40); else if (iso >= 3200) dn = Math.Max(dn, 25);
        dn = Math.Round(dn);
        // light, fast noise reduction only (Denoise was removed: too slow on 24 MP RAW files)
        double nrL = Math.Min(60, Math.Round(dn * 0.7));
        s.nrLuminance = Math.Max(b.nrLuminance, nrL);
        s.nrColor = Math.Max(b.nrColor, Math.Min(80, Math.Round(25 + dn * 0.6)));
        if (nrL >= 30) s.sharpenAmount = Math.Min(s.sharpenAmount, 30);
        string level = eff < 0.006 ? "low" : eff < 0.015 ? "medium" : eff < 0.03 ? "high" : "very high";
        string note = $"Noise {level} → noise reduction {s.nrLuminance:0} / colour {s.nrColor:0}" + (mean < 0.32 ? ", Auto Tone for the dark photo" : "");
        return new Result(s, eff, note);
    }
}
