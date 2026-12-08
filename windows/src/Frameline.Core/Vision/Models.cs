using Frameline.Imaging;
using Microsoft.ML.OnnxRuntime;
using Microsoft.ML.OnnxRuntime.Tensors;

namespace Frameline.Vision;

/// An 8-bit sRGB picture (3 bytes per pixel, top-left origin) for the AI models.
public sealed class Rgb8
{
    public readonly int W, H;
    public readonly byte[] P;
    public Rgb8(int w, int h, byte[] p) { W = w; H = h; P = p; }

    public static Rgb8 From(ImageF img)
    {
        var p = new byte[img.W * img.H * 3];
        ImageF.Rows(img.H, y =>
        {
            int o = y * img.W * 3;
            for (int i = 0; i < img.W * 3; i++) p[o + i] = Srgb.ToByte(img.P[o + i]);
        });
        return new Rgb8(img.W, img.H, p);
    }

    /// Bilinear sample at pixel position (x, y) (pixel centres at +0.5), black outside.
    public void Sample(double x, double y, out float r, out float g, out float b)
    {
        x -= 0.5; y -= 0.5;
        int x0 = (int)Math.Floor(x), y0 = (int)Math.Floor(y);
        float fx = (float)(x - x0), fy = (float)(y - y0);
        r = g = b = 0;
        for (int k = 0; k < 4; k++)
        {
            int xx = x0 + (k & 1), yy = y0 + (k >> 1);
            if (xx < 0 || yy < 0 || xx >= W || yy >= H) continue;
            float wgt = ((k & 1) == 1 ? fx : 1 - fx) * ((k >> 1) == 1 ? fy : 1 - fy);
            int i = (yy * W + xx) * 3;
            r += P[i] * wgt; g += P[i + 1] * wgt; b += P[i + 2] * wgt;
        }
    }

    /// Area-average resize to w×h (or bilinear when growing).
    public float[] ResizeChw(int w, int h, Func<int, float, float> norm)
    {
        var t = new float[3 * w * h];
        double sx = (double)W / w, sy = (double)H / h;
        Parallel.For(0, h, y =>
        {
            for (int x = 0; x < w; x++)
            {
                float r, g, b;
                if (sx > 1.5 || sy > 1.5)
                {
                    int xa = (int)(x * sx), xb = Math.Max(xa + 1, Math.Min(W, (int)Math.Ceiling((x + 1) * sx)));
                    int ya = (int)(y * sy), yb = Math.Max(ya + 1, Math.Min(H, (int)Math.Ceiling((y + 1) * sy)));
                    double sr = 0, sg = 0, sb = 0; int n = 0;
                    for (int yy = ya; yy < yb; yy++) for (int xx = xa; xx < xb; xx++) { int i = (yy * W + xx) * 3; sr += P[i]; sg += P[i + 1]; sb += P[i + 2]; n++; }
                    r = (float)(sr / n); g = (float)(sg / n); b = (float)(sb / n);
                }
                else Sample((x + 0.5) * sx, (y + 0.5) * sy, out r, out g, out b);
                int o = y * w + x;
                t[o] = norm(0, r); t[w * h + o] = norm(1, g); t[2 * w * h + o] = norm(2, b);
            }
        });
        return t;
    }
}

/// A face found by YuNet, in pixels of the picture it was found in.
public sealed class Face
{
    public double Score, X, Y, W, H;
    /// 5 points: right eye, left eye (as seen in the picture: left one first), nose, mouth right, mouth left.
    public (double x, double y)[] Kps = new (double, double)[5];
    /// 478 MediaPipe face landmarks in picture pixels (null until measured).
    public (double x, double y)[]? Mesh;
    public double Presence, BlinkL, BlinkR;
    public bool Real => Score >= 0.8 || Presence >= 0.5;
    public bool? EyesClosed => Mesh == null || Presence < 0.5 ? null : (BlinkL + BlinkR) / 2 >= 0.4;
    public double CX => X + W / 2;
    public double CY => Y + H / 2;
}

/// The on-device AI models (all Apache-2.0 or MIT, see THIRD-PARTY-NOTICES), run with ONNX Runtime on the CPU.
public sealed class Models : IDisposable
{
    readonly string dir;
    readonly Dictionary<string, InferenceSession> sessions = new();
    readonly object gate = new();

    public Models(string dir) { this.dir = dir; }

    /// The folder next to the program that holds the models, or null when they are not installed.
    public static string? FindDir()
    {
        foreach (var d in new[] { Path.Combine(AppContext.BaseDirectory, "Models"), Path.Combine(AppContext.BaseDirectory, "models") })
            if (File.Exists(Path.Combine(d, "yunet.onnx"))) return d;
        return null;
    }

    public bool Has(string name) => File.Exists(Path.Combine(dir, name + ".onnx"));

    InferenceSession S(string name)
    {
        lock (gate)
        {
            if (sessions.TryGetValue(name, out var s)) return s;
            var o = new SessionOptions { LogSeverityLevel = OrtLoggingLevel.ORT_LOGGING_LEVEL_ERROR, IntraOpNumThreads = Math.Max(1, Math.Min(4, Environment.ProcessorCount / 2)) };
            s = new InferenceSession(Path.Combine(dir, name + ".onnx"), o);
            sessions[name] = s;
            return s;
        }
    }

    Dictionary<string, float[]> Run(string model, string input, float[] data, int[] shape)
    {
        var s = S(model);
        var t = new DenseTensor<float>(data, shape);
        using var res = s.Run(new[] { NamedOnnxValue.CreateFromTensor(input, t) });
        var d = new Dictionary<string, float[]>();
        foreach (var r in res) d[r.Name] = r.AsTensor<float>().ToArray();
        return d;
    }

    // MARK: faces (YuNet, MIT)

    public List<Face> DetectFaces(Rgb8 img, double minScore = 0.6)
    {
        const int N = 640;
        double k = (double)N / Math.Max(img.W, img.H);
        int rw = Math.Max(1, (int)Math.Round(img.W * k)), rh = Math.Max(1, (int)Math.Round(img.H * k));
        var small = img.ResizeChw(rw, rh, (_, v) => v);
        var x = new float[3 * N * N];   // BGR, 0…255, letterboxed top-left
        for (int c = 0; c < 3; c++)
            for (int y = 0; y < rh; y++)
                Array.Copy(small, (2 - c) * rw * rh + y * rw, x, c * N * N + y * N, rw);
        var o = Run("yunet", "input", x, new[] { 1, 3, N, N });
        var found = new List<Face>();
        foreach (int s in new[] { 8, 16, 32 })
        {
            int cols = N / s;
            var cls = o[$"cls_{s}"]; var obj = o[$"obj_{s}"]; var bb = o[$"bbox_{s}"]; var kp = o[$"kps_{s}"];
            for (int i = 0; i < cls.Length; i++)
            {
                double sc = Math.Sqrt(Math.Clamp(cls[i], 0, 1) * Math.Clamp(obj[i], 0, 1));
                if (sc < minScore) continue;
                int r = i / cols, col = i % cols;
                double cx = (col + bb[i * 4]) * s, cy = (r + bb[i * 4 + 1]) * s, w = Math.Exp(bb[i * 4 + 2]) * s, h = Math.Exp(bb[i * 4 + 3]) * s;
                var f = new Face { Score = sc, X = (cx - w / 2) / k, Y = (cy - h / 2) / k, W = w / k, H = h / k };
                for (int j = 0; j < 5; j++) f.Kps[j] = ((col + kp[i * 10 + 2 * j]) * s / k, (r + kp[i * 10 + 2 * j + 1]) * s / k);
                found.Add(f);
            }
        }
        var keep = new List<Face>();
        foreach (var f in found.OrderByDescending(f => f.Score))
            if (keep.All(q => IoU(f, q) < 0.3)) keep.Add(f);
        return keep;
    }

    static double IoU(Face a, Face b)
    {
        double ix = Math.Max(0, Math.Min(a.X + a.W, b.X + b.W) - Math.Max(a.X, b.X));
        double iy = Math.Max(0, Math.Min(a.Y + a.H, b.Y + b.H) - Math.Max(a.Y, b.Y));
        double i = ix * iy;
        return i / (a.W * a.H + b.W * b.H - i);
    }

    // MARK: landmarks + blinks (MediaPipe Face Landmarker, Apache-2.0)

    static readonly int[] BlendIdx = { 0, 1, 4, 5, 6, 7, 8, 10, 13, 14, 17, 21, 33, 37, 39, 40, 46, 52, 53, 54, 55, 58, 61, 63, 65, 66, 67, 70, 78, 80, 81, 82, 84, 87, 88, 91, 93, 95, 103, 105, 107, 109, 127, 132, 133, 136, 144, 145, 146, 148, 149, 150, 152, 153, 154, 155, 157, 158, 159, 160, 161, 162, 163, 168, 172, 173, 176, 178, 181, 185, 191, 195, 197, 234, 246, 249, 251, 263, 267, 269, 270, 276, 282, 283, 284, 285, 288, 291, 293, 295, 296, 297, 300, 308, 310, 311, 312, 314, 317, 318, 321, 323, 324, 332, 334, 336, 338, 356, 361, 362, 365, 373, 374, 375, 377, 378, 379, 380, 381, 382, 384, 385, 386, 387, 388, 389, 390, 397, 398, 400, 402, 405, 409, 415, 454, 466, 468, 469, 470, 471, 472, 473, 474, 475, 476, 477 };

    /// Measures the face: its 478 landmarks, whether a face is really there, and how closed each eye is.
    public void Measure(Rgb8 img, Face f)
    {
        const int N = 256;
        var (rx, ry) = f.Kps[0]; var (lx, ly) = f.Kps[1];
        double ang = Math.Atan2(ly - ry, lx - rx), ca = Math.Cos(ang), sa = Math.Sin(ang);
        double size = Math.Max(f.W, f.H) * 1.3, sc = size / N, cx = f.CX, cy = f.CY;
        (double, double) ToImg(double u, double v) => (cx + ca * sc * (u - N / 2) - sa * sc * (v - N / 2), cy + sa * sc * (u - N / 2) + ca * sc * (v - N / 2));
        var x = new float[N * N * 3];
        Parallel.For(0, N, v =>
        {
            for (int u = 0; u < N; u++)
            {
                var (px, py) = ToImg(u + 0.5, v + 0.5);
                img.Sample(px, py, out var r, out var g, out var b);
                int i = (v * N + u) * 3;
                x[i] = r / 255f; x[i + 1] = g / 255f; x[i + 2] = b / 255f;
            }
        });
        var o = Run("face_landmarks_detector", "input_12", x, new[] { 1, N, N, 3 });
        var lm = o["Identity"]; var pres = o["Identity_1"][0];
        f.Presence = 1 / (1 + Math.Exp(-pres));
        var pts = new float[BlendIdx.Length * 2];
        for (int j = 0; j < BlendIdx.Length; j++) { pts[j * 2] = lm[BlendIdx[j] * 3]; pts[j * 2 + 1] = lm[BlendIdx[j] * 3 + 1]; }
        var bs = Run("face_blendshapes", "serving_default_input_points:0", pts, new[] { 1, BlendIdx.Length, 2 }).Values.First();
        f.BlinkL = bs[9]; f.BlinkR = bs[10];
        var mesh = new (double, double)[478];
        for (int j = 0; j < 478; j++) mesh[j] = ToImg(lm[j * 3], lm[j * 3 + 1]);
        f.Mesh = mesh;
    }

    /// Faces with landmarks, keeping only real ones (drops flowers, hands and patterns).
    public List<Face> Faces(Rgb8 img)
    {
        var fs = DetectFaces(img);
        foreach (var f in fs) { try { Measure(img, f); } catch { } }
        return fs.Where(f => f.Real).ToList();
    }

    // MARK: face identity (SFace, Apache-2.0)

    static readonly double[,] ArcFace = { { 38.2946, 51.6963 }, { 73.5318, 51.5014 }, { 56.0252, 71.7366 }, { 41.5493, 92.3655 }, { 70.7299, 92.2041 } };

    /// A 128-number identity print of the face (unit length); compare two with a dot product (same person ≳ 0.36).
    public float[] Identity(Rgb8 img, Face f)
    {
        // similarity transform template → picture, least squares
        double mx = 0, my = 0, tx = 0, ty = 0;
        for (int i = 0; i < 5; i++) { mx += ArcFace[i, 0]; my += ArcFace[i, 1]; tx += f.Kps[i].x; ty += f.Kps[i].y; }
        mx /= 5; my /= 5; tx /= 5; ty /= 5;
        double num_a = 0, num_b = 0, den = 0;
        for (int i = 0; i < 5; i++)
        {
            double sx = ArcFace[i, 0] - mx, sy = ArcFace[i, 1] - my, dx = f.Kps[i].x - tx, dy = f.Kps[i].y - ty;
            num_a += sx * dx + sy * dy; num_b += sx * dy - sy * dx; den += sx * sx + sy * sy;
        }
        double a = num_a / den, b = num_b / den;
        const int N = 112;
        var x = new float[3 * N * N];
        for (int v = 0; v < N; v++)
            for (int u = 0; u < N; u++)
            {
                double sx = u + 0.5 - mx, sy = v + 0.5 - my;
                img.Sample(tx + a * sx - b * sy, ty + b * sx + a * sy, out var r, out var g, out var bl);
                int o = v * N + u;
                x[o] = r; x[N * N + o] = g; x[2 * N * N + o] = bl;
            }
        var e = Run("sface", "data", x, new[] { 1, 3, N, N }).Values.First();
        double n = Math.Sqrt(e.Sum(q => (double)q * q));
        return e.Select(q => (float)(q / Math.Max(1e-9, n))).ToArray();
    }

    // MARK: segmentation

    /// Where people are (PP-HumanSeg, Apache-2.0): 0…1 at w×h of the picture.
    public Plane PeopleMask(Rgb8 img)
    {
        const int N = 192;
        var x = img.ResizeChw(N, N, (_, v) => (v / 255f - 0.5f) / 0.5f);
        var o = Run("humanseg", "x", x, new[] { 1, 3, N, N }).Values.First();
        var p = new Plane(N, N);
        Array.Copy(o, N * N, p.P, 0, N * N);   // channel 1 = person
        return Refine(p, img);
    }

    /// The main subject (U²-Net small, Apache-2.0): 0…1 at w×h of the picture.
    public Plane SubjectMask(Rgb8 img)
    {
        const int N = 320;
        float[] mean = { 0.485f, 0.456f, 0.406f }, std = { 0.229f, 0.224f, 0.225f };
        var x = img.ResizeChw(N, N, (c, v) => (v / 255f - mean[c]) / std[c]);
        var res = Run("u2netp", "input.1", x, new[] { 1, 3, N, N });
        var o = res.OrderBy(kv => kv.Key.Length).ThenBy(kv => kv.Key, StringComparer.Ordinal).First().Value;
        float lo = o.Min(), hi = o.Max();
        var p = new Plane(N, N);
        for (int i = 0; i < N * N; i++) p.P[i] = (o[i] - lo) / Math.Max(1e-6f, hi - lo);
        return Refine(p, img);
    }

    /// Grows a low-resolution mask to the picture's size, snapping its edges to the picture (guided filter).
    public static Plane Refine(Plane low, Rgb8 img)
    {
        int w = img.W, h = img.H;
        var m = low.Resize(w, h);
        var g = new float[w * h];
        for (int i = 0; i < w * h; i++) g[i] = (0.299f * img.P[i * 3] + 0.587f * img.P[i * 3 + 1] + 0.114f * img.P[i * 3 + 2]) / 255f;
        int r = Math.Max(2, Math.Max(w, h) / 160);
        const float eps = 4e-3f;
        var mI = Box(g, w, h, r); var mP = Box(m.P, w, h, r);
        var ip = new float[w * h]; var ii = new float[w * h];
        for (int i = 0; i < w * h; i++) { ip[i] = g[i] * m.P[i]; ii[i] = g[i] * g[i]; }
        var mIP = Box(ip, w, h, r); var mII = Box(ii, w, h, r);
        var A = new float[w * h]; var B = new float[w * h];
        for (int i = 0; i < w * h; i++)
        {
            float cov = mIP[i] - mI[i] * mP[i], vr = mII[i] - mI[i] * mI[i];
            A[i] = cov / (vr + eps); B[i] = mP[i] - A[i] * mI[i];
        }
        var mA = Box(A, w, h, r); var mB = Box(B, w, h, r);
        var o = new Plane(w, h);
        for (int i = 0; i < w * h; i++) o.P[i] = Math.Clamp(mA[i] * g[i] + mB[i], 0, 1);
        return o;
    }

    /// Mean over a (2r+1)² box, edges clamped.
    public static float[] Box(float[] s, int w, int h, int r)
    {
        var t = new float[w * h]; var o = new float[w * h];
        Parallel.For(0, h, y =>
        {
            double acc = 0; int row = y * w;
            for (int x = -r; x <= r; x++) acc += s[row + Math.Clamp(x, 0, w - 1)];
            for (int x = 0; x < w; x++)
            {
                t[row + x] = (float)(acc / (2 * r + 1));
                acc += s[row + Math.Min(w - 1, x + r + 1)] - s[row + Math.Max(0, x - r)];
            }
        });
        Parallel.For(0, w, x =>
        {
            double acc = 0;
            for (int y = -r; y <= r; y++) acc += t[Math.Clamp(y, 0, h - 1) * w + x];
            for (int y = 0; y < h; y++)
            {
                o[y * w + x] = (float)(acc / (2 * r + 1));
                acc += t[Math.Min(h - 1, y + r + 1) * w + x] - t[Math.Max(0, y - r) * w + x];
            }
        });
        return o;
    }

    public void Dispose() { lock (gate) { foreach (var s in sessions.Values) s.Dispose(); sessions.Clear(); } }
}
