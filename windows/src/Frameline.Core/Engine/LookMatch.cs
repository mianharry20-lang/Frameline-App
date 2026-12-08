using System.Text.Json.Nodes;
using Frameline.Imaging;
using Frameline.Model;

namespace Frameline.Engine;

/// Measures the look of a reference picture and works out settings that give a photo the same look.
public sealed partial class Engine
{
    public sealed class LookProfile
    {
        public double P01, P10, P50, P90, P99;
        public (double r, double g, double b)[] Cast = new (double, double, double)[3];  // rgb − luma: shadows, mids, highlights
        public double Chroma;
        public double EdgeRatio = 1;
    }

    /// Profile of an image as shown (sRGB). `crop` is a normalised rectangle, top-left origin.
    public static LookProfile Profile(ImageF image, RectD? crop = null)
    {
        var img = image;
        if (crop is RectD c && c.W > 0.05 && c.H > 0.05)
            img = img.Crop((int)(c.X * img.W), (int)(c.Y * img.H), Math.Max(1, (int)(c.W * img.W)), Math.Max(1, (int)(c.H * img.H)));
        var small = img.Fit(300);
        int w = small.W, h = small.H;
        var p = new LookProfile();
        if (w <= 8 || h <= 8) return p;
        var hist = new int[256];
        var sums = new double[3, 4];
        double chroma = 0, edge = 0, edgeN = 0, centre = 0, centreN = 0;
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                int i = (y * w + x) * 3;
                double r = Srgb.ToByte(small.P[i]) / 255.0, g = Srgb.ToByte(small.P[i + 1]) / 255.0, b = Srgb.ToByte(small.P[i + 2]) / 255.0;
                double l = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                hist[Math.Min(255, (int)(l * 255))]++;
                double sp = Math.Max(r, Math.Max(g, b)) - Math.Min(r, Math.Min(g, b));
                chroma += sp;
                int z = l < 0.3 ? 0 : l < 0.7 ? 1 : 2;
                double wgt = 1 - Math.Min(1, sp * 1.6);
                sums[z, 0] += (r - l) * wgt; sums[z, 1] += (g - l) * wgt; sums[z, 2] += (b - l) * wgt; sums[z, 3] += wgt;
                double dx = (double)x / w - 0.5, dy = (double)y / h - 0.5, d = Math.Sqrt(dx * dx + dy * dy);
                if (d > 0.45) { edge += l; edgeN++; } else if (d < 0.2) { centre += l; centreN++; }
            }
        double n = w * h;
        double Pct(double q) { int acc = 0; for (int i = 0; i < 256; i++) { acc += hist[i]; if (acc >= q * n) return i / 255.0; } return 1; }
        p.P01 = Pct(0.01); p.P10 = Pct(0.10); p.P50 = Pct(0.5); p.P90 = Pct(0.9); p.P99 = Pct(0.99);
        for (int z = 0; z < 3; z++) p.Cast[z] = sums[z, 3] > 1 ? (sums[z, 0] / sums[z, 3], sums[z, 1] / sums[z, 3], sums[z, 2] / sums[z, 3]) : (0, 0, 0);
        p.Chroma = chroma / n;
        p.EdgeRatio = edgeN > 0 && centreN > 0 && centre > 0 ? (edge / edgeN) / (centre / centreN) : 1;
        return p;
    }

    /// Partial settings turning `src` toward the reference's look: a first guess from the two profiles,
    /// then three rounds of render → measure → correct.
    public JsonObject MatchLook(LookProfile rf, ImageF src0, DevelopSettings b)
    {
        var src = src0.Fit(800);
        var neutral = new DevelopSettings { crop = b.crop, angle = b.angle, aspect = b.aspect, lensProfile = b.lensProfile };
        var t = Profile(Output(src, neutral, new Options()));
        static double Clamp(double v, double lo, double hi) => Math.Min(hi, Math.Max(lo, v));

        bool bw = rf.Chroma < 0.015 && t.Chroma > 0.04;
        double ev = Clamp(Math.Log2(Math.Pow(Math.Max(rf.P50, 0.02) / Math.Max(t.P50, 0.02), 2.2)) * 0.75, -2, 2);
        double spreadRef = Math.Max(0.05, rf.P90 - rf.P10), spreadT = Math.Max(0.05, t.P90 - t.P10);
        double contrast = Math.Round(Clamp((spreadRef / spreadT - 1) * 110, -60, 60));
        double lift = rf.P01 - t.P01;
        bool matte = rf.P01 > 0.06 && lift > 0.03;
        double liftY = matte ? Math.Min(0.2, rf.P01 * 0.85) : 0;
        double blacks = matte ? 0 : Clamp(lift * 280, -60, 30);
        double drop = rf.P99 - t.P99;
        bool soft = rf.P99 < 0.93 && drop < -0.03;
        double topY = soft ? Math.Max(0.8, rf.P99 + 0.03) : 1;
        double whites = soft ? 0 : Math.Round(Clamp(drop * 200, -50, 50));
        double shadows = Math.Round(Clamp((rf.P10 - t.P10) * 160, -40, 50));
        double highlights = Math.Round(Clamp((rf.P90 - t.P90) * 160, -60, 30));
        // the colour cast is measured on mid-saturated pixels, so a saturation change alone moves it (on a very colourful
        // photo, lowering saturation lets more of its strong colour count). Measure the photo's cast with the reference's
        // saturation already applied, so the cast left over is the white balance and grading.
        double sat0 = Math.Round(bw ? 0 : Clamp((rf.Chroma / Math.Max(0.01, t.Chroma) - 1) * 80, -70, 45));
        var tc = t;
        if (sat0 != 0) { var ns = neutral.Clone(); ns.saturation = sat0; tc = Profile(Output(src, ns, new Options())); }
        var mR = rf.Cast[1]; var mT = tc.Cast[1];
        double temp = Clamp((mR.r - mT.r - (mR.b - mT.b)) * 750, -60, 60);
        double tint = Clamp(((mR.r - mT.r + mR.b - mT.b) / 2 - (mR.g - mT.g)) * 750, -40, 40);

        JsonObject? Wheel(int z)
        {
            double rr = (rf.Cast[z].r - rf.Cast[1].r) - (tc.Cast[z].r - tc.Cast[1].r);
            double gg = (rf.Cast[z].g - rf.Cast[1].g) - (tc.Cast[z].g - tc.Cast[1].g);
            double bb = (rf.Cast[z].b - rf.Cast[1].b) - (tc.Cast[z].b - tc.Cast[1].b);
            double mx = Math.Max(rr, Math.Max(gg, bb)), mn = Math.Min(rr, Math.Min(gg, bb)), span = mx - mn;
            if (span <= 0.008) return null;
            var (hh, _, _) = ColorLut.Rgb2Hsv(rr - mn, gg - mn, bb - mn);
            return new JsonObject { ["hue"] = Math.Round(hh * 360), ["sat"] = Math.Min(60, Math.Round(span / 0.3 * 100)), ["lum"] = 0.0 };
        }
        var ws = Wheel(0); var wh = Wheel(2);
        double sat = bw ? 0 : Clamp((rf.Chroma / Math.Max(0.01, t.Chroma) - 1) * 80, -70, 45);
        double vignette = Math.Round(Clamp((rf.EdgeRatio - t.EdgeRatio) * 160, -60, 25));

        JsonObject Build()
        {
            var d = new JsonObject();
            if (bw) d["bw"] = true;
            d["exposure"] = Math.Round(ev * 100) / 100;
            d["contrast"] = contrast;
            d["blacks"] = Math.Round(blacks); d["whites"] = whites;
            if (liftY > 0 || topY < 1)
            {
                double y0 = Math.Round(liftY * 1000) / 1000, y1 = Math.Round(topY * 1000) / 1000;
                d["curveRGB"] = new JsonArray(
                    new JsonObject { ["x"] = 0.0, ["y"] = y0 }, new JsonObject { ["x"] = 0.25, ["y"] = 0.25 + y0 * 0.4 },
                    new JsonObject { ["x"] = 0.75, ["y"] = 0.75 - (1 - y1) * 0.4 }, new JsonObject { ["x"] = 1.0, ["y"] = y1 });
            }
            d["shadows"] = shadows; d["highlights"] = highlights;
            d["temp"] = Math.Round(temp); d["tint"] = Math.Round(tint);
            if (ws != null || wh != null)
            {
                var g = new JsonObject { ["blending"] = 50.0, ["balance"] = 0.0 };
                if (ws != null) g["shadows"] = ws.DeepClone();
                if (wh != null) g["highlights"] = wh.DeepClone();
                d["grading"] = g;
            }
            if (!bw) d["saturation"] = Math.Round(sat);
            d["vignetteAmount"] = vignette;
            return d;
        }

        for (int round = 0; round < 3; round++)
        {
            var g = Profile(Output(src, SettingsJson.ApplyLook(Build(), neutral), new Options()));
            bool off = Math.Abs(rf.P50 - g.P50) > 0.015 || Math.Abs(rf.P01 - g.P01) > 0.015;
            ev = Clamp(ev + Math.Log2(Math.Pow(Math.Max(rf.P50, 0.02) / Math.Max(g.P50, 0.02), 2.2)) * 0.8, -2.5, 2.5);
            double e01 = rf.P01 - g.P01;
            if (matte) liftY = Clamp(liftY + e01 * 0.9, 0, 0.3); else blacks = Clamp(blacks + e01 * 300, -80, 40);
            var gr = rf.Cast[1]; var gm = g.Cast[1];
            double dRB = (gr.r - gm.r) - (gr.b - gm.b), dG = (gr.r - gm.r + gr.b - gm.b) / 2 - (gr.g - gm.g);
            if (Math.Abs(dRB) > 0.004 || Math.Abs(dG) > 0.004) off = true;
            temp = Clamp(temp + dRB * 650, -80, 80);
            tint = Clamp(tint + dG * 650, -60, 60);
            if (!bw)
            {
                double cr = rf.Chroma / Math.Max(0.005, g.Chroma);
                if (Math.Abs(cr - 1) > 0.04) off = true;
                sat = Clamp(sat + (cr - 1) * 70, -80, 50);
            }
            if (!off) break;
        }
        return Build();
    }
}
