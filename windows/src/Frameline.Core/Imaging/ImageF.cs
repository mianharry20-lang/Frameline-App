using System.Runtime.CompilerServices;

namespace Frameline.Imaging;

/// Linear-light RGB image (extended sRGB primaries), 3 floats per pixel, top-left origin.
public sealed class ImageF
{
    public readonly int W, H;
    public readonly float[] P;

    public ImageF(int w, int h) { W = Math.Max(1, w); H = Math.Max(1, h); P = new float[W * H * 3]; }
    public ImageF(int w, int h, float[] p) { W = w; H = h; P = p; }
    public ImageF Clone() => new(W, H, (float[])P.Clone());
    public int Long => Math.Max(W, H);

    public static ImageF Solid(int w, int h, float r, float g, float b)
    {
        var im = new ImageF(w, h);
        for (int i = 0; i < w * h; i++) { im.P[i * 3] = r; im.P[i * 3 + 1] = g; im.P[i * 3 + 2] = b; }
        return im;
    }

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    public static float Luma(float r, float g, float b) => 0.2126f * r + 0.7152f * g + 0.0722f * b;

    /// Runs `body(y)` for every row on all cores.
    public static void Rows(int h, Action<int> body)
    {
        if (h < 64) { for (int y = 0; y < h; y++) body(y); return; }
        Parallel.For(0, h, body);
    }

    /// Bilinear sample with edge clamp.
    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    public void Sample(float x, float y, out float r, out float g, out float b)
    {
        x = Math.Clamp(x - 0.5f, 0, W - 1); y = Math.Clamp(y - 0.5f, 0, H - 1);
        int x0 = (int)x, y0 = (int)y, x1 = Math.Min(x0 + 1, W - 1), y1 = Math.Min(y0 + 1, H - 1);
        float fx = x - x0, fy = y - y0;
        int a = (y0 * W + x0) * 3, bb = (y0 * W + x1) * 3, c = (y1 * W + x0) * 3, d = (y1 * W + x1) * 3;
        float w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy), w01 = (1 - fx) * fy, w11 = fx * fy;
        r = P[a] * w00 + P[bb] * w10 + P[c] * w01 + P[d] * w11;
        g = P[a + 1] * w00 + P[bb + 1] * w10 + P[c + 1] * w01 + P[d + 1] * w11;
        b = P[a + 2] * w00 + P[bb + 2] * w10 + P[c + 2] * w01 + P[d + 2] * w11;
    }

    /// Area-average downscale / bilinear upscale to w×h.
    public ImageF Resize(int w, int h)
    {
        w = Math.Max(1, w); h = Math.Max(1, h);
        if (w == W && h == H) return Clone();
        var o = new ImageF(w, h);
        double sx = (double)W / w, sy = (double)H / h;
        if (sx <= 1 && sy <= 1)
        {
            Rows(h, y =>
            {
                for (int x = 0; x < w; x++)
                {
                    Sample((float)((x + 0.5) * sx), (float)((y + 0.5) * sy), out var r, out var g, out var b);
                    int i = (y * w + x) * 3; o.P[i] = r; o.P[i + 1] = g; o.P[i + 2] = b;
                }
            });
            return o;
        }
        Rows(h, y =>
        {
            int ya = (int)(y * sy), yb = Math.Max(ya + 1, Math.Min(H, (int)Math.Ceiling((y + 1) * sy)));
            for (int x = 0; x < w; x++)
            {
                int xa = (int)(x * sx), xb = Math.Max(xa + 1, Math.Min(W, (int)Math.Ceiling((x + 1) * sx)));
                double r = 0, g = 0, b = 0; int n = 0;
                for (int yy = ya; yy < yb; yy++)
                {
                    int row = yy * W;
                    for (int xx = xa; xx < xb; xx++) { int j = (row + xx) * 3; r += P[j]; g += P[j + 1]; b += P[j + 2]; n++; }
                }
                int i = (y * w + x) * 3; o.P[i] = (float)(r / n); o.P[i + 1] = (float)(g / n); o.P[i + 2] = (float)(b / n);
            }
        });
        return o;
    }

    public ImageF Fit(int longEdge)
    {
        if (Long <= longEdge) return this;
        double k = (double)longEdge / Long;
        return Resize((int)Math.Round(W * k), (int)Math.Round(H * k));
    }

    /// Average linear colour in a rectangle (pixels).
    public (double r, double g, double b) Average(int x0, int y0, int x1, int y1)
    {
        x0 = Math.Clamp(x0, 0, W - 1); x1 = Math.Clamp(x1, x0 + 1, W); y0 = Math.Clamp(y0, 0, H - 1); y1 = Math.Clamp(y1, y0 + 1, H);
        double r = 0, g = 0, b = 0; long n = 0;
        for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) { int i = (y * W + x) * 3; r += P[i]; g += P[i + 1]; b += P[i + 2]; n++; }
        return n == 0 ? (0, 0, 0) : (r / n, g / n, b / n);
    }

    public ImageF Crop(int x, int y, int w, int h)
    {
        var o = new ImageF(w, h);
        Rows(h, yy =>
        {
            int sy = Math.Clamp(y + yy, 0, H - 1);
            for (int xx = 0; xx < w; xx++)
            {
                int sx = Math.Clamp(x + xx, 0, W - 1);
                Array.Copy(P, (sy * W + sx) * 3, o.P, (yy * w + xx) * 3, 3);
            }
        });
        return o;
    }
}

/// One-channel float image (masks, luminance, guides).
public sealed class Plane
{
    public readonly int W, H;
    public readonly float[] P;
    public Plane(int w, int h) { W = w; H = h; P = new float[w * h]; }
    public Plane(int w, int h, float v) : this(w, h) { if (v != 0) Array.Fill(P, v); }
    public Plane Clone() { var p = new Plane(W, H); Array.Copy(P, p.P, P.Length); return p; }

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    public float Sample(float x, float y)
    {
        x = Math.Clamp(x - 0.5f, 0, W - 1); y = Math.Clamp(y - 0.5f, 0, H - 1);
        int x0 = (int)x, y0 = (int)y, x1 = Math.Min(x0 + 1, W - 1), y1 = Math.Min(y0 + 1, H - 1);
        float fx = x - x0, fy = y - y0;
        return P[y0 * W + x0] * (1 - fx) * (1 - fy) + P[y0 * W + x1] * fx * (1 - fy) + P[y1 * W + x0] * (1 - fx) * fy + P[y1 * W + x1] * fx * fy;
    }

    /// Resampled to w×h (bilinear; area average when shrinking a lot).
    public Plane Resize(int w, int h)
    {
        if (w == W && h == H) return Clone();
        var o = new Plane(w, h);
        double sx = (double)W / w, sy = (double)H / h;
        ImageF.Rows(h, y =>
        {
            for (int x = 0; x < w; x++)
            {
                if (sx > 2 || sy > 2)
                {
                    int xa = (int)(x * sx), xb = Math.Max(xa + 1, Math.Min(W, (int)Math.Ceiling((x + 1) * sx)));
                    int ya = (int)(y * sy), yb = Math.Max(ya + 1, Math.Min(H, (int)Math.Ceiling((y + 1) * sy)));
                    double s = 0; int n = 0;
                    for (int yy = ya; yy < yb; yy++) for (int xx = xa; xx < xb; xx++) { s += P[yy * W + xx]; n++; }
                    o.P[y * w + x] = (float)(s / n);
                }
                else o.P[y * w + x] = Sample((float)((x + 0.5) * sx), (float)((y + 0.5) * sy));
            }
        });
        return o;
    }
}

public static class Srgb
{
    static readonly float[] ToLinearTable = BuildToLinear();
    static float[] BuildToLinear() { var t = new float[4096]; for (int i = 0; i < 4096; i++) t[i] = (float)Decode(i / 4095.0); return t; }

    public static double Decode(double v) => v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
    public static double Encode(double v) => v <= 0.0031308 ? v * 12.92 : 1.055 * Math.Pow(v, 1 / 2.4) - 0.055;

    static readonly float[] ToGammaTable = BuildToGamma();
    const int GammaN = 16384;
    static float[] BuildToGamma() { var t = new float[GammaN + 1]; for (int i = 0; i <= GammaN; i++) t[i] = (float)Encode(i / (double)GammaN); return t; }

    /// linear 0…1 → sRGB-encoded 0…1 (clamped), fast table with interpolation.
    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    public static float EncodeF(float v)
    {
        if (v <= 0) return 0;
        if (v >= 1) return 1;
        if (v < 0.0005f) return v * 12.92f;
        float f = v * GammaN; int i = (int)f; float a = f - i;
        return ToGammaTable[i] + (ToGammaTable[Math.Min(i + 1, GammaN)] - ToGammaTable[i]) * a;
    }
    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    public static float DecodeF(float v)
    {
        if (v <= 0) return 0;
        if (v >= 1) return 1;
        float f = v * 4095; int i = (int)f; float a = f - i;
        return ToLinearTable[i] + (ToLinearTable[Math.Min(i + 1, 4095)] - ToLinearTable[i]) * a;
    }
    public static byte ToByte(float linear) => (byte)Math.Clamp((int)(EncodeF(linear) * 255 + 0.5f), 0, 255);
}
