namespace Frameline.Imaging;

/// CPU building blocks: box / Gaussian blur, unsharp mask, edges, median, noise.
public static class Filters
{
    /// Box blur on interleaved channels (radius in pixels, edge-clamped), done as horizontal then vertical sliding sums.
    public static float[] BoxBlur(float[] src, int w, int h, int ch, int r)
    {
        if (r < 1) return (float[])src.Clone();
        var tmp = new float[src.Length];
        var dst = new float[src.Length];
        float inv = 1f / (2 * r + 1);
        ImageF.Rows(h, y =>
        {
            int row = y * w * ch;
            Span<float> acc = stackalloc float[4];
            for (int c = 0; c < ch; c++)
            {
                float s = 0;
                for (int k = -r; k <= r; k++) s += src[row + Math.Clamp(k, 0, w - 1) * ch + c];
                for (int x = 0; x < w; x++)
                {
                    tmp[row + x * ch + c] = s * inv;
                    int xo = Math.Clamp(x - r, 0, w - 1), xi = Math.Clamp(x + r + 1, 0, w - 1);
                    s += src[row + xi * ch + c] - src[row + xo * ch + c];
                }
            }
        });
        ImageF.Rows(w, x =>
        {
            for (int c = 0; c < ch; c++)
            {
                float s = 0;
                for (int k = -r; k <= r; k++) s += tmp[Math.Clamp(k, 0, h - 1) * w * ch + x * ch + c];
                for (int y = 0; y < h; y++)
                {
                    dst[(y * w + x) * ch + c] = s * inv;
                    int yo = Math.Clamp(y - r, 0, h - 1), yi = Math.Clamp(y + r + 1, 0, h - 1);
                    s += tmp[(yi * w + x) * ch + c] - tmp[(yo * w + x) * ch + c];
                }
            }
        });
        return dst;
    }

    /// Gaussian blur approximated by three box passes (sigma in pixels). Large sigmas run on a smaller copy.
    public static float[] Gaussian(float[] src, int w, int h, int ch, double sigma)
    {
        if (sigma < 0.35) return (float[])src.Clone();
        if (sigma > 24 && w > 32 && h > 32)
        {
            // downsample, blur, upsample: same look, far faster
            int f = (int)Math.Min(8, Math.Floor(sigma / 8));
            int sw = Math.Max(1, w / f), sh = Math.Max(1, h / f);
            var small = ResizePlanar(src, w, h, ch, sw, sh);
            var bl = Gaussian(small, sw, sh, ch, sigma / f);
            return ResizePlanar(bl, sw, sh, ch, w, h);
        }
        var boxes = BoxesForGauss(sigma);
        var a = BoxBlur(src, w, h, ch, boxes[0]);
        a = BoxBlur(a, w, h, ch, boxes[1]);
        return BoxBlur(a, w, h, ch, boxes[2]);
    }

    static int[] BoxesForGauss(double sigma)
    {
        double wIdeal = Math.Sqrt(12 * sigma * sigma / 3 + 1);
        int wl = (int)Math.Floor(wIdeal); if (wl % 2 == 0) wl--;
        int wu = wl + 2;
        double mIdeal = (12 * sigma * sigma - 3 * wl * wl - 12 * wl - 9) / (-4.0 * wl - 4);
        int m = (int)Math.Round(mIdeal);
        var r = new int[3];
        for (int i = 0; i < 3; i++) r[i] = ((i < m ? wl : wu) - 1) / 2;
        return r;
    }

    /// Bilinear resample of an interleaved buffer (area average when shrinking).
    public static float[] ResizePlanar(float[] src, int w, int h, int ch, int nw, int nh)
    {
        var o = new float[nw * nh * ch];
        double sx = (double)w / nw, sy = (double)h / nh;
        ImageF.Rows(nh, y =>
        {
            for (int x = 0; x < nw; x++)
            {
                int oi = (y * nw + x) * ch;
                if (sx > 1.5 || sy > 1.5)
                {
                    int xa = (int)(x * sx), xb = Math.Max(xa + 1, Math.Min(w, (int)Math.Ceiling((x + 1) * sx)));
                    int ya = (int)(y * sy), yb = Math.Max(ya + 1, Math.Min(h, (int)Math.Ceiling((y + 1) * sy)));
                    int n = (xb - xa) * (yb - ya);
                    for (int c = 0; c < ch; c++)
                    {
                        double s = 0;
                        for (int yy = ya; yy < yb; yy++) for (int xx = xa; xx < xb; xx++) s += src[(yy * w + xx) * ch + c];
                        o[oi + c] = (float)(s / n);
                    }
                }
                else
                {
                    float fx = (float)Math.Clamp((x + 0.5) * sx - 0.5, 0, w - 1), fy = (float)Math.Clamp((y + 0.5) * sy - 0.5, 0, h - 1);
                    int x0 = (int)fx, y0 = (int)fy, x1 = Math.Min(x0 + 1, w - 1), y1 = Math.Min(y0 + 1, h - 1);
                    float ax = fx - x0, ay = fy - y0;
                    for (int c = 0; c < ch; c++)
                    {
                        float a = src[(y0 * w + x0) * ch + c], b = src[(y0 * w + x1) * ch + c], cc = src[(y1 * w + x0) * ch + c], d = src[(y1 * w + x1) * ch + c];
                        o[oi + c] = (a * (1 - ax) + b * ax) * (1 - ay) + (cc * (1 - ax) + d * ax) * ay;
                    }
                }
            }
        });
        return o;
    }

    public static ImageF Blur(ImageF img, double sigma) => new(img.W, img.H, Gaussian(img.P, img.W, img.H, 3, sigma));
    public static Plane Blur(Plane p, double sigma) => new Plane(p.W, p.H).Fill(Gaussian(p.P, p.W, p.H, 1, sigma));
    static Plane Fill(this Plane p, float[] v) { Array.Copy(v, p.P, v.Length); return p; }

    /// Unsharp mask: img + (img − blur) × amount (Core Image's CIUnsharpMask radius ≈ sigma).
    public static void Unsharp(ImageF img, double radius, double amount, Plane? mask = null)
    {
        if (amount == 0 || radius <= 0) return;
        var bl = Gaussian(img.P, img.W, img.H, 3, radius);
        var P = img.P; float a = (float)amount;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                float k = mask == null ? a : a * mask.P[y * img.W + x];
                P[i] += (P[i] - bl[i]) * k; P[i + 1] += (P[i + 1] - bl[i + 1]) * k; P[i + 2] += (P[i + 2] - bl[i + 2]) * k;
            }
        });
    }

    /// Skin smoothing: takes out blotches and small blemishes (mid-size detail) but keeps fine texture and
    /// strong edges. Same formula as the Mac app.
    public static void SmoothSkin(ImageF img, double longEdge, double amount)
    {
        if (amount <= 0) return;
        var fine = Gaussian(img.P, img.W, img.H, 3, Math.Max(0.6, longEdge * 0.0012));
        var broad = Gaussian(img.P, img.W, img.H, 3, Math.Max(2, longEdge * 0.007));
        var P = img.P; float k = (float)Math.Min(1, amount / 100);
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                float d = ImageF.Luma(broad[i] - fine[i], broad[i + 1] - fine[i + 1], broad[i + 2] - fine[i + 2]);
                float lum = Math.Max(0.02f, ImageF.Luma(fine[i], fine[i + 1], fine[i + 2]));
                float e = d / lum / 0.25f;
                float w = k / (1 + e * e);          // strong edges (eyes, nostrils, outline) are kept
                P[i] += (broad[i] - fine[i]) * w; P[i + 1] += (broad[i + 1] - fine[i + 1]) * w; P[i + 2] += (broad[i + 2] - fine[i + 2]) * w;
            }
        });
    }

    /// Edge strength 0…1 (Sobel on luminance), softened — used to keep sharpening off flat areas.
    public static Plane Edges(ImageF img, double gain)
    {
        var e = new Plane(img.W, img.H);
        int W = img.W, H = img.H; var P = img.P;
        float L(int x, int y) { x = Math.Clamp(x, 0, W - 1); y = Math.Clamp(y, 0, H - 1); int i = (y * W + x) * 3; return Srgb.EncodeF(ImageF.Luma(P[i], P[i + 1], P[i + 2])); }
        ImageF.Rows(H, y =>
        {
            for (int x = 0; x < W; x++)
            {
                float gx = L(x + 1, y - 1) + 2 * L(x + 1, y) + L(x + 1, y + 1) - L(x - 1, y - 1) - 2 * L(x - 1, y) - L(x - 1, y + 1);
                float gy = L(x - 1, y + 1) + 2 * L(x, y + 1) + L(x + 1, y + 1) - L(x - 1, y - 1) - 2 * L(x, y - 1) - L(x + 1, y - 1);
                e.P[y * W + x] = (float)Math.Clamp(Math.Sqrt(gx * gx + gy * gy) * gain, 0, 1);
            }
        });
        return Blur(e, 1);
    }

    /// 3×3 median per channel.
    public static void Median3(ImageF img)
    {
        var src = (float[])img.P.Clone(); int W = img.W, H = img.H;
        ImageF.Rows(H, y =>
        {
            Span<float> v = stackalloc float[9];
            for (int x = 0; x < W; x++)
                for (int c = 0; c < 3; c++)
                {
                    int n = 0;
                    for (int dy = -1; dy <= 1; dy++) for (int dx = -1; dx <= 1; dx++)
                        v[n++] = src[(Math.Clamp(y + dy, 0, H - 1) * W + Math.Clamp(x + dx, 0, W - 1)) * 3 + c];
                    v.Sort();
                    img.P[(y * W + x) * 3 + c] = v[4];
                }
        });
    }

    /// Edge-preserving smoothing of brightness noise (a light bilateral filter in perceptual space).
    public static void NoiseReduce(ImageF img, double level, double sharpness)
    {
        if (level <= 0) return;
        int W = img.W, H = img.H; var src = (float[])img.P.Clone();
        float sigR = (float)(level * 4 * (1.2 - sharpness * 0.6)); // tolerance in perceptual units
        float inv = 1f / (2 * sigR * sigR + 1e-6f);
        ImageF.Rows(H, y =>
        {
            for (int x = 0; x < W; x++)
            {
                int ci = (y * W + x) * 3;
                float l0 = Srgb.EncodeF(ImageF.Luma(src[ci], src[ci + 1], src[ci + 2]));
                float sr = 0, sg = 0, sb = 0, sw = 0;
                for (int dy = -2; dy <= 2; dy++)
                {
                    int yy = Math.Clamp(y + dy, 0, H - 1);
                    for (int dx = -2; dx <= 2; dx++)
                    {
                        int j = (yy * W + Math.Clamp(x + dx, 0, W - 1)) * 3;
                        float d = Srgb.EncodeF(ImageF.Luma(src[j], src[j + 1], src[j + 2])) - l0;
                        float wsp = (dx * dx + dy * dy) <= 2 ? 1f : 0.6f;
                        float w = wsp * MathF.Exp(-d * d * inv);
                        sr += src[j] * w; sg += src[j + 1] * w; sb += src[j + 2] * w; sw += w;
                    }
                }
                img.P[ci] = sr / sw; img.P[ci + 1] = sg / sw; img.P[ci + 2] = sb / sw;
            }
        });
    }

    /// Deterministic hash noise in −0.5…0.5.
    public static float Hash(int x, int y, int seed)
    {
        unchecked
        {
            uint h = (uint)(x * 374761393 + y * 668265263 + seed * 2246822519);
            h = (h ^ (h >> 13)) * 1274126177u;
            h ^= h >> 16;
            return (h & 0xFFFFFF) / (float)0xFFFFFF - 0.5f;
        }
    }
}
