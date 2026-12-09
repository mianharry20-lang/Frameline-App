using System.Collections.Concurrent;
using Frameline.Imaging;
using Frameline.Model;

namespace Frameline.Engine;

/// CPU develop engine (a port of the Mac app's Core Image engine). Works in linear light with
/// sRGB primaries, top-left origin. Originals are only read.
public sealed partial class Engine
{
    public static readonly Engine Shared = new();

    readonly ConcurrentDictionary<string, ColorLut> cubes = new();
    readonly ConcurrentDictionary<string, Plane> brushCache = new();
    readonly ConcurrentDictionary<string, Plane> aiCache = new();

    /// Loads a grayscale mask file (set by the codec layer).
    public Func<string, Plane?>? LoadMaskFile;
    /// Finds faces: normalised rectangles with a top-left origin, largest first (set by the AI layer).
    public Func<ImageF, List<RectD>>? FaceDetector;

    public sealed class Options
    {
        public bool Before;
        public bool CropMode;
        public string? ShowMask;
        public double FullScale = 1;   // this image's long edge ÷ the original's long edge
        public string? MaskDir;
    }

    // MARK: - Pipeline

    /// Everything before geometry (in source space). Returns a new image.
    public ImageF Developed(ImageF src, DevelopSettings s0, Options o)
    {
        var s = o.Before ? s0.BeforeVersion : s0.Effective;
        int W = src.W, H = src.H; double L = Math.Max(W, H);
        var img = src.Clone();
        GamutCompress(img);

        foreach (var sp in s.spots) ApplySpot(img, sp);
        if (s.denoise > 0) Denoise(img, s.denoise / 100, o.FullScale);
        if (s.temp != 0 || s.tint != 0) WhiteBalance(img, s.temp, s.tint);
        if (s.dehaze != 0) Dehaze(img, s.dehaze);
        if (s.exposure != 0) Exposure(img, s.exposure);
        if (s.highlights < 0 || s.shadows != 0) ShadowsHighlights(img, s.shadows / 100, Math.Min(0, s.highlights) / 100, 0.03);
        if (s.dynamicRange > 0)
        {
            double k = s.dynamicRange / 100;
            ShadowsHighlights(img, 0.7 * k, -0.75 * k, 0.06);
            Filters.Unsharp(img, L * 0.01, 0.25 * k);
        }
        if (s.clarity != 0) Filters.Unsharp(img, L * 0.012, s.clarity / 100 * 0.7);
        if (s.texture != 0) Filters.Unsharp(img, Math.Max(1, L * 0.0013), s.texture / 100 * 1.4);
        if (s.nrLuminance > 0) Filters.NoiseReduce(img, s.nrLuminance / 100 * 0.05, 0.4);
        Cube(s).Apply(img);

        // local adjustments
        var baseImg = img.Clone();
        foreach (var m in s.masks)
        {
            if (m.hidden || m.adj.IsZero) continue;
            var mk = Mask(m, baseImg, o.MaskDir);
            if (mk == null) continue;
            var adj = LocalAdjusted(img, m.adj, L);
            Blend(img, adj, mk);
        }
        if (o.ShowMask != null)
        {
            var m = s0.masks.FirstOrDefault(q => q.id == o.ShowMask);
            var mk = m == null ? null : Mask(m, baseImg, o.MaskDir);
            if (mk != null)
            {
                var P = img.P;
                ImageF.Rows(H, y =>
                {
                    for (int x = 0; x < W; x++)
                    {
                        float a = 0.55f * mk.P[y * W + x]; int i = (y * W + x) * 3;
                        P[i] = P[i] * (1 - a) + 1f * a; P[i + 1] = P[i + 1] * (1 - a) + 0.15f * a; P[i + 2] = P[i + 2] * (1 - a) + 0.2f * a;
                    }
                });
            }
        }

        // sharpening (radius in original-resolution pixels)
        if (s.sharpenAmount > 0)
        {
            double r = Math.Max(0.3, s.sharpenRadius * o.FullScale);
            double amt = s.sharpenAmount / 100 * (0.9 + s.sharpenDetail / 100 * 0.8);
            Plane? edges = null;
            if (s.sharpenMasking > 0)
            {
                var e = Filters.Edges(img, (2 + (100 - s.sharpenMasking) / 100 * 10) * 0.5);
                float c = (float)(1 + s.sharpenMasking / 25);
                for (int i = 0; i < e.P.Length; i++) e.P[i] = Math.Clamp((e.P[i] - 0.5f) * c + 0.5f, 0, 1);
                edges = e;
            }
            Filters.Unsharp(img, r, amt, edges);
        }
        // lens profile, then the manual lens sliders
        var lp = LensDB.Find(s.lensID);
        if (lp != null) img = LensDB.Apply(img, lp, s.lensFocal, s.lensDistortionAmount / 100, s.lensVignettingAmount / 100);
        if (s.lensVignetting != 0) Vignette(img, Math.Sqrt((double)W * W + (double)H * H) / 2 * 0.95, -s.lensVignetting / 100 * 0.8, 0.6);
        if (s.lensDistortion != 0) img = Bump(img, Math.Sqrt((double)W * W + (double)H * H) / 2 * 1.05, -s.lensDistortion / 100 * 0.35);
        if (s.caRemoval != 0) img = Chromatic(img, s.caRemoval);
        return img;
    }

    /// Full render: developed + geometry + post-crop effects.
    public ImageF Output(ImageF src, DevelopSettings s0, Options o)
    {
        var s = o.Before ? s0.BeforeVersion : s0.Effective;
        var img = Developed(src, s0, o);
        var g = new Geometry(s0, src.W, src.H, o.CropMode);
        img = g.Render(img);
        if (o.CropMode) return img;
        if (s.vignetteAmount != 0)
        {
            double r = Math.Sqrt((double)img.W * img.W + (double)img.H * img.H) / 2 * (0.35 + 0.85 * s.vignetteMidpoint / 100);
            Vignette(img, r, -s.vignetteAmount / 100, 0.15 + s.vignetteFeather / 100 * 0.85);
        }
        if (s.glowAmount > 0) Glow(img, s);
        if (s.starAmount > 0) Starburst(img, s);
        if (s.grainAmount > 0) Grain(img, s, o.FullScale);
        return img;
    }

    // MARK: - building blocks

    /// Soft gamut mapping: colours outside sRGB (negative channels) move toward grey at the same brightness.
    public static void GamutCompress(ImageF img)
    {
        var P = img.P; const float knee = 0.75f;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                float r = P[i], g = P[i + 1], b = P[i + 2];
                float l = ImageF.Luma(r, g, b);
                if (l <= 0) { P[i] = P[i + 1] = P[i + 2] = 0; continue; }
                float m = Math.Min(r, Math.Min(g, b));
                float rr = (l - m) / l;
                if (rr > knee)
                {
                    float nr = knee + (1 - knee) * (1 - MathF.Exp(-(rr - knee) / (1 - knee)));
                    float k = nr / rr;
                    P[i] = l + (r - l) * k; P[i + 1] = l + (g - l) * k; P[i + 2] = l + (b - l) * k;
                }
            }
        });
    }

    public static void Exposure(ImageF img, double ev)
    {
        float k = (float)Math.Pow(2, ev); var P = img.P;
        for (int i = 0; i < P.Length; i++) P[i] *= k;
    }

    public static void Matrix(ImageF img, float r, float g, float b, float bias = 0)
    {
        var P = img.P;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3) { P[i] = P[i] * r + bias; P[i + 1] = P[i + 1] * g + bias; P[i + 2] = P[i + 2] * b + bias; }
        });
    }

    /// Saturation about luma (like CIColorControls' saturation, in linear light).
    public static void Saturate(ImageF img, double sat)
    {
        if (sat == 1) return;
        var P = img.P; float k = (float)sat;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                float l = ImageF.Luma(P[i], P[i + 1], P[i + 2]);
                P[i] = l + (P[i] - l) * k; P[i + 1] = l + (P[i + 1] - l) * k; P[i + 2] = l + (P[i + 2] - l) * k;
            }
        });
    }

    public static void WhiteBalance(ImageF img, double temp, double tint)
    {
        double r = Math.Exp(0.30 * temp / 100), g = Math.Exp(-0.25 * tint / 100), b = Math.Exp(-0.30 * temp / 100);
        double n = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        Matrix(img, (float)(r / n), (float)(g / n), (float)(b / n));
    }

    public static void Dehaze(ImageF img, double d)
    {
        double k = Math.Abs(d) / 100 * 0.35, A = 0.85;
        if (d > 0)
        {
            // the haze is taken out in proportion to brightness: dark colours get deeper, never crushed or electric
            float kf = (float)k, ka = (float)(k * A); var P = img.P;
            ImageF.Rows(img.H, y =>
            {
                int i = y * img.W * 3;
                for (int x = 0; x < img.W; x++, i += 3)
                {
                    float l = Math.Max(0, ImageF.Luma(P[i], P[i + 1], P[i + 2]));
                    if (l <= 0) { P[i] = P[i + 1] = P[i + 2] = 0; continue; }
                    float g = (l - ka * l / (l + 2 * ka)) / (1 - kf) / l;
                    P[i] *= g; P[i + 1] *= g; P[i + 2] *= g;
                }
            });
            Saturate(img, 1 + d / 100 * 0.45);
        }
        else
        {
            double sc = 1 - k, bias = k * A * 0.6;
            Matrix(img, (float)sc, (float)sc, (float)sc, (float)bias);
            Saturate(img, 1 + d / 100 * 0.3);
        }
    }

    /// Shadows / Highlights / Dynamic Range with an edge-aware guided filter (no halos).
    /// shadows / highlights in −1…1, radius as a share of the long edge.
    public static void ShadowsHighlights(ImageF img, double shadows, double highlights, double radius)
    {
        if (shadows == 0 && highlights >= 0) return;
        int L = img.Long;
        if (L <= 8) return;
        double sc = Math.Min(1, 768.0 / L);
        var small = sc < 1 ? img.Resize(Math.Max(1, (int)Math.Round(img.W * sc)), Math.Max(1, (int)Math.Round(img.H * sc))) : img;
        int sw = small.W, sh = small.H;
        // p and p² of perceptual luma
        var pair = new float[sw * sh * 2];
        for (int i = 0, j = 0; i < sw * sh; i++, j += 3)
        {
            float y = Math.Max(0, ImageF.Luma(small.P[j], small.P[j + 1], small.P[j + 2]));
            float p = MathF.Pow(y, 1 / 2.2f);
            pair[i * 2] = p; pair[i * 2 + 1] = p * p;
        }
        int r = (int)Math.Round(Math.Max(2, Math.Max(sw, sh) * radius));
        var m = Filters.BoxBlur(pair, sw, sh, 2, r);
        var coef = new float[sw * sh * 2];
        const float eps = 0.012f;
        for (int i = 0; i < sw * sh; i++)
        {
            float mr = m[i * 2], v = Math.Max(m[i * 2 + 1] - mr * mr, 0), a = v / (v + eps);
            coef[i * 2] = a; coef[i * 2 + 1] = mr - a * mr;
        }
        var ab = Filters.BoxBlur(coef, sw, sh, 2, r);
        if (sw != img.W || sh != img.H) ab = Filters.ResizePlanar(ab, sw, sh, 2, img.W, img.H);
        float shF = (float)shadows, hiF = (float)highlights;
        var P = img.P;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3, k2 = y * img.W * 2;
            for (int x = 0; x < img.W; x++, i += 3, k2 += 2)
            {
                float lum = Math.Max(0, ImageF.Luma(P[i], P[i + 1], P[i + 2]));
                float p = MathF.Pow(lum, 1 / 2.2f);
                float b = Math.Clamp(ab[k2] * p + ab[k2 + 1], 0, 1);
                float nb = b, ws = (1 - b) * (1 - b);
                if (shF > 0) nb += ws * ((1 - MathF.Pow(1 - b, 1 + shF * 1.3f)) - b);
                else if (shF < 0) nb -= ws * (b - MathF.Pow(b, 1 - shF * 0.9f));
                if (hiF < 0) nb -= b * b * (b - MathF.Pow(b, 1 - hiF * 1.3f));
                float np = Math.Max(p + (nb - b), 0);
                float ny = MathF.Pow(np, 2.2f);
                if (lum < 1e-6f) { P[i] = P[i + 1] = P[i + 2] = ny; continue; }
                float kk = ny / lum, cs = kk > 1 ? MathF.Pow(kk, 0.45f) : kk;
                P[i] = ny + (P[i] - lum) * cs; P[i + 1] = ny + (P[i + 1] - lum) * cs; P[i + 2] = ny + (P[i + 2] - lum) * cs;
            }
        });
    }

    /// Colour noise from a blurred copy, brightness noise by edge-aware smoothing.
    public static void Denoise(ImageF img, double k, double pixel)
    {
        if (k <= 0) return;
        var blur = Filters.Gaussian(img.P, img.W, img.H, 3, Math.Max(0.6, (1.5 + 3.5 * k) * pixel));
        float mix = (float)Math.Min(1, 0.4 + k); var P = img.P;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                float d = ImageF.Luma(P[i], P[i + 1], P[i + 2]) - ImageF.Luma(blur[i], blur[i + 1], blur[i + 2]);
                for (int c = 0; c < 3; c++) P[i + c] += (blur[i + c] + d - P[i + c]) * mix;
            }
        });
        Filters.NoiseReduce(img, 0.01 + 0.06 * k, 0.9 - 0.4 * k);
        if (k > 0.5 && pixel > 0.6) Filters.Median3(img);
    }

    ImageF LocalAdjusted(ImageF baseImg, LocalAdjust a, double L)
    {
        var img = baseImg.Clone();
        if (a.temp != 0 || a.tint != 0) WhiteBalance(img, a.temp, a.tint);
        if (a.dehaze != 0) Dehaze(img, a.dehaze);
        if (a.exposure != 0) Exposure(img, a.exposure);
        if (a.highlights < 0 || a.shadows != 0) ShadowsHighlights(img, a.shadows / 100, Math.Min(0, a.highlights) / 100, 0.03);
        if (a.smooth > 0) Filters.SmoothSkin(img, L, a.smooth);
        if (a.clarity != 0) Filters.Unsharp(img, L * 0.012, a.clarity / 100 * 0.7);
        if (a.contrast != 0 || a.whites != 0 || a.blacks != 0 || a.saturation != 0 || a.highlights > 0)
        {
            string key = $"local|{a.contrast}|{a.whites}|{a.blacks}|{a.saturation}|{Math.Max(0, a.highlights)}";
            cubes.GetOrAdd(key, _ => ColorLut.Local(a)).Apply(img);
        }
        if (a.sharpness != 0) Filters.Unsharp(img, Math.Max(1, L * 0.0008), a.sharpness / 100 * 1.5);
        return img;
    }

    static void Blend(ImageF dst, ImageF top, Plane m)
    {
        var P = dst.P; var T = top.P;
        ImageF.Rows(dst.H, y =>
        {
            int i = y * dst.W * 3;
            for (int x = 0; x < dst.W; x++, i += 3)
            {
                float a = m.P[y * dst.W + x];
                if (a <= 0) continue;
                P[i] += (T[i] - P[i]) * a; P[i + 1] += (T[i + 1] - P[i + 1]) * a; P[i + 2] += (T[i + 2] - P[i + 2]) * a;
            }
        });
    }

    /// The global colour/tone table for these settings (only colour/tone fields matter).
    public ColorLut Cube(DevelopSettings s)
    {
        var k = new DevelopSettings
        {
            bw = s.bw, contrast = s.contrast, highlights = Math.Max(0, s.highlights), whites = s.whites, blacks = s.blacks,
            vibrance = s.vibrance, saturation = s.saturation,
            curveRGB = s.curveRGB, curveR = s.curveR, curveG = s.curveG, curveB = s.curveB,
            pcHighlights = s.pcHighlights, pcLights = s.pcLights, pcDarks = s.pcDarks, pcShadows = s.pcShadows,
            hsl = s.hsl, grading = s.grading, calibration = s.calibration,
        };
        var key = SettingsJson.Key(k);
        if (cubes.TryGetValue(key, out var c)) return c;
        if (cubes.Count > 48) cubes.Clear();
        return cubes[key] = ColorLut.Build(k);
    }

    // MARK: masks

    /// Mask weights (0…1) for a W×H image; `baseImg` is the developed image the range refinement reads.
    public Plane? Mask(Mask m, ImageF baseImg, string? dir)
    {
        int W = baseImg.W, H = baseImg.H;
        Plane? shape = null;
        switch (m.kind)
        {
            case MaskKind.Radial:
            {
                double fe = Math.Min(0.98, m.feather / 100), r0 = 1 - fe;
                double rx = Math.Max(1, m.rx * W), ry = Math.Max(1, m.ry * W), a = m.angle * Math.PI / 180, ca = Math.Cos(a), sa = Math.Sin(a);
                double cx = m.cx * W, cy = m.cy * H;
                var p = new Plane(W, H);
                ImageF.Rows(H, y =>
                {
                    for (int x = 0; x < W; x++)
                    {
                        // bottom-left maths, as on the Mac: dy points up
                        double dx = x + 0.5 - cx, dy = cy - (y + 0.5);
                        double u = (ca * dx + sa * dy) / rx, v = (-sa * dx + ca * dy) / ry;
                        double d = Math.Sqrt(u * u + v * v);
                        p.P[y * W + x] = (float)(1 - Math.Clamp((d - r0) / Math.Max(1e-6, 1 - r0), 0, 1));
                    }
                });
                shape = p;
                break;
            }
            case MaskKind.Linear:
            {
                double x0 = m.x0 * W, y0 = m.y0 * H, dx = m.x1 * W - x0, dy = m.y1 * H - y0, len2 = Math.Max(1e-6, dx * dx + dy * dy);
                var p = new Plane(W, H);
                ImageF.Rows(H, y =>
                {
                    for (int x = 0; x < W; x++)
                    {
                        double t = ((x + 0.5 - x0) * dx + (y + 0.5 - y0) * dy) / len2;
                        p.P[y * W + x] = (float)(1 - Math.Clamp(t, 0, 1));
                    }
                });
                shape = p;
                break;
            }
            case MaskKind.Brush:
                shape = BrushMask(m.dabs, W, H);
                if (shape != null && m.feather > 0) shape = Filters.Blur(shape, m.feather / 100 * Math.Max(W, H) * 0.006);
                break;
            case MaskKind.Subject:
            case MaskKind.People:
            case MaskKind.Sky:
            {
                if (m.aiFile == null || dir == null || !IsSafeFileName(m.aiFile)) return null;
                var path = Path.Combine(dir, m.aiFile);
                var src = aiCache.TryGetValue(path, out var c) ? c : null;
                if (src == null)
                {
                    src = LoadMaskFile?.Invoke(path);
                    if (src == null) return null;
                    aiCache[path] = src;
                }
                shape = src.Resize(W, H);
                if (m.feather > 0) shape = Filters.Blur(shape, m.feather / 100 * Math.Max(W, H) * 0.004);
                break;
            }
            default:
                shape = new Plane(W, H, 1);
                break;
        }
        if (shape == null) return null;
        var rr = m.range;
        int mode = m.kind == MaskKind.Luminance ? 1 : m.kind == MaskKind.Color ? 2 : rr.mode;
        if (mode != 0)
        {
            var q = new RangeRefine { mode = mode, lo = rr.lo, hi = rr.hi, smooth = rr.smooth, hue = rr.hue, hueRange = rr.hueRange, satMin = rr.satMin };
            string key = $"range|{mode}|{q.lo}|{q.hi}|{q.smooth}|{q.hue}|{q.hueRange}|{q.satMin}";
            var lut = cubes.GetOrAdd(key, _ => ColorLut.Range(q));
            var rm = new Plane(W, H); var B = baseImg.P;
            ImageF.Rows(H, y =>
            {
                int i = y * W * 3;
                for (int x = 0; x < W; x++, i += 3)
                {
                    lut.Map(Srgb.EncodeF(B[i]), Srgb.EncodeF(B[i + 1]), Srgb.EncodeF(B[i + 2]), out var w, out _, out _);
                    rm.P[y * W + x] = w;
                }
            });
            rm = Filters.Blur(rm, 1.5);
            for (int i = 0; i < shape.P.Length; i++) shape.P[i] *= rm.P[i];
        }
        if (m.invert) for (int i = 0; i < shape.P.Length; i++) shape.P[i] = 1 - shape.P[i];
        return shape;
    }

    public static bool IsSafeFileName(string f) => f.Length > 0 && f.Length < 200 && !f.Contains('/') && !f.Contains('\\') && !f.Contains("..") && !f.Contains(':');

    public void ForgetAIMask(string path) => aiCache.TryRemove(path, out _);

    Plane? BrushMask(List<BrushDab> dabs, int W, int H)
    {
        string key = $"{W}x{H}|" + string.Join(";", dabs.Select(d => $"{d.x:R},{d.y:R},{d.r:R},{d.flow:R},{d.erase}"));
        if (brushCache.TryGetValue(key, out var c)) return c;
        int mw = W >= H ? 1024 : Math.Max(16, (int)(1024.0 * W / H)), mh = W >= H ? Math.Max(16, (int)(1024.0 * H / W)) : 1024;
        var p = new Plane(mw, mh);
        foreach (var d in dabs)
        {
            double cx = d.x * mw, cy = d.y * mh, r = Math.Max(1, d.r * mw);
            int x0 = Math.Max(0, (int)(cx - r)), x1 = Math.Min(mw - 1, (int)(cx + r) + 1), y0 = Math.Max(0, (int)(cy - r)), y1 = Math.Min(mh - 1, (int)(cy + r) + 1);
            for (int y = y0; y <= y1; y++)
                for (int x = x0; x <= x1; x++)
                {
                    double t = Math.Sqrt((x + 0.5 - cx) * (x + 0.5 - cx) + (y + 0.5 - cy) * (y + 0.5 - cy)) / r;
                    if (t >= 1) continue;
                    int i = y * mw + x;
                    if (d.erase) p.P[i] *= (float)((1 - d.flow) + d.flow * t);
                    else p.P[i] = Math.Max(p.P[i], (float)(d.flow * (1 - t)));
                }
        }
        var outP = p.Resize(W, H);
        if (brushCache.Count > 16) brushCache.Clear();
        brushCache[key] = outP;
        return outP;
    }

    // MARK: healing
    static void ApplySpot(ImageF img, Spot sp)
    {
        int W = img.W, H = img.H;
        double dx = sp.x * W, dy = sp.y * H, sx = sp.sx * W, sy = sp.sy * H, r = Math.Max(2, sp.r * W);
        float kr = 1, kg = 1, kb = 1;
        if (sp.heal)
        {
            var a = img.Average((int)(dx - r * 1.4), (int)(dy - r * 1.4), (int)(dx + r * 1.4), (int)(dy + r * 1.4));
            var b = img.Average((int)(sx - r * 1.4), (int)(sy - r * 1.4), (int)(sx + r * 1.4), (int)(sy + r * 1.4));
            static float Ratio(double x, double y) => (float)Math.Clamp((x + 0.002) / (y + 0.002), 0.5, 2);
            kr = Ratio(a.r, b.r); kg = Ratio(a.g, b.g); kb = Ratio(a.b, b.b);
        }
        double fe = Math.Min(0.95, sp.feather / 100), r0 = r * (1 - fe);
        var src = img.Clone();
        int x0 = Math.Max(0, (int)(dx - r)), x1 = Math.Min(W - 1, (int)(dx + r) + 1), y0 = Math.Max(0, (int)(dy - r)), y1 = Math.Min(H - 1, (int)(dy + r) + 1);
        for (int y = y0; y <= y1; y++)
            for (int x = x0; x <= x1; x++)
            {
                double d = Math.Sqrt((x + 0.5 - dx) * (x + 0.5 - dx) + (y + 0.5 - dy) * (y + 0.5 - dy));
                float w = (float)(1 - Math.Clamp((d - r0) / Math.Max(1e-6, r - r0), 0, 1));
                if (w <= 0) continue;
                src.Sample((float)(x + 0.5 - dx + sx), (float)(y + 0.5 - dy + sy), out var pr, out var pg, out var pb);
                int i = (y * W + x) * 3;
                img.P[i] += (pr * kr - img.P[i]) * w; img.P[i + 1] += (pg * kg - img.P[i + 1]) * w; img.P[i + 2] += (pb * kb - img.P[i + 2]) * w;
            }
    }

    // MARK: lens & effects

    /// Darkens (intensity > 0) or brightens (< 0) outside `radius` with a soft edge.
    public static void Vignette(ImageF img, double radius, double intensity, double falloff)
    {
        if (intensity == 0) return;
        double cx = img.W / 2.0, cy = img.H / 2.0, f = Math.Max(0.02, falloff);
        var P = img.P;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                double d = Math.Sqrt((x + 0.5 - cx) * (x + 0.5 - cx) + (y + 0.5 - cy) * (y + 0.5 - cy)) / radius;
                double t = ColorLut.Smoothstep(1 - f, 1 + f * 0.5, d);
                if (t <= 0) continue;
                double pf = intensity > 0 ? Math.Max(0, 1 - intensity * 0.85 * t) : 1 - intensity * 0.6 * t;
                float k = (float)Math.Pow(pf, 2.2);
                P[i] *= k; P[i + 1] *= k; P[i + 2] *= k;
            }
        });
    }

    static ImageF Bump(ImageF img, double radius, double scale)
    {
        var o = new ImageF(img.W, img.H);
        double cx = img.W / 2.0, cy = img.H / 2.0;
        ImageF.Rows(img.H, y =>
        {
            for (int x = 0; x < img.W; x++)
            {
                double dx = x + 0.5 - cx, dy = y + 0.5 - cy, d = Math.Sqrt(dx * dx + dy * dy);
                double k = 1;
                if (d < radius) { double pc = 1 - (radius - d) / radius * scale; k = pc * pc; }
                img.Sample((float)(cx + dx * k), (float)(cy + dy * k), out var r, out var g, out var b);
                int i = (y * img.W + x) * 3; o.P[i] = r; o.P[i + 1] = g; o.P[i + 2] = b;
            }
        });
        return o;
    }

    static ImageF Chromatic(ImageF img, double amount)
    {
        double k = amount / 100 * 0.0025, cx = img.W / 2.0, cy = img.H / 2.0;
        var o = img.Clone();
        ImageF.Rows(img.H, y =>
        {
            for (int x = 0; x < img.W; x++)
            {
                double dx = x + 0.5 - cx, dy = y + 0.5 - cy;
                int i = (y * img.W + x) * 3;
                img.Sample((float)(cx + dx / (1 - k)), (float)(cy + dy / (1 - k)), out var r, out _, out _);
                img.Sample((float)(cx + dx / (1 + k)), (float)(cy + dy / (1 + k)), out _, out _, out var b);
                o.P[i] = r; o.P[i + 2] = b;
            }
        });
        return o;
    }

    /// Bright parts above a threshold rescaled to 0…1, on a ≈900 px copy.
    static ImageF BrightParts(ImageF img, double t, double power, out double scale)
    {
        scale = Math.Min(1, 900.0 / img.Long);
        var small = scale < 1 ? img.Resize(Math.Max(1, (int)(img.W * scale)), Math.Max(1, (int)(img.H * scale))) : img.Clone();
        float k = (float)(1 / Math.Max(0.02, 1 - t)), tt = (float)t;
        var P = small.P;
        for (int i = 0; i < P.Length; i++)
        {
            float v = Math.Clamp((P[i] - tt) * k, 0, 1);
            P[i] = power != 1 ? MathF.Pow(v, (float)power) : v;
        }
        return small;
    }

    static void Screen(ImageF img, ImageF layer, float kr, float kg, float kb, bool clamp)
    {
        var big = layer.W == img.W && layer.H == img.H ? layer : layer.Resize(img.W, img.H);
        var P = img.P; var Q = big.P;
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                float a = Q[i] * kr, b = Q[i + 1] * kg, c = Q[i + 2] * kb;
                if (clamp) { a = Math.Clamp(a, 0, 1); b = Math.Clamp(b, 0, 1); c = Math.Clamp(c, 0, 1); }
                P[i] = P[i] + a - P[i] * a; P[i + 1] = P[i + 1] + b - P[i + 1] * b; P[i + 2] = P[i + 2] + c - P[i + 2] * c;
            }
        });
    }

    static void Glow(ImageF img, DevelopSettings s)
    {
        double t = 0.35 + s.glowThreshold / 100 * 0.6, radius = 0.006 + s.glowSize / 100 * 0.06;
        var bloom = BrightParts(img, t, 1, out _);
        bloom = Filters.Blur(bloom, bloom.Long * radius);
        double a = s.glowAmount / 100 * 1.4, w = s.glowWarmth / 100 * 0.3;
        Screen(img, bloom, (float)(a * (1 + w)), (float)a, (float)(a * (1 - w)), false);
    }

    static void Starburst(ImageF img, DevelopSettings s)
    {
        double t = 0.6 + s.starThreshold / 100 * 0.38;
        int points = Math.Max(2, (int)Math.Round(s.starPoints)), lines = Math.Max(1, points / 2);
        var src = BrightParts(img, t, 1.6, out _);
        double len = src.Long * (0.015 + s.starLength / 100 * 0.16);
        var sum = new ImageF(src.W, src.H);
        int n = (int)Math.Clamp(len, 4, 48);
        for (int l = 0; l < lines; l++)
        {
            double ang = (s.starAngle + l * 180.0 / lines) * Math.PI / 180;
            float ux = (float)Math.Cos(ang), uy = (float)-Math.Sin(ang);
            ImageF.Rows(src.H, y =>
            {
                for (int x = 0; x < src.W; x++)
                {
                    float r = 0, g = 0, b = 0;
                    for (int k = -n; k <= n; k++)
                    {
                        float d = (float)(len * k / n);
                        src.Sample(x + 0.5f + ux * d, y + 0.5f + uy * d, out var pr, out var pg, out var pb);
                        r += pr; g += pg; b += pb;
                    }
                    int i = (y * src.W + x) * 3; float inv = 1f / (2 * n + 1);
                    sum.P[i] += r * inv; sum.P[i + 1] += g * inv; sum.P[i + 2] += b * inv;
                }
            });
        }
        float gain = (float)(s.starAmount / 100 * (2 + s.starLength / 100 * 10));
        Screen(img, sum, gain, gain, gain, true);
    }

    static void Grain(ImageF img, DevelopSettings s, double fullScale)
    {
        double size = Math.Max(0.5, (1 + s.grainSize / 100 * 3) * fullScale);
        double amt = s.grainAmount / 100 * 0.16, rough = s.grainRoughness / 100;
        float a1 = (float)(amt * (1 - rough * 0.5)), a2 = (float)(amt * rough * 0.6);
        var P = img.P;
        float Noise(double fx, double fy, int seed)
        {
            int x0 = (int)Math.Floor(fx), y0 = (int)Math.Floor(fy); float ax = (float)(fx - x0), ay = (float)(fy - y0);
            float n00 = Filters.Hash(x0, y0, seed), n10 = Filters.Hash(x0 + 1, y0, seed), n01 = Filters.Hash(x0, y0 + 1, seed), n11 = Filters.Hash(x0 + 1, y0 + 1, seed);
            return (n00 * (1 - ax) + n10 * ax) * (1 - ay) + (n01 * (1 - ax) + n11 * ax) * ay;
        }
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3;
            for (int x = 0; x < img.W; x++, i += 3)
            {
                float g = a1 * Noise(x / size, y / size, 7);
                if (rough > 0) g += a2 * Noise(x / (size * 0.5), y / (size * 0.5), 13);
                P[i] += g; P[i + 1] += g; P[i + 2] += g;
            }
        });
    }

    // MARK: - Analysis

    public sealed class Histogram
    {
        public float[] R = new float[256], G = new float[256], B = new float[256], L = new float[256];
        public float ClipHigh, ClipLow;
    }

    public static Histogram MakeHistogram(ImageF image)
    {
        var small = image.Fit(400);
        var h = new Histogram();
        int n = small.W * small.H;
        for (int i = 0, j = 0; i < n; i++, j += 3)
        {
            float r = small.P[j], g = small.P[j + 1], b = small.P[j + 2];
            h.R[Bin(r)]++; h.G[Bin(g)]++; h.B[Bin(b)]++; h.L[Bin(ImageF.Luma(r, g, b))]++;
        }
        for (int i = 0; i < 256; i++) { h.R[i] /= n; h.G[i] /= n; h.B[i] /= n; h.L[i] /= n; }
        h.ClipHigh = Math.Max(h.R[255], Math.Max(h.G[255], h.B[255]));
        h.ClipLow = h.L[0];
        return h;
        static int Bin(float v) => Math.Clamp((int)(Srgb.EncodeF(v) * 255 + 0.5f), 0, 255);
    }

    /// Auto tone from the histogram of the undeveloped image, scene-aware, then fine-tuned by Balance Tone.
    public DevelopSettings AutoTone(ImageF src, DevelopSettings b)
    {
        var neutral = new DevelopSettings { temp = b.temp, tint = b.tint };
        var work = src.Fit(1000);
        var h = MakeHistogram(Output(work, neutral, new Options()));
        static double Pct(float[] a, double q)
        {
            double total = Math.Max(1e-6, a.Sum()), acc = 0;
            for (int i = 0; i < 256; i++) { acc += a[i]; if (acc >= q * total) return i / 255.0; }
            return 1;
        }
        double total = Math.Max(1e-6, h.L.Sum());
        double p01 = Pct(h.L, 0.005), p10 = Pct(h.L, 0.10), p50 = Pct(h.L, 0.5), p90 = Pct(h.L, 0.90), p99 = Pct(h.L, 0.995);
        double hiFrac = h.L.Skip(240).Sum() / total, loFrac = h.L.Take(16).Sum() / total;
        bool night = p50 < 0.16 && p99 > 0.6;
        bool lowKey = !night && p50 < 0.28 && p90 > 0.55;
        bool highKey = p50 > 0.68 && p10 > 0.35;
        double r10 = Pct(h.R, 0.10), g10 = Pct(h.G, 0.10), b10 = Pct(h.B, 0.10);
        double shadowCast = (Math.Max(r10, Math.Max(g10, b10)) - Math.Min(r10, Math.Min(g10, b10))) / Math.Max(0.03, (r10 + g10 + b10) / 3);
        bool castyShadows = shadowCast > 0.45;

        // Mid-tones: a photo whose middle grey is already in a good range keeps its own brightness (a bright,
        // airy wedding photo is meant to be bright); only photos outside the range are brought into it.
        double lo = night ? 0.20 : lowKey ? 0.28 : 0.50, hi = night ? 0.30 : lowKey ? 0.40 : highKey ? 0.84 : 0.72;
        double target = Math.Clamp(p50, lo, hi);
        double ev = Math.Log2(Math.Pow(target / Math.Max(p50, 0.02), 2.2)) * 0.9;
        double maxUp = night ? 0.6 : lowKey ? 0.9 : 1.8;
        double headroom = Math.Log2(Math.Pow(0.98 / Math.Max(p99, 0.05), 2.2));
        ev = Math.Min(Math.Min(ev, Math.Max(0, headroom) + (night ? 0.3 : 0.5)), maxUp);
        ev = Math.Max(-2, ev);
        double k = Math.Pow(2, ev / 2.2);

        var s = b.Clone();
        s.exposure = Math.Round(ev * 100) / 100;
        double spread = p99 - p01;
        s.contrast = night || lowKey ? Math.Min(20, Math.Max(0, Math.Round((0.7 - spread) * 40))) : Math.Min(25, Math.Max(-15, Math.Round((0.6 - spread) * 50)));
        s.highlights = -Math.Min(70, Math.Max(0, Math.Round(hiFrac * 600 + (p99 * k > 0.96 ? 25 : 0) + (night ? 15 : 0))));
        double shadowCap = night ? 15 : castyShadows ? 20 : 40;
        s.shadows = Math.Min(shadowCap, Math.Max(0, Math.Round(loFrac * 400 + (p50 < 0.3 ? 10 : 0))));
        s.whites = Math.Min(35, Math.Max(-30, Math.Round((0.97 - Math.Min(1, p99 * k)) * 110)));
        double blackTarget = night ? 0.0 : lowKey ? 0.015 : 0.03;
        s.blacks = Math.Min(night || castyShadows ? 0 : 10, Math.Max(-40, Math.Round((blackTarget - p01 * k) * 300)));
        if (night || castyShadows) s.blacks = Math.Min(s.blacks, -8);
        s.vibrance = night || castyShadows ? 0 : highKey ? 6 : 10;
        return BalanceTone(work, s).Settings;
    }

    /// Neutral-grey picker: temp/tint that make the sampled (undeveloped, linear) colour neutral.
    public static (double temp, double tint)? WhiteBalancePick((double r, double g, double b) c)
    {
        double R = Math.Max(c.r, 1e-4), G = Math.Max(c.g, 1e-4), B = Math.Max(c.b, 1e-4);
        if (Math.Max(R, Math.Max(G, B)) > 0.97) return null;
        double t = Math.Log(B / R) / 0.6, m = (Math.Log(G) - 0.5 * (Math.Log(R) + Math.Log(B))) / 0.25;
        return (Math.Clamp(Math.Round(t * 100), -100, 100), Math.Clamp(Math.Round(m * 100), -100, 100));
    }

    /// Auto white balance. Starts from grey world mixed with white patch, then keeps only the pixels that are
    /// near-neutral under that guess (white dress, grey suit, walls, sky haze) and measures again, a few times.
    /// Big coloured areas (a red lehenga, gold decor, green grass) are then left out instead of being read as
    /// the colour of the light. With few neutral pixels the correction is made gentler.
    public (double temp, double tint)? AutoWhiteBalance(ImageF src)
    {
        var neutral = new DevelopSettings();
        var img = Developed(src.Fit(512), neutral, new Options()).Fit(256);
        int N = img.W * img.H;
        double sr = 0, sg = 0, sb = 0, n = 0;
        var bright = new List<(double s, double r, double g, double b)>();
        for (int i = 0; i < N; i++)
        {
            double r = img.P[i * 3], g = img.P[i * 3 + 1], b = img.P[i * 3 + 2];
            double mx = Math.Max(r, Math.Max(g, b)), mn = Math.Min(r, Math.Min(g, b));
            if (mx <= 0.01 || mx >= 0.95) continue;
            if ((mx - mn) / mx > 0.6) continue;
            sr += r; sg += g; sb += b; n++;
            bright.Add((r + g + b, r, g, b));
        }
        if (n <= 50) return null;
        bright.Sort((a, c) => c.s.CompareTo(a.s));
        var top = bright.Take(Math.Max(10, bright.Count / 20)).ToList();
        double tr = top.Sum(t => t.r), tg = top.Sum(t => t.g), tb = top.Sum(t => t.b);
        // the light's colour as gains relative to green
        double gr = 0.55 * sr / Math.Max(sg, 1e-6) + 0.45 * tr / Math.Max(tg, 1e-6);
        double gb = 0.55 * sb / Math.Max(sg, 1e-6) + 0.45 * tb / Math.Max(tg, 1e-6);
        double share = 0;
        double[] tol = { 0.32, 0.24, 0.18, 0.14, 0.14 };
        for (int round = 0; round < tol.Length; round++)
        {
            double nr = 0, ng = 0, nb = 0, cnt = 0;
            foreach (var p in bright)
            {
                double r = p.r / gr, g = p.g, b = p.b / gb;
                double mx = Math.Max(r, Math.Max(g, b)), mn = Math.Min(r, Math.Min(g, b));
                if ((mx - mn) / mx > tol[round]) continue;
                double w = Math.Sqrt(p.s);       // brighter neutrals are more reliable
                nr += p.r * w; ng += p.g * w; nb += p.b * w; cnt++;
            }
            share = cnt / N;
            if (cnt < Math.Max(30, N * 0.01)) break;
            gr = nr / ng; gb = nb / ng;
        }
        var wb = WhiteBalancePick((gr * 0.5 / Math.Max(1, Math.Max(gr, gb)), 0.5 / Math.Max(1, Math.Max(gr, gb)), gb * 0.5 / Math.Max(1, Math.Max(gr, gb))));
        if (wb == null) return null;
        double conf = share < 0.02 ? 0.6 : 1;   // hardly anything neutral in the picture: be gentle
        double temp = wb.Value.temp * conf;
        // Strong cooling is softened: red and gold decor, henna and warm lamps read as a "cast" to the maths,
        // but a wedding photo cooled all the way to neutral looks cold and lifeless.
        if (temp < -30) temp = -30 + (temp + 30) * 0.55;
        return (Math.Clamp(Math.Round(temp), -80, 80), Math.Clamp(Math.Round(wb.Value.tint * conf), -60, 60));
    }
}
