using System.Text.Json;
using Frameline.Imaging;
using Frameline.Model;

namespace Frameline.Engine;

/// Album design: photos laid out on spreads (two facing pages) automatically, then fine-tuned by hand
/// (swap photos, another layout, move a photo to the next spread) and exported as print-ready JPEGs.
/// Albums are kept as JSON files in the library's Albums folder. Same layouts and file as the Mac app.
public static class Album
{
    /// Spread sizes (width × height in inches, two pages side by side).
    public static readonly (int id, string title, double w, double h)[] Sizes =
    {
        (0, "12×36 in (two 12×18 pages)", 36, 12), (1, "10×30 in (two 10×15 pages)", 30, 10), (2, "12×24 in (two 12×12 pages)", 24, 12),
        (3, "10×20 in (two 10×10 pages)", 20, 10), (4, "8×24 in (two 8×12 pages)", 24, 8),
    };

    /// Layouts, as cells (x, y, w, h) in 0…1 of the spread; cells never cross the middle (gutter) except
    /// the one-photo panorama.
    public static readonly double[][][] Templates =
    {
        new[] { new[] { 0, 0, 1.0, 1 } },                                                                  // 0  one photo across both pages
        new[] { new[] { 0.5, 0, 0.5, 1 } },                                                                // 1  one photo on the right page
        new[] { new[] { 0, 0, 0.5, 1 }, new[] { 0.5, 0, 0.5, 1 } },                                          // 2  one per page
        new[] { new[] { 0.08, 0.12, 0.34, 0.76 }, new[] { 0.58, 0.12, 0.34, 0.76 } },                        // 3  two framed (white space)
        new[] { new[] { 0, 0, 0.5, 1 }, new[] { 0.5, 0, 0.5, 0.5 }, new[] { 0.5, 0.5, 0.5, 0.5 } },           // 4  big left, two stacked right
        new[] { new[] { 0, 0, 0.5, 1 }, new[] { 0.5, 0, 0.25, 1 }, new[] { 0.75, 0, 0.25, 1 } },              // 5  big left, two tall right
        new[] { new[] { 0, 0, 0.25, 1 }, new[] { 0.25, 0, 0.25, 1 }, new[] { 0.5, 0, 0.5, 1 } },              // 6  two tall left, big right
        new[] { new[] { 0, 0, 0.5, 1 }, new[] { 0.5, 0, 0.25, 0.5 }, new[] { 0.75, 0, 0.25, 0.5 }, new[] { 0.5, 0.5, 0.5, 0.5 } }, // 7
        new[] { new[] { 0, 0, 0.25, 1 }, new[] { 0.25, 0, 0.25, 1 }, new[] { 0.5, 0, 0.25, 1 }, new[] { 0.75, 0, 0.25, 1 } },     // 8  four tall
        new[] { new[] { 0, 0, 0.5, 0.5 }, new[] { 0, 0.5, 0.5, 0.5 }, new[] { 0.5, 0, 0.5, 0.5 }, new[] { 0.5, 0.5, 0.5, 0.5 } },   // 9  four wide
        new[] { new[] { 0, 0, 0.5, 1 }, new[] { 0.5, 0, 0.25, 0.5 }, new[] { 0.75, 0, 0.25, 0.5 }, new[] { 0.5, 0.5, 0.25, 0.5 }, new[] { 0.75, 0.5, 0.25, 0.5 } }, // 10
        new[] { new[] { 0, 0, 0.25, 0.5 }, new[] { 0.25, 0, 0.25, 0.5 }, new[] { 0, 0.5, 0.25, 0.5 }, new[] { 0.25, 0.5, 0.25, 0.5 }, new[] { 0.5, 0, 0.5, 1 } }, // 11
        new[] { new[] { 0, 0, 0.25, 0.5 }, new[] { 0.25, 0, 0.25, 0.5 }, new[] { 0, 0.5, 0.25, 0.5 }, new[] { 0.25, 0.5, 0.25, 0.5 },
                new[] { 0.5, 0, 0.25, 1 }, new[] { 0.75, 0, 0.25, 1 } },                                    // 12 six
        new[] { new[] { 0, 0, 1.0 / 6, 0.5 }, new[] { 1.0 / 6, 0, 1.0 / 6, 0.5 }, new[] { 2.0 / 6, 0, 1.0 / 6, 0.5 }, new[] { 0, 0.5, 1.0 / 6, 0.5 }, new[] { 1.0 / 6, 0.5, 1.0 / 6, 0.5 }, new[] { 2.0 / 6, 0.5, 1.0 / 6, 0.5 } }
            .Concat(new[] { new[] { 0.5, 0, 0.5, 1.0 } }).ToArray(),                                        // 13 six small + big right (7)
        new[] { new[] { 0, 0, 0.5, 1 }, new[] { 0.5, 0, 0.25, 1 }, new[] { 0.75, 0.25, 0.25, 0.5 } },        // 14 big left, tall + small wide right
        new[] { new[] { 0, 0.25, 0.25, 0.5 }, new[] { 0.25, 0, 0.25, 1 }, new[] { 0.5, 0, 0.5, 1 } },        // 15 mirrored
        new[] { new[] { 0, 0, 0.25, 1 }, new[] { 0.25, 0.25, 0.25, 0.5 }, new[] { 0.5, 0, 0.5, 1 } },        // 16 tall + small wide left, big right
        new[] { new[] { 0.06, 0.1, 0.38, 0.8 }, new[] { 0.5, 0, 0.5, 1 } },                                  // 17 framed left, full right
    };

    public sealed class Spread
    {
        public int template { get; set; }
        public List<string> photos { get; set; } = new();
    }

    public sealed class Design
    {
        public string id { get; set; } = Snapshot.NewId();
        public string name { get; set; } = "Album";
        public int size { get; set; }
        public double margin { get; set; } = 0.25;       // inches around the edge
        public double gap { get; set; } = 0.15;          // inches between photos
        public bool dark { get; set; }                   // black pages instead of white
        public List<Spread> spreads { get; set; } = new();
        [System.Text.Json.Serialization.JsonIgnore] public double Aspect => Sizes[Math.Clamp(size, 0, Sizes.Length - 1)].w / Sizes[Math.Clamp(size, 0, Sizes.Length - 1)].h;
    }

    public static double PhotoAspect(Photo p)
    {
        if (p.width <= 0 || p.height <= 0) return 1.5;
        var c = p.settings.crop;
        double a = p.width * Math.Max(0.01, c.w) / (p.height * Math.Max(0.01, c.h));
        return Math.Clamp(a, 0.2, 5);
    }

    /// How badly the photos fit the cells (0 = every photo keeps its shape).
    public static double Score(int template, IReadOnlyList<double> aspects, double spreadAspect)
    {
        var t = Templates[template];
        if (t.Length != aspects.Count) return double.MaxValue;
        double s = 0;
        for (int i = 0; i < t.Length; i++)
        {
            double ca = t[i][2] * spreadAspect / t[i][3];
            s += Math.Abs(Math.Log(ca / aspects[i]));
        }
        if (template == 0) s += 0.25;                    // a panorama across the fold: only when it really fits
        return s / t.Length;
    }

    public static IEnumerable<int> TemplatesFor(int count) => Enumerable.Range(0, Templates.Length).Where(i => Templates[i].Length == count);

    /// The best layout for these photos; may reorder them so tall photos land in tall cells.
    public static (int template, List<int> order) Best(IReadOnlyList<double> aspects, double spreadAspect)
    {
        int bestT = -1; List<int> bestO = new(); double best = double.MaxValue;
        foreach (var t in TemplatesFor(aspects.Count))
        {
            var o = Arrange(t, aspects, spreadAspect);
            var sc = Score(t, o.Select(i => aspects[i]).ToList(), spreadAspect);
            if (sc < best - 1e-9) { best = sc; bestT = t; bestO = o; }
        }
        return (bestT, bestO);
    }

    /// Puts the photos in the cells whose shape suits them, keeping the story order where it does not matter.
    static List<int> Arrange(int template, IReadOnlyList<double> aspects, double spreadAspect)
    {
        var cells = Templates[template].Select((c, i) => (i, a: c[2] * spreadAspect / c[3])).ToList();
        var byPhoto = Enumerable.Range(0, aspects.Count).OrderBy(i => aspects[i]).ThenBy(i => i).ToList();
        var byCell = cells.OrderBy(c => c.a).ThenBy(c => c.i).Select(c => c.i).ToList();
        var order = new int[aspects.Count];
        for (int k = 0; k < byPhoto.Count; k++) order[byCell[k]] = byPhoto[k];
        return order.ToList();
    }

    /// Lays the photos (in story order) out on spreads with about perSpread photos each.
    public static Design AutoLayout(IReadOnlyList<Photo> photos, int size, double perSpread = 3, string name = "Album")
    {
        var d = new Design { name = name, size = size };
        double A = d.Aspect;
        int i = 0;
        while (i < photos.Count)
        {
            int left = photos.Count - i;
            (int k, int t, List<int> o, double cost) pick = (0, -1, new(), double.MaxValue);
            for (int k = 1; k <= Math.Min(left, 7); k++)
            {
                if (!TemplatesFor(k).Any()) continue;
                // a small last spread is fine, but do not leave a single photo alone after a full one
                if (left - k == 1 && k >= 2 && left <= 7 && TemplatesFor(left).Any()) continue;
                var asp = photos.Skip(i).Take(k).Select(PhotoAspect).ToList();
                var (t, o) = Best(asp, A);
                double cost = Score(t, o.Select(j => asp[j]).ToList(), A) + 0.22 * Math.Abs(k - perSpread);
                if (cost < pick.cost) pick = (k, t, o, cost);
            }
            if (pick.t < 0) break;
            d.spreads.Add(new Spread { template = pick.t, photos = pick.o.Select(j => photos[i + j].id).ToList() });
            i += pick.k;
        }
        return d;
    }

    /// Lays out one spread again after photos were added, removed or swapped.
    public static void Relayout(Design d, Spread s, Func<string, Photo?> photo)
    {
        if (s.photos.Count == 0) return;
        var asp = s.photos.Select(id => photo(id) is { } p ? PhotoAspect(p) : 1.5).ToList();
        var (t, o) = Best(asp, d.Aspect);
        if (t < 0) { s.template = Math.Min(s.template, Templates.Length - 1); return; }
        s.photos = o.Select(j => s.photos[j]).ToList(); s.template = t;
    }

    /// The next layout with the same number of photos (button “Another layout”).
    public static int NextTemplate(int template, int count)
    {
        var all = TemplatesFor(count).ToList();
        if (all.Count == 0) return template;
        int i = all.IndexOf(template);
        return all[(i + 1) % all.Count];
    }

    /// Cell rectangles in pixels for a spread W×H (margin and gap applied).
    public static List<(int x, int y, int w, int h)> Cells(Design d, int template, int W, int H)
    {
        var sz = Sizes[Math.Clamp(d.size, 0, Sizes.Length - 1)];
        double ppi = W / sz.w, m = d.margin * ppi, g = d.gap * ppi / 2;
        var res = new List<(int, int, int, int)>();
        foreach (var c in Templates[template])
        {
            double x0 = c[0] * W, y0 = c[1] * H, x1 = (c[0] + c[2]) * W, y1 = (c[1] + c[3]) * H;
            x0 += c[0] <= 1e-6 ? m : g; y0 += c[1] <= 1e-6 ? m : g;
            x1 -= c[0] + c[2] >= 1 - 1e-6 ? m : g; y1 -= c[1] + c[3] >= 1 - 1e-6 ? m : g;
            // keep a clean gutter: cells that end or start at the fold get the gap there too
            if (Math.Abs(c[0] + c[2] - 0.5) < 1e-6) x1 = Math.Min(x1, W / 2.0 - g);
            if (Math.Abs(c[0] - 0.5) < 1e-6) x0 = Math.Max(x0, W / 2.0 + g);
            res.Add(((int)Math.Round(x0), (int)Math.Round(y0), Math.Max(1, (int)Math.Round(x1 - x0)), Math.Max(1, (int)Math.Round(y1 - y0))));
        }
        return res;
    }

    /// Renders a spread. image(id, longEdge) gives the developed photo.
    public static ImageF Render(Design d, Spread s, int W, int H, Func<string, int, ImageF?> image)
    {
        float bg = d.dark ? 0.004f : 1f;
        var outp = ImageF.Solid(W, H, bg, bg, bg);
        var cells = Cells(d, s.template, W, H);
        for (int i = 0; i < cells.Count && i < s.photos.Count; i++)
        {
            var (x, y, w, h) = cells[i];
            var img = image(s.photos[i], (int)(Math.Max(w, h) * 1.6));
            if (img == null) continue;
            var f = Social.Fill(img, w, h);
            for (int yy = 0; yy < h; yy++)
            {
                int ty = y + yy; if (ty < 0 || ty >= H) continue;
                Array.Copy(f.P, yy * w * 3, outp.P, (ty * W + x) * 3, Math.Min(w, W - x) * 3);
            }
        }
        return outp;
    }

    public static (int w, int h) Pixels(Design d, int dpi)
    {
        var sz = Sizes[Math.Clamp(d.size, 0, Sizes.Length - 1)];
        return ((int)Math.Round(sz.w * dpi), (int)Math.Round(sz.h * dpi));
    }

    // ── files ──
    static readonly JsonSerializerOptions Json = new() { WriteIndented = true };
    public static string Dir(Library lib) => Path.Combine(lib.Root, "Albums");

    public static List<Design> List(Library lib)
    {
        var res = new List<Design>();
        if (!Directory.Exists(Dir(lib))) return res;
        foreach (var f in Directory.GetFiles(Dir(lib), "*.json"))
            try { if (JsonSerializer.Deserialize<Design>(File.ReadAllText(f)) is { } d) res.Add(d); } catch { }
        return res.OrderBy(d => d.name).ToList();
    }

    public static void Save(Library lib, Design d)
    {
        Directory.CreateDirectory(Dir(lib));
        var safe = new string(d.id.Where(c => char.IsLetterOrDigit(c) || c == '-').ToArray());
        var f = Path.Combine(Dir(lib), safe + ".json");
        File.WriteAllText(f + ".part", JsonSerializer.Serialize(d, Json));
        File.Move(f + ".part", f, true);
    }

    public static void Delete(Library lib, Design d)
    {
        var safe = new string(d.id.Where(c => char.IsLetterOrDigit(c) || c == '-').ToArray());
        try { File.Delete(Path.Combine(Dir(lib), safe + ".json")); } catch { }
    }
}
