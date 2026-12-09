using Frameline.Imaging;
using Frameline.Model;

namespace Frameline.Engine;

/// "Balance Tone": measures what a photo really renders to and fine-tunes Highlights, Shadows, Whites,
/// Blacks (and a little Exposure for faces) until the result is clean. Moves stay close to the current
/// settings, so a preset keeps its look and is only fitted to this photo.
public sealed partial class Engine
{
    public sealed class ToneStats
    {
        public double P005, P05, P50, P95, P995;
        public double ClipHigh, Crushed;
        public double? Face;
        public double FaceClip;
    }

    public sealed record BalanceReport(DevelopSettings Settings, List<string> Notes);

    public ToneStats MeasureTone(ImageF src, DevelopSettings s, List<RectD> faces)
    {
        var img = Output(src, s, new Options()).Fit(360);
        int w = img.W, h = img.H;
        var st = new ToneStats();
        if (w <= 4 || h <= 4) return st;
        var hist = new int[256];
        int clip = 0, crush = 0, faceN = 0, faceClip = 0; double faceSum = 0;
        var fr = faces.Select(f => new RectD(f.X * w + f.W * w * 0.2, f.Y * h + f.H * h * 0.15, f.W * w * 0.6, f.H * h * 0.7)).ToList();
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                int i = (y * w + x) * 3;
                int r = Srgb.ToByte(img.P[i]), g = Srgb.ToByte(img.P[i + 1]), b = Srgb.ToByte(img.P[i + 2]);
                int l = (2126 * r + 7152 * g + 722 * b) / 10000;
                hist[Math.Min(255, l)]++;
                int mx = Math.Max(r, Math.Max(g, b));
                if (l >= 246 && mx >= 254) clip++;
                if (l <= 2) crush++;
                if (fr.Count > 0 && fr.Any(q => x >= q.X && x < q.MaxX && y >= q.Y && y < q.MaxY))
                {
                    faceSum += l / 255.0; faceN++;
                    if (mx >= 252) faceClip++;
                }
            }
        double n = w * h;
        double Pct(double q) { int acc = 0; for (int i = 0; i < 256; i++) { acc += hist[i]; if (acc >= q * n) return i / 255.0; } return 1; }
        st.P005 = Pct(0.005); st.P05 = Pct(0.05); st.P50 = Pct(0.5); st.P95 = Pct(0.95); st.P995 = Pct(0.995);
        st.ClipHigh = clip / n; st.Crushed = crush / n;
        if (faceN > 20) { st.Face = faceSum / faceN; st.FaceClip = (double)faceClip / faceN; }
        return st;
    }

    public List<RectD> FaceRects(ImageF img)
    {
        if (FaceDetector == null) return new();
        try { return FaceDetector(img.Fit(900)).Where(f => f.W * f.H > 0.0008).OrderByDescending(f => f.W * f.H).Take(6).ToList(); }
        catch { return new(); }
    }

    public BalanceReport BalanceTone(ImageF src0, DevelopSettings start, List<RectD>? knownFaces = null)
    {
        var src = src0.Fit(1000);
        var faces = knownFaces ?? FaceRects(Output(src, start, new Options()));
        var s = start.Clone();
        var notes = new List<string>();
        var first = MeasureTone(src, s, faces);

        var plain = new DevelopSettings { temp = s.temp, tint = s.tint, exposure = s.exposure };
        var raw = MeasureTone(src, plain, new());
        bool night = raw.P50 < 0.16 && raw.P995 > 0.55;
        bool lowKey = !night && raw.P50 < 0.3;
        // a dark photo whose brightest parts are dull too is under-exposed, not a deliberate low-key image
        bool underExposed = !night && raw.P50 < 0.34 && raw.P995 < 0.72;
        double hiTol = night ? 0.02 : 0.004;

        var c0 = s.curveRGB.OrderBy(p => p.x).FirstOrDefault();
        double lift0 = c0 != null && c0.x < 0.02 ? c0.y : 0;
        bool matte = lift0 >= 0.04 || start.blacks >= 12;
        double shadowCap = night ? 25 : 75;
        double shadowMax = Math.Max(start.shadows, Math.Min(shadowCap, start.shadows + 40));
        double shadowMin = Math.Min(start.shadows, start.shadows - 40);

        var st = first;
        for (int round = 0; round < 6; round++)
        {
            bool changed = false;
            double blown = Math.Max(st.ClipHigh, st.FaceClip * 2);
            if (blown > hiTol)
            {
                if (s.highlights > -100) s.highlights = Math.Max(-100, s.highlights - Math.Round(Math.Min(35, 10 + blown * 2500)));
                else if (s.whites > start.whites - 50) s.whites = Math.Max(-100, s.whites - 10);
                else if (s.exposure > start.exposure - 0.6) s.exposure = Math.Round((s.exposure - 0.15) * 100) / 100;
                changed = true;
            }
            else if (!night && !lowKey && st.P995 < 0.9 && st.ClipHigh < hiTol / 4 && s.whites < start.whites + 30)
            {
                s.whites = Math.Min(100, s.whites + Math.Max(4, Math.Round((0.95 - st.P995) * 90))); changed = true;
            }

            double shadowFlatAt = matte ? 0.30 : lowKey ? 0.16 : 0.22;
            if (st.Crushed > (night ? 0.08 : 0.02) && st.P05 < 0.035 && s.shadows < shadowMax)
            {
                s.shadows = Math.Min(shadowMax, s.shadows + Math.Min(20, Math.Max(6, Math.Round(st.Crushed * 300)))); changed = true;
            }
            else if (st.P05 > shadowFlatAt && s.shadows > shadowMin && s.shadows > 0)
            {
                s.shadows = Math.Max(shadowMin, Math.Max(0, s.shadows - 12)); changed = true;
            }

            if (!matte)
            {
                if (st.P005 > (night ? 0.03 : 0.07) && s.blacks > start.blacks - 30) { s.blacks = Math.Max(-100, s.blacks - 6); changed = true; }
                else if (st.P005 < 0.004 && st.Crushed > 0.04 && s.blacks < start.blacks + 15) { s.blacks = Math.Min(100, s.blacks + 5); changed = true; }
            }

            // far too dark or too bright overall (not night or low-key): move exposure toward a usable middle
            if (!night && (!lowKey || underExposed))
            {
                if (st.P50 < 0.40 && st.P995 < 0.93 && (st.Face ?? 0) < 0.6 && s.exposure < start.exposure + 1.0) { s.exposure = Math.Round((s.exposure + Math.Min(0.4, (0.52 - st.P50) * 3)) * 100) / 100; changed = true; }
                else if (st.P50 > 0.84 && (st.Face ?? 1) > 0.5 && s.exposure > start.exposure - 1.0) { s.exposure = Math.Round((s.exposure - Math.Min(0.4, (st.P50 - 0.72) * 3)) * 100) / 100; changed = true; }
            }
            if (st.Face is double f)
            {
                if (f < (night || lowKey ? 0.3 : 0.38))
                {
                    if (s.shadows < shadowMax) { s.shadows = Math.Min(shadowMax, s.shadows + 8); changed = true; }
                    if (f < 0.28 && s.exposure < start.exposure + 0.6) { s.exposure = Math.Round((s.exposure + 0.1) * 100) / 100; changed = true; }
                }
                else if (f > 0.78 && s.exposure > start.exposure - 0.6)
                {
                    s.exposure = Math.Round((s.exposure - 0.1) * 100) / 100;
                    s.highlights = Math.Max(-100, s.highlights - 8); changed = true;
                }
            }
            if (!changed) break;
            st = MeasureTone(src, s, faces);
        }

        void Note(string name, double a, double b, string fmt = "+0;-0")
        {
            if (Math.Abs(a - b) >= 0.5 || (name == "Exposure" && Math.Abs(a - b) >= 0.04))
                notes.Add($"{name} {(b - a).ToString(fmt, System.Globalization.CultureInfo.InvariantCulture)}");
        }
        Note("Highlights", start.highlights, s.highlights); Note("Shadows", start.shadows, s.shadows);
        Note("Whites", start.whites, s.whites); Note("Blacks", start.blacks, s.blacks);
        Note("Exposure", start.exposure, s.exposure, "+0.00;-0.00");
        return new BalanceReport(s, notes);
    }
}

/// Lightroom-style white balance presets.
public sealed record WBPreset(string Name, double Kelvin, double Tint)
{
    public static readonly WBPreset[] All =
    {
        new("Daylight", 5500, 5), new("Cloudy", 6500, 5), new("Shade", 7500, 5),
        new("Tungsten", 2850, 0), new("Fluorescent", 3800, 10), new("Flash", 5500, 0),
    };
    public static double Temp(double kelvin, double asShot) => Math.Clamp(Math.Round(1e6 / asShot - 1e6 / kelvin), -100, 100);
    public static double KelvinFor(double temp, double asShot) { double mired = 1e6 / asShot - temp; return mired > 20 ? 1e6 / mired : 50000; }
}
