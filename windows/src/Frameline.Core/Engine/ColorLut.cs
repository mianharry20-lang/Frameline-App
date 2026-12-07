using Frameline.Model;
using Frameline.Imaging;

namespace Frameline.Engine;

/// 3-D colour table (sRGB-encoded in and out) holding the whole global colour/tone stage.
/// A straight port of the Mac app's ColorLUT, so both apps give the same look.
public sealed class ColorLut
{
    public const int Dim = 40;
    public readonly int N;
    public readonly float[] T;   // N³ × 3, index ((b*N + g)*N + r)*3
    public ColorLut(int n, float[] t) { N = n; T = t; }

    // MARK: curves
    public static Func<double, double> Monotone(IList<CurvePoint> pts0)
    {
        var p = pts0.OrderBy(q => q.x).ToArray();
        int n = p.Length;
        if (n < 2) return x => x;
        var xs = p.Select(q => q.x).ToArray(); var ys = p.Select(q => q.y).ToArray();
        var d = new double[n - 1];
        for (int i = 0; i < n - 1; i++) d[i] = (ys[i + 1] - ys[i]) / Math.Max(xs[i + 1] - xs[i], 1e-6);
        var m = new double[n];
        m[0] = d[0]; m[n - 1] = d[n - 2];
        for (int i = 1; i < n - 1; i++) m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2;
        for (int i = 0; i < n - 1; i++)
        {
            if (d[i] == 0) { m[i] = 0; m[i + 1] = 0; continue; }
            double a = m[i] / d[i], b = m[i + 1] / d[i], s = a * a + b * b;
            if (s > 9) { double t = 3 / Math.Sqrt(s); m[i] = t * a * d[i]; m[i + 1] = t * b * d[i]; }
        }
        return x =>
        {
            if (x <= xs[0]) return ys[0];
            if (x >= xs[n - 1]) return ys[n - 1];
            int i = 0;
            while (x > xs[i + 1]) i++;
            double h = xs[i + 1] - xs[i], t = (x - xs[i]) / h, t2 = t * t, t3 = t2 * t;
            return (2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h * m[i] + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h * m[i + 1];
        };
    }

    public static Func<double, double> Parametric(DevelopSettings s)
    {
        var regions = new (double amt, double a, double b)[] { (s.pcShadows, 0, 0.25), (s.pcDarks, 0.25, 0.5), (s.pcLights, 0.5, 0.75), (s.pcHighlights, 0.75, 1) };
        if (regions.All(r => r.amt == 0)) return x => x;
        return x =>
        {
            double y = x;
            foreach (var (amt, a, b) in regions)
            {
                if (amt == 0) continue;
                double c = (a + b) / 2, w = (b - a) * 1.25 + 0.08, t = (x - c) / w;
                y += amt / 100 * 0.16 * Math.Exp(-t * t * 2.2) * Math.Min(1, Math.Min(x * 6, (1 - x) * 6));
            }
            return y;
        };
    }

    static double[] Table(Func<double, double> f, int size = 1024)
    {
        var t = new double[size];
        for (int i = 0; i < size; i++) t[i] = Math.Clamp(f(i / (double)(size - 1)), 0, 1);
        return t;
    }
    static double Lookup(double[] t, double x)
    {
        double f = Math.Clamp(x, 0, 1) * (t.Length - 1);
        int i = (int)f, j = Math.Min(i + 1, t.Length - 1); double a = f - i;
        return t[i] * (1 - a) + t[j] * a;
    }

    // MARK: colour helpers
    public static double Luma(double r, double g, double b) => 0.2126 * r + 0.7152 * g + 0.0722 * b;
    public static (double h, double s, double v) Rgb2Hsv(double r, double g, double b)
    {
        double mx = Math.Max(r, Math.Max(g, b)), mn = Math.Min(r, Math.Min(g, b)), d = mx - mn, h = 0;
        if (d > 1e-9)
        {
            if (mx == r) { h = (g - b) / d; if (h < 0) h += 6; }
            else if (mx == g) h = (b - r) / d + 2;
            else h = (r - g) / d + 4;
            h /= 6;
        }
        return (h, mx > 0 ? d / mx : 0, mx);
    }
    public static (double r, double g, double b) Hsv2Rgb(double h, double s, double v)
    {
        double hh = (h - Math.Floor(h)) * 6; int i = (int)hh; double f = hh - i;
        double p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
        return (i % 6) switch { 0 => (v, t, p), 1 => (q, v, p), 2 => (p, v, t), 3 => (p, q, v), 4 => (t, p, v), _ => (v, p, q) };
    }
    static readonly double[] Centers9 = { 0, 30, 60, 120, 180, 240, 270, 300, 360 };
    public static double[] BandWeights(double hueDeg)
    {
        var w = new double[8];
        for (int i = 0; i < 8; i++)
        {
            double h = hueDeg;
            if (i == 0 && h > 300) h -= 360;
            double c0 = Centers9[i], prev = i == 0 ? -60 : Centers9[i - 1], next = Centers9[i + 1];
            w[i] = h < c0 ? Math.Clamp((h - prev) / (c0 - prev), 0, 1) : Math.Clamp(1 - (h - c0) / (next - c0), 0, 1);
        }
        return w;
    }
    public static double Smoothstep(double a, double b, double x) { double t = Math.Clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t); }

    static bool IsIdentity(List<CurvePoint> c) => c.Count == 2 && c[0].x == 0 && c[0].y == 0 && c[1].x == 1 && c[1].y == 1;

    // MARK: main table
    public static ColorLut Build(DevelopSettings s)
    {
        int n = Dim;
        var outT = new float[n * n * n * 3];
        var master = Table(Monotone(s.curveRGB));
        var par = Table(Parametric(s));
        var cr = Table(Monotone(s.curveR)); var cg = Table(Monotone(s.curveG)); var cb = Table(Monotone(s.curveB));
        bool identityCurves = IsIdentity(s.curveRGB) && IsIdentity(s.curveR) && IsIdentity(s.curveG) && IsIdentity(s.curveB)
            && s.pcShadows == 0 && s.pcDarks == 0 && s.pcLights == 0 && s.pcHighlights == 0;
        double con = s.contrast / 100, wh = s.whites / 100, bl = s.blacks / 100;
        double hiPos = Math.Max(0, s.highlights) / 100;
        double sat = s.saturation / 100, vib = s.vibrance / 100;
        var hsl = s.hsl;
        bool hslActive = !(hsl.hue.All(v => v == 0) && hsl.sat.All(v => v == 0) && hsl.lum.All(v => v == 0));
        var g = s.grading;
        bool gradeActive = new[] { g.shadows, g.midtones, g.highlights, g.global }.Any(w => w.sat != 0 || w.lum != 0);
        var cal = s.calibration;
        bool calActive = !cal.IsZero;
        (double, double, double) Tint(GradeWheel w, double k)
        {
            var (r, gg, b) = Hsv2Rgb(w.hue / 360, 1, 1);
            double a = w.sat / 100 * k;
            return ((r - 0.5) * a, (gg - 0.5) * a, (b - 0.5) * a);
        }
        var tS = Tint(g.shadows, 0.35); var tM = Tint(g.midtones, 0.3); var tH = Tint(g.highlights, 0.3); var tG = Tint(g.global, 0.25);
        double pivot = 0.5 - g.balance / 100 * 0.3, blend = 0.3 + 0.7 * g.blending / 100;

        Parallel.For(0, n, bi =>
        {
            int idx = bi * n * n * 3;
            for (int gi = 0; gi < n; gi++)
            for (int ri = 0; ri < n; ri++)
            {
                double r = ri / (double)(n - 1), gg = gi / (double)(n - 1), b = bi / (double)(n - 1);
                // calibration
                if (calActive)
                {
                    var (h, sv, v) = Rgb2Hsv(r, gg, b);
                    double hd = h * 360;
                    double Near(double c) { double dd = Math.Abs(((hd - c + 540) % 360) - 180); return Math.Max(0, 1 - dd / 90); }
                    double wr = Near(0), wgr = Near(120), wbl = Near(240);
                    double dh = (wr * cal.redHue + wgr * cal.greenHue + wbl * cal.blueHue) / 100 * 20 / 360;
                    double ds = 1 + (wr * cal.redSat + wgr * cal.greenSat + wbl * cal.blueSat) / 100 * 0.6;
                    (r, gg, b) = Hsv2Rgb(h + dh, Math.Min(1, sv * ds), v);
                    if (cal.shadowTint != 0)
                    {
                        double w = Math.Pow(1 - Math.Min(1, Luma(r, gg, b) * 2), 2);
                        gg -= cal.shadowTint / 100 * 0.06 * w;
                        r += cal.shadowTint / 100 * 0.03 * w; b += cal.shadowTint / 100 * 0.03 * w;
                    }
                }
                // tone on luminance
                double y0 = Luma(r, gg, b), y = y0;
                double bp = -bl * 0.07;
                y = (y - bp) / (1 - bp);
                y = y * (1 + wh * 0.32 * y * y);
                if (hiPos > 0) { double w = Math.Clamp((y - 0.45) / 0.55, 0, 1); y += hiPos * 0.18 * w * w * (1.2 - y); }
                if (con != 0)
                {
                    double p = 0.45, yc = Math.Clamp(y, 0, 1);
                    double S = yc < p ? p * Math.Pow(yc / p, 2) : 1 - (1 - p) * Math.Pow((1 - yc) / (1 - p), 2);
                    y += con * 0.85 * (S - yc);
                }
                y = Math.Max(0, y);
                if (y0 > 1e-5)
                {
                    double k = y / y0;
                    double cs = k > 1 ? Math.Pow(k, 0.5) : k;
                    if (bl > 0) cs *= 1 - 0.35 * bl * (1 - Math.Min(1, y * 2));
                    r = y + (r - y0) * cs; gg = y + (gg - y0) * cs; b = y + (b - y0) * cs;
                    double mn = Math.Min(r, Math.Min(gg, b));
                    if (mn < 0 && y > mn) { double t = y / (y - mn); r = y + (r - y) * t; gg = y + (gg - y) * t; b = y + (b - y) * t; }
                }
                else { r = y; gg = y; b = y; }
                double mx = Math.Max(r, Math.Max(gg, b));
                if (mx > 1) { double t = Math.Min(1, (mx - 1) / mx); r = r / mx * (1 - t) + t; gg = gg / mx * (1 - t) + t; b = b / mx * (1 - t) + t; }
                // vibrance / saturation
                double ly = Luma(r, gg, b);
                if (sat != 0 || vib != 0)
                {
                    double mxs = Math.Max(r, Math.Max(gg, b)), csat = Math.Min(1, (mxs - Math.Min(r, Math.Min(gg, b))) / Math.Max(mxs, 0.15));
                    double skin = (r > gg && gg > b) ? 0.5 : 0;
                    double k = Math.Max(0, 1 + sat + vib * 1.2 * (1 - csat) * (vib > 0 ? (1 - skin) : 1));
                    r = ly + (r - ly) * k; gg = ly + (gg - ly) * k; b = ly + (b - ly) * k;
                    double mn = Math.Min(r, Math.Min(gg, b));
                    if (mn < 0 && ly > mn) { double t = Math.Max(0, ly) / (ly - mn); r = ly + (r - ly) * t; gg = ly + (gg - ly) * t; b = ly + (b - ly) * t; }
                }
                // colour mixer / B&W mix
                if (s.bw || hslActive)
                {
                    var (h, sv, v) = Rgb2Hsv(Math.Clamp(r, 0, 1), Math.Clamp(gg, 0, 1), Math.Clamp(b, 0, 1));
                    var w = BandWeights(h * 360);
                    double dh = 0, ds = 0, dl = 0;
                    for (int i = 0; i < 8; i++) { dh += w[i] * At(hsl.hue, i); ds += w[i] * At(hsl.sat, i); dl += w[i] * At(hsl.lum, i); }
                    dh /= 100; ds /= 100; dl /= 100;
                    if (s.bw)
                    {
                        double grey = Math.Max(0, ly + dl * 0.45 * sv * Math.Max(ly, 0.15));
                        r = grey; gg = grey; b = grey;
                    }
                    else
                    {
                        double smooth = Math.Min(1, sv / 0.15);
                        var (nr, ng, nb) = Hsv2Rgb(h + dh * 30 / 360 * smooth, Math.Min(1, sv * (1 + ds)), v);
                        double ny = Luma(nr, ng, nb);
                        double targ = ly * (1 + dl * 0.6 * Math.Min(1, sv / 0.3));
                        r = nr + (targ - ny); gg = ng + (targ - ny); b = nb + (targ - ny);
                    }
                    ly = Luma(r, gg, b);
                }
                // colour grading
                if (gradeActive)
                {
                    double l = Math.Clamp(ly, 0, 1);
                    double wS = 1 - Smoothstep(0, pivot * (0.6 + blend), l);
                    double wHh = Smoothstep(1 - (1 - pivot) * (0.6 + blend), 1, l);
                    double wM = Math.Max(0, 1 - wS - wHh);
                    double tr = wS * tS.Item1 + wM * tM.Item1 + wHh * tH.Item1 + tG.Item1;
                    double tg = wS * tS.Item2 + wM * tM.Item2 + wHh * tH.Item2 + tG.Item2;
                    double tb = wS * tS.Item3 + wM * tM.Item3 + wHh * tH.Item3 + tG.Item3;
                    double tl = Luma(tr, tg, tb); tr -= tl; tg -= tl; tb -= tl;
                    double lum = wS * g.shadows.lum * 0.0025 + wM * g.midtones.lum * 0.0025 + wHh * g.highlights.lum * 0.0025 + g.global.lum * 0.002;
                    // a tint can only take away colour a channel has (a navy suit must not turn electric)
                    static double Take(double c, double t) => t >= 0 ? t : t * Math.Max(0, c) / (Math.Max(0, c) - t);
                    r += Take(r, tr) + lum; gg += Take(gg, tg) + lum; b += Take(b, tb) + lum;
                }
                // tone curves
                if (!identityCurves)
                {
                    r = Lookup(cr, Lookup(master, Lookup(par, r)));
                    gg = Lookup(cg, Lookup(master, Lookup(par, gg)));
                    b = Lookup(cb, Lookup(master, Lookup(par, b)));
                }
                outT[idx] = (float)Math.Clamp(r, 0, 1); outT[idx + 1] = (float)Math.Clamp(gg, 0, 1); outT[idx + 2] = (float)Math.Clamp(b, 0, 1);
                idx += 3;
            }
        });
        return new ColorLut(n, outT);
    }
    static double At(double[] a, int i) => i < a.Length ? a[i] : 0;

    /// Small table for a mask's local tone/colour.
    public static ColorLut Local(LocalAdjust a)
    {
        var s = new DevelopSettings { contrast = a.contrast, whites = a.whites, blacks = a.blacks, saturation = a.saturation, highlights = Math.Max(0, a.highlights) };
        return Build(s);
    }

    /// Table turning a colour into a range-mask weight (white = selected); the weight is in channel 0.
    public static ColorLut Range(RangeRefine rr)
    {
        int n = 32;
        var t = new float[n * n * n * 3];
        double lo = rr.lo / 100, hi = rr.hi / 100, sm = Math.Max(0.005, rr.smooth / 100 * 0.25);
        int idx = 0;
        for (int bi = 0; bi < n; bi++) for (int gi = 0; gi < n; gi++) for (int ri = 0; ri < n; ri++)
        {
            double r = ri / (double)(n - 1), g = gi / (double)(n - 1), b = bi / (double)(n - 1), w = 1;
            if (rr.mode == 1)
            {
                double y = Luma(r, g, b);
                w = Smoothstep(lo - sm, lo + sm, y) * (1 - Smoothstep(hi - sm, hi + sm, y));
            }
            else if (rr.mode == 2)
            {
                var (h, sv, _) = Rgb2Hsv(r, g, b);
                double d = Math.Abs(((h * 360 - rr.hue + 540) % 360) - 180);
                double half = Math.Max(5, rr.hueRange / 2);
                w = (1 - Smoothstep(half, half * 1.6, d)) * Smoothstep(rr.satMin / 100 * 0.6, rr.satMin / 100 + 0.05, sv);
            }
            float f = (float)w; t[idx] = f; t[idx + 1] = f; t[idx + 2] = f; idx += 3;
        }
        return new ColorLut(n, t);
    }

    /// Trilinear lookup of an sRGB-encoded colour (0…1).
    public void Map(float r, float g, float b, out float or, out float og, out float ob)
    {
        int n1 = N - 1;
        float fr = Math.Clamp(r, 0, 1) * n1, fg = Math.Clamp(g, 0, 1) * n1, fb = Math.Clamp(b, 0, 1) * n1;
        int r0 = Math.Min((int)fr, n1 - 1), g0 = Math.Min((int)fg, n1 - 1), b0 = Math.Min((int)fb, n1 - 1);
        float dr = fr - r0, dg = fg - g0, db = fb - b0;
        int N2 = N * N;
        int i000 = ((b0 * N + g0) * N + r0) * 3;
        int i100 = i000 + 3, i010 = i000 + N * 3, i110 = i010 + 3, i001 = i000 + N2 * 3, i101 = i001 + 3, i011 = i001 + N * 3, i111 = i011 + 3;
        float w000 = (1 - dr) * (1 - dg) * (1 - db), w100 = dr * (1 - dg) * (1 - db), w010 = (1 - dr) * dg * (1 - db), w110 = dr * dg * (1 - db);
        float w001 = (1 - dr) * (1 - dg) * db, w101 = dr * (1 - dg) * db, w011 = (1 - dr) * dg * db, w111 = dr * dg * db;
        or = T[i000] * w000 + T[i100] * w100 + T[i010] * w010 + T[i110] * w110 + T[i001] * w001 + T[i101] * w101 + T[i011] * w011 + T[i111] * w111;
        og = T[i000 + 1] * w000 + T[i100 + 1] * w100 + T[i010 + 1] * w010 + T[i110 + 1] * w110 + T[i001 + 1] * w001 + T[i101 + 1] * w101 + T[i011 + 1] * w011 + T[i111 + 1] * w111;
        ob = T[i000 + 2] * w000 + T[i100 + 2] * w100 + T[i010 + 2] * w010 + T[i110 + 2] * w110 + T[i001 + 2] * w001 + T[i101 + 2] * w101 + T[i011 + 2] * w011 + T[i111 + 2] * w111;
    }

    /// Applies the table to a linear image (encode → table → decode).
    public void Apply(ImageF img)
    {
        var P = img.P;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                Map(Srgb.EncodeF(P[i]), Srgb.EncodeF(P[i + 1]), Srgb.EncodeF(P[i + 2]), out var r, out var g, out var b);
                P[i] = Srgb.DecodeF(r); P[i + 1] = Srgb.DecodeF(g); P[i + 2] = Srgb.DecodeF(b);
            }
        });
    }
}
