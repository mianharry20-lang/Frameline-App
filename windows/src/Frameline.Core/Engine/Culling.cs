using Frameline.Imaging;
using Frameline.Model;

namespace Frameline.Engine;

public sealed class CullOptions
{
    public bool PickBest = true, PickGoodSingles = true, RejectBlur = true, RejectEyes = true, RejectDupes = true;
    public bool RejectExposure, StarsFromScore;
    public bool KeepManual = true;
    public int Strictness = 1;   // 0 relaxed, 1 normal, 2 strict
}

/// A face found by the AI layer: box normalised with a top-left origin; eyes and quality when known.
public sealed record FaceInfo(RectD Box, bool? EyesClosed, double Quality);

/// On-device culling: focus, camera shake, exposure, faces and closed eyes, similar-shot grouping.
/// Same scoring as the Mac app; faces come from the AI layer when it is available.
public static class Culler
{
    /// Finds faces in an 8-bit grey preview (set by the AI layer).
    public static Func<ImageF, List<FaceInfo>>? FaceFinder;

    public sealed class Raw
    {
        public CullInfo Info = new();
        public float[]? Print;
        public DateTime Date;
    }

    public static ImageF? Preview(string path, int longEdge = 1024) => Codec.Decode(path, longEdge);

    public static Raw? Analyze(string path, DateTime date)
    {
        var img = Preview(path);
        if (img == null) return null;
        img = img.Fit(1024);
        int w = img.W, h = img.H;
        if (w <= 16 || h <= 16) return null;
        var gray = new byte[w * h];
        for (int i = 0; i < w * h; i++) gray[i] = Srgb.ToByte(ImageF.Luma(img.P[i * 3], img.P[i * 3 + 1], img.P[i * 3 + 2]));
        var info = new CullInfo();
        long sum = 0; int hi = 0, lo = 0; var hist = new int[256];
        foreach (var v in gray) { sum += v; hist[v]++; if (v >= 250) hi++; else if (v <= 4) lo++; }
        double n = w * h;
        info.brightness = sum / n / 255; info.clipped = hi / n; info.crushed = lo / n;
        double Pct(double q) { int acc = 0; int target = (int)(q * n); for (int i = 0; i < 256; i++) { acc += hist[i]; if (acc >= target) return i / 255.0; } return 1; }
        info.p05 = Pct(0.05); info.p50 = Pct(0.5); info.p95 = Pct(0.95);
        info.sharpness = Focus(gray, w, h, 0, 0, w, h, 0.1);
        info.motion = MotionBias(gray, w, h);

        List<FaceInfo> faces = new();
        if (FaceFinder != null) { try { faces = FaceFinder(img).Where(f => f.Box.W * w >= 48).ToList(); } catch { } }
        info.faces = faces.Count;
        var faceSharp = new List<double>();
        foreach (var f in faces)
        {
            var b = f.Box;
            faceSharp.Add(Focus(gray, w, h, (int)(b.X * w), (int)(b.Y * h), (int)(b.MaxX * w), (int)(b.MaxY * h), 0.3));
            const double m = 0.01;
            if (b.X < m || b.Y < m || b.MaxX > 1 - m || b.MaxY > 1 - m) info.edgeFaces++;
            if (f.EyesClosed == true) info.eyesClosed++;
        }
        info.subjectSharpness = faceSharp.Count > 0 ? faceSharp.Max() : 0;
        info.faceQuality = faces.Count > 0 ? faces.Average(f => f.Quality) : 0;
        return new Raw { Info = info, Print = FeaturePrint(img), Date = date };
    }

    /// Detail smeared in one direction (camera shake): ~1 = even, 2.5+ = smeared.
    public static double MotionBias(byte[] g, int w, int h)
    {
        const int tile = 32;
        if (w <= tile * 2 || h <= tile * 2) return 1;
        var tiles = new List<(double e, double[] d)>();
        for (int ty = 1; ty + tile < h - 1; ty += tile)
            for (int tx = 1; tx + tile < w - 1; tx += tile)
            {
                var d = new double[4];
                for (int y = ty; y < ty + tile; y += 2)
                {
                    int row = y * w;
                    for (int x = tx; x < tx + tile; x += 2)
                    {
                        double c = g[row + x], a = g[row + x + 1] - c, b = g[row + x + w] - c, p = g[row + x + w + 1] - c, q = g[row + x + w - 1] - c;
                        d[0] += a * a; d[1] += b * b; d[2] += p * p * 0.5; d[3] += q * q * 0.5;
                    }
                }
                tiles.Add((d.Sum(), d));
            }
        if (tiles.Count <= 8) return 1;
        tiles.Sort((a, b) => b.e.CompareTo(a.e));
        var s = new double[4];
        foreach (var t in tiles.Take(Math.Max(6, tiles.Count / 5))) for (int i = 0; i < 4; i++) s[i] += t.d[i];
        return s.Max() / Math.Max(1e-6, s.Min());
    }

    /// Laplacian variance per tile, averaged over the sharpest share of tiles.
    public static double Focus(byte[] g, int w, int h, int rx0, int ry0, int rx1, int ry1, double topShare)
    {
        int x0 = Math.Max(1, rx0), x1 = Math.Min(w - 1, rx1), y0 = Math.Max(1, ry0), y1 = Math.Min(h - 1, ry1);
        if (x1 - x0 <= 8 || y1 - y0 <= 8) return 0;
        int tile = Math.Max(8, Math.Min(32, Math.Min(x1 - x0, y1 - y0) / 4));
        var vars = new List<double>();
        for (int ty = y0; ty < y1; ty += tile)
        {
            int ey = Math.Min(y1, ty + tile);
            for (int tx = x0; tx < x1; tx += tile)
            {
                int ex = Math.Min(x1, tx + tile);
                double s = 0, s2 = 0, c = 0;
                for (int y = ty; y < ey; y++)
                {
                    int row = y * w;
                    for (int x = tx; x < ex; x++)
                    {
                        double l = 4.0 * g[row + x] - g[row + x - 1] - g[row + x + 1] - g[row + x - w] - g[row + x + w];
                        s += l; s2 += l * l; c++;
                    }
                }
                if (c > 16) vars.Add(s2 / c - (s / c) * (s / c));
            }
        }
        if (vars.Count == 0) return 0;
        vars.Sort((a, b) => b.CompareTo(a));
        int k = Math.Max(1, (int)(vars.Count * topShare));
        return vars.Take(k).Average();
    }

    /// A small description of what the picture looks like: a 12×12 layout of brightness (normalised, so a
    /// slightly brighter frame of the same scene still matches) and colour. Burst frames land close together.
    public static float[] FeaturePrint(ImageF img)
    {
        const int G = 12;
        var s = img.Resize(G, G);
        var f = new float[G * G * 3];
        double mean = 0;
        var l = new double[G * G];
        for (int i = 0; i < G * G; i++) { l[i] = Srgb.EncodeF(ImageF.Luma(s.P[i * 3], s.P[i * 3 + 1], s.P[i * 3 + 2])); mean += l[i]; }
        mean /= G * G;
        double sd = Math.Sqrt(l.Sum(v => (v - mean) * (v - mean)) / (G * G)) + 0.03;
        for (int i = 0; i < G * G; i++)
        {
            float r = Srgb.EncodeF(s.P[i * 3]), g = Srgb.EncodeF(s.P[i * 3 + 1]), b = Srgb.EncodeF(s.P[i * 3 + 2]);
            f[i * 3] = (float)((l[i] - mean) / sd);
            f[i * 3 + 1] = (r - g) * 4;
            f[i * 3 + 2] = (b - (r + g) / 2) * 4;
        }
        return f;
    }

    /// Distance between two prints, on about the same scale as Apple's feature prints (≈0.1 burst, 0.6+ different).
    public static double Distance(float[]? a, float[]? b)
    {
        if (a == null || b == null || a.Length != b.Length) return double.PositiveInfinity;
        double d = 0;
        for (int i = 0; i < a.Length; i++) { double x = a[i] - b[i]; d += x * x; }
        return Math.Sqrt(d / a.Length) * 0.45;
    }

    /// Scores, groups and labels a batch of analysed photos (input order kept).
    public static List<CullInfo> Finish(List<Raw> raws, int strictness)
    {
        var infos = raws.Select(r => r.Info).ToList();
        if (infos.Count == 0) return infos;
        int st = Math.Clamp(strictness, 0, 2);
        var sharpSorted = infos.Select(f => f.sharpness).OrderBy(v => v).ToList();
        double rf = Math.Max(sharpSorted[Math.Min(sharpSorted.Count - 1, (int)(sharpSorted.Count * 0.8))], 120);
        double blurLimit = new[] { 0.18, 0.28, 0.4 }[st], absoluteBlur = new[] { 12.0, 20.0, 35.0 }[st];

        // Everyone's eyes shut in a one- or two-person shot is usually a pose (a kiss, foreheads together, the
        // bride looking down), not a blink: it is only a blink when a similar frame of the same moment has them open.
        bool Pose(CullInfo f) => f.faces is > 0 and <= 2 && f.eyesClosed == f.faces;
        foreach (var f in infos)
        {
            double global = Math.Min(1, f.sharpness / rf);
            double subject = f.faces > 0 ? Math.Min(1, f.subjectSharpness / (rf * 0.6)) : global;
            double sharp = f.faces > 0 ? 0.35 * global + 0.65 * subject : global;
            bool hasKey = f.p95 > 0;
            bool lowKey = hasKey && f.p50 < 0.25 && f.p95 > 0.5;
            bool highKey = hasKey && f.p50 > 0.7 && f.p05 > 0.35;
            double target = lowKey ? Math.Max(f.brightness, 0.2) : highKey ? Math.Min(f.brightness, 0.72) : 0.47;
            double expoErr = Math.Abs(f.brightness - target) / 0.4;
            double expo = Math.Max(0, 1 - expoErr * expoErr - f.clipped * (highKey ? 1.5 : 3) - Math.Max(0, f.crushed - (lowKey ? 0.2 : 0.05)) * 2);
            bool shaken = f.motion > new[] { 3.2, 2.7, 2.3 }[st] && global < 0.75;
            double eyes = Pose(f) ? 0.85 : f.faces > 0 ? 1 - (double)f.eyesClosed / f.faces : 1;
            double face = f.faces > 0 ? f.faceQuality : 0.55;
            double s = 0.38 * sharp + 0.16 * expo + 0.18 * eyes + 0.12 * face;
            s += f.aesthetic is double a ? 0.16 * (a + 1) / 2 : 0.16 * (0.5 * sharp + 0.5 * expo);
            if (shaken) s -= 0.12;
            if (f.faces > 0 && f.edgeFaces * 2 >= f.faces) s -= 0.05;
            if (f.eyesClosed > 0 && f.faces >= 3) s -= 0.06;
            f.score = Math.Max(0, Math.Round(s * 100));
            f.issues = new();
            if (sharp < blurLimit || f.sharpness < absoluteBlur || (shaken && global < 0.5)) f.issues.Add("blur");
            if (shaken) f.issues.Add("shake");
            if (f.eyesClosed > 0 && f.eyesClosed * 2 >= f.faces && !Pose(f)) f.issues.Add("eyes");
            bool dark = hasKey ? (f.p95 < 0.3 && f.clipped < 0.01) : (f.brightness < 0.14 && f.clipped < 0.01);
            if (dark) f.issues.Add("dark");
            if ((f.brightness > 0.86 && !(highKey && f.clipped < 0.1)) || f.clipped > 0.22) f.issues.Add("bright");
            if (f.issues.Contains("blur")) f.score = Math.Min(f.score, 35);
            if (f.issues.Contains("eyes")) f.score = Math.Min(f.score, 40);
        }

        double threshold = new[] { 0.25, 0.3, 0.38 }[st];
        var order = Enumerable.Range(0, raws.Count).OrderBy(i => raws[i].Date).ToList();
        var groupOf = new int[raws.Count];
        int next = 0;
        for (int k = 0; k < order.Count; k++)
        {
            int i = order[k];
            (double dist, int group)? best = null;
            for (int back = k - 1; back >= Math.Max(0, k - 6); back--)
            {
                int p = order[back];
                double dt = (raws[i].Date - raws[p].Date).TotalSeconds;
                if (dt > 90) break;
                double d = Distance(raws[p].Print, raws[i].Print);
                double limit = dt <= 3 ? threshold * 1.25 : threshold;
                if (d < limit && d < (best?.dist ?? double.PositiveInfinity)) best = (d, groupOf[p]);
            }
            if (best is { } bm) groupOf[i] = bm.group; else groupOf[i] = ++next;
        }
        // a "pose" frame next to a frame of the same moment with eyes open was a blink after all
        foreach (var grp in Enumerable.Range(0, raws.Count).GroupBy(i => groupOf[i]))
        {
            var idx = grp.ToList();
            bool openTwin = idx.Any(i => infos[i].faces > 0 && infos[i].eyesClosed < infos[i].faces && !infos[i].issues.Contains("blur"));
            if (!openTwin) continue;
            foreach (var i in idx.Where(i => Pose(infos[i]) && !infos[i].issues.Contains("eyes")))
            { infos[i].issues.Add("eyes"); infos[i].score = Math.Min(infos[i].score, 40); }
        }
        int label = 0;
        foreach (var grp in Enumerable.Range(0, raws.Count).GroupBy(i => groupOf[i]).OrderBy(g => g.Key))
        {
            var idx = grp.ToList();
            if (idx.Count == 1)
            {
                var f = infos[idx[0]];
                f.group = 0; f.groupSize = 1; f.best = false; f.keeper = f.issues.Count == 0;
                continue;
            }
            label++;
            var clean = idx.Where(i => !infos[i].issues.Contains("blur") && !infos[i].issues.Contains("eyes")).ToList();
            var pool = clean.Count == 0 ? idx : clean;
            double top = Math.Max(1e-6, pool.Max(i => infos[i].faces > 0 ? infos[i].subjectSharpness : infos[i].sharpness));
            double Rank(int i)
            {
                var f = infos[i];
                double sh = (f.faces > 0 ? f.subjectSharpness : f.sharpness) / top;
                double open = f.faces > 0 ? 1 - (double)f.eyesClosed / f.faces : 1;
                return f.score + 18 * sh + 10 * open - (f.issues.Contains("shake") ? 10 : 0);
            }
            int bestI = pool.OrderByDescending(Rank).First();
            foreach (var i in idx)
            {
                var f = infos[i];
                f.group = label; f.groupSize = idx.Count; f.best = i == bestI;
                f.keeper = i == bestI && clean.Contains(i);
                if (i != bestI) f.issues.Add("dupe");
            }
        }
        return infos;
    }

    /// Flag / rating change the options ask for (null = leave as is).
    public static (int? flag, int? stars) Decision(CullInfo f, CullOptions o)
    {
        int? flag = null;
        bool bad = (o.RejectBlur && f.issues.Contains("blur")) || (o.RejectEyes && f.issues.Contains("eyes"))
            || (o.RejectExposure && (f.issues.Contains("dark") || f.issues.Contains("bright")));
        if (bad) flag = -1;
        else if (f.group > 0 && !f.best && o.RejectDupes) flag = -1;
        else if (f.group > 0 && f.best && o.PickBest) flag = 1;
        else if (f.group == 0 && f.keeper && o.PickGoodSingles) flag = 1;
        int? stars = o.StarsFromScore ? (f.score >= 85 ? 5 : f.score >= 72 ? 4 : f.score >= 58 ? 3 : f.score >= 42 ? 2 : 1) : null;
        return (flag, stars);
    }
}
