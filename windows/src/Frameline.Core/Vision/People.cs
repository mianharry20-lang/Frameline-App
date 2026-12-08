using Frameline.Engine;
using Frameline.Imaging;
using Frameline.Model;
using SkiaSharp;

namespace Frameline.Vision;

/// Faces, people, subject and sky for masks and culling; same rules as the Mac app.
public sealed class VisionAi
{
    public readonly Models M;
    public VisionAi(Models m) { M = m; }

    /// Loads the models from next to the program; null when they are not installed.
    public static VisionAi? TryLoad()
    {
        var d = Models.FindDir();
        return d == null ? null : new VisionAi(new Models(d));
    }

    // MARK: culling

    /// Faces for culling: normalised boxes, closed eyes and a quality score.
    public List<FaceInfo> FindFaces(ImageF img)
    {
        var rgb = Rgb8.From(img);
        return M.Faces(rgb).Select(f => new FaceInfo(
            new RectD(f.X / rgb.W, f.Y / rgb.H, f.W / rgb.W, f.H / rgb.H), f.EyesClosed,
            Math.Clamp(0.5 * f.Score + 0.5 * f.Presence - (f.EyesClosed == true ? 0.3 : 0), 0, 1))).ToList();
    }

    /// Faces with identity prints, for grouping people (normalised boxes).
    public List<FaceRef> FacePrints(ImageF img)
    {
        var rgb = Rgb8.From(img.Long > 1024 ? img.Fit(1024) : img);
        var list = new List<FaceRef>();
        foreach (var f in M.Faces(rgb).Where(f => f.W >= 36))
        {
            float[] id;
            try { id = M.Identity(rgb, f); } catch { continue; }
            list.Add(new FaceRef { x = f.X / rgb.W, y = f.Y / rgb.H, w = f.W / rgb.W, h = f.H / rgb.H, print = FaceGroups.Encode(id) });
        }
        return list;
    }

    // MARK: people

    public sealed class Person
    {
        public RectD Box;            // normalised, top-left origin
        public Face? Face;
        public float[] Mask = Array.Empty<float>();   // 0…1 at the analysis size
    }

    public sealed class Analysis
    {
        public Rgb8 Img = null!;
        public List<Person> Persons = new();
    }

    readonly object cacheGate = new();
    WeakReference<ImageF>? cacheKey;
    Analysis? cache;

    /// Splits the picture's people into persons (left to right), each with its own mask and face.
    public Analysis AnalyzePeople(ImageF src)
    {
        lock (cacheGate) if (cacheKey != null && cacheKey.TryGetTarget(out var k) && ReferenceEquals(k, src) && cache != null) return cache;
        var img = Rgb8.From(src.Long > 1024 ? src.Fit(1024) : src);
        int w = img.W, h = img.H, n = w * h;
        var all = M.PeopleMask(img);
        var faces = M.Faces(img).Where(f => f.W >= 12).ToList();

        // connected groups of person pixels
        var label = new int[n]; int groups = 0; var area = new List<int> { 0 };
        var stack = new Stack<int>();
        for (int i = 0; i < n; i++)
        {
            if (label[i] != 0 || all.P[i] < 0.5f) continue;
            groups++; int count = 0; label[i] = groups; stack.Push(i);
            while (stack.Count > 0)
            {
                int j = stack.Pop(); count++;
                int x = j % w, y = j / w;
                void Visit(int q) { if (label[q] == 0 && all.P[q] >= 0.5f) { label[q] = groups; stack.Push(q); } }
                if (x > 0) Visit(j - 1); if (x < w - 1) Visit(j + 1); if (y > 0) Visit(j - w); if (y < h - 1) Visit(j + w);
            }
            area.Add(count);
        }

        // each face belongs to the group under it (or nearest to its chin)
        var faceGroup = faces.Select(f =>
        {
            int best = 0;
            for (double dy = 0.5; dy <= 1.2 && best == 0; dy += 0.1)
            {
                int x = Math.Clamp((int)f.CX, 0, w - 1), y = Math.Clamp((int)(f.Y + f.H * dy), 0, h - 1);
                best = label[y * w + x];
            }
            return best;
        }).ToList();

        var persons = new List<Person>();
        var owner = new int[n];   // person index + 1 for each pixel's group split
        for (int gI = 1; gI <= groups; gI++)
        {
            var fs = Enumerable.Range(0, faces.Count).Where(i => faceGroup[i] == gI).ToList();
            if (fs.Count == 0 && area[gI] < n * 0.015) continue;
            if (fs.Count == 0) { persons.Add(new Person()); AssignGroup(gI, persons.Count, null); continue; }
            int first = persons.Count;
            foreach (var fi in fs) persons.Add(new Person { Face = faces[fi] });
            AssignGroup(gI, first + 1, fs.Select(fi => faces[fi]).ToList());
        }
        void AssignGroup(int g, int firstPerson, List<Face>? fs)
        {
            for (int i = 0; i < n; i++)
            {
                if (label[i] != g) continue;
                if (fs == null || fs.Count == 1) { owner[i] = firstPerson; continue; }
                double x = i % w, y = i / w, bestD = double.MaxValue; int best = 0;
                for (int k = 0; k < fs.Count; k++)
                {
                    var f = fs[k];
                    double d = Math.Abs(x - f.CX) / f.W + Math.Max(0, f.Y - y) / f.W * 2;
                    if (d < bestD) { bestD = d; best = k; }
                }
                owner[i] = firstPerson + best;
            }
        }
        // soft edges: a pixel just outside a group goes to the nearest owner along its row/column
        var grown = (int[])owner.Clone();
        for (int pass = 0; pass < 6; pass++)
        {
            var next = (int[])grown.Clone();
            for (int i = 0; i < n; i++)
            {
                if (grown[i] != 0 || all.P[i] < 0.02f) continue;
                int x = i % w, y = i / w;
                if (x > 0 && grown[i - 1] != 0) next[i] = grown[i - 1];
                else if (x < w - 1 && grown[i + 1] != 0) next[i] = grown[i + 1];
                else if (y > 0 && grown[i - w] != 0) next[i] = grown[i - w];
                else if (y < h - 1 && grown[i + w] != 0) next[i] = grown[i + w];
            }
            grown = next;
        }
        for (int p = 0; p < persons.Count; p++)
        {
            var m = new float[n];
            int x0 = w, y0 = h, x1 = 0, y1 = 0;
            for (int i = 0; i < n; i++)
            {
                if (grown[i] != p + 1) continue;
                m[i] = all.P[i];
                if (all.P[i] >= 0.5f) { int x = i % w, y = i / w; x0 = Math.Min(x0, x); x1 = Math.Max(x1, x); y0 = Math.Min(y0, y); y1 = Math.Max(y1, y); }
            }
            persons[p].Mask = m;
            if (persons[p].Face is { } f) { x0 = Math.Min(x0, (int)f.X); y0 = Math.Min(y0, (int)f.Y); x1 = Math.Max(x1, (int)(f.X + f.W)); y1 = Math.Max(y1, (int)(f.Y + f.H)); }
            persons[p].Box = x1 >= x0 ? new RectD((double)x0 / w, (double)y0 / h, (double)(x1 - x0 + 1) / w, (double)(y1 - y0 + 1) / h) : default;
        }
        persons = persons.Where(p => p.Box.W > 0).OrderBy(p => p.Box.X + p.Box.W / 2).ToList();
        var a = new Analysis { Img = img, Persons = persons };
        lock (cacheGate) { cacheKey = new WeakReference<ImageF>(src); cache = a; }
        return a;
    }

    public List<RectD> FindPeople(ImageF src) => AnalyzePeople(src).Persons.Select(p => p.Box).ToList();

    // MARK: masks

    /// An AI mask the size of `src` (0…1), or null when nothing was found.
    public Plane? MakeMask(string kind, ImageF src, List<int>? people, List<string>? parts)
    {
        Plane? low;
        int w, h;
        if (kind == MaskKind.Sky)
        {
            low = SkyMask(src);
        }
        else if (kind == MaskKind.Subject)
        {
            var img = Rgb8.From(src.Long > 1024 ? src.Fit(1024) : src);
            low = M.SubjectMask(img);
            if (low.P.Count(v => v > 0.5f) < low.P.Length * 0.002) low = null;
        }
        else
        {
            var a = AnalyzePeople(src);
            w = a.Img.W; h = a.Img.H;
            var chosen = people == null || people.Count == 0 ? Enumerable.Range(0, a.Persons.Count).ToList()
                : people.Select(p => p - 1).Where(p => p >= 0 && p < a.Persons.Count).ToList();
            if (chosen.Count == 0) return null;
            var want = parts == null || parts.Count == 0 ? new HashSet<string> { PersonPart.Entire } : parts.ToHashSet();
            var o = new Plane(w, h);
            foreach (var i in chosen)
            {
                var m = Parts(a, a.Persons[i], want);
                for (int j = 0; j < m.Length; j++) if (m[j] > o.P[j]) o.P[j] = m[j];
            }
            low = o.P.Any(v => v > 0.13f) ? o : null;
        }
        return low?.Resize(src.W, src.H);
    }

    // MARK: sky (same heuristic as the Mac app)

    public Plane? SkyMask(ImageF src)
    {
        Plane? people = null;
        try { people = M.PeopleMask(Rgb8.From(src.Long > 512 ? src.Fit(512) : src)); } catch { }
        return Sky(src, people);
    }

    /// Smooth, bright or blue areas joined to the top edge; textured walls and people are left out.
    public static Plane? Sky(ImageF src, Plane? people = null)
    {
        int w = 384, h = Math.Max(8, (int)(384.0 * src.H / src.W));
        var img = Rgb8.From(src.Resize(w, h));
        var lum = new float[w * h];
        for (int i = 0; i < w * h; i++) lum[i] = (0.2126f * img.P[i * 3] + 0.7152f * img.P[i * 3 + 1] + 0.0722f * img.P[i * 3 + 2]) / 255f;
        var tex = Texture(lum, w, h);
        var ppl = people?.Resize(w, h);
        bool Cand(int i)
        {
            if (tex[i] > 0.022f || (ppl != null && ppl.P[i] > 0.4f)) return false;
            double r = img.P[i * 3] / 255.0, g = img.P[i * 3 + 1] / 255.0, b = img.P[i * 3 + 2] / 255.0;
            double y = lum[i];
            double mx = Math.Max(r, Math.Max(g, b)), mn = Math.Min(r, Math.Min(g, b)), sat = mx > 0 ? (mx - mn) / mx : 0;
            bool blue = b > r * 1.05 && b >= g * 0.92 && y > 0.25 && sat > 0.12;
            bool bright = y > 0.8 && sat < 0.22;
            bool warm = y > 0.55 && r > b && sat > 0.1 && sat < 0.45 && g > b;
            return blue || ((bright || warm) && tex[i] < 0.015f);
        }
        var mask = new float[w * h];
        var st = new Stack<int>();
        for (int x = 0; x < w; x++) if (Cand(x)) { mask[x] = 1; st.Push(x); }
        while (st.Count > 0)
        {
            int i = st.Pop(), x = i % w, y = i / w;
            void V(int j) { if (mask[j] == 0 && Cand(j)) { mask[j] = 1; st.Push(j); } }
            if (x > 0) V(i - 1); if (x < w - 1) V(i + 1); if (y > 0) V(i - w); if (y < h - 1) V(i + w);
        }
        // fill small holes (birds, wires, leaves)
        var closed = Models.Box(mask, w, h, 2);
        for (int i = 0; i < w * h; i++) if (closed[i] > 0.6f && (ppl == null || ppl.P[i] < 0.4f)) mask[i] = 1;
        if (mask.Count(v => v > 0) < w * h * 0.01) return null;
        var p = new Plane(w, h);
        var s = Models.Box(Models.Box(mask, w, h, 2), w, h, 2);
        for (int i = 0; i < s.Length; i++) p.P[i] = Math.Clamp(s[i], 0, 1);
        return p;
    }

    /// Local detail: mean gradient over a small window (0 = flat).
    public static float[] Texture(float[] lum, int w, int h)
    {
        var g = new float[w * h];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                int i = y * w + x;
                float dx = lum[y * w + Math.Min(w - 1, x + 1)] - lum[y * w + Math.Max(0, x - 1)];
                float dy = lum[Math.Min(h - 1, y + 1) * w + x] - lum[Math.Max(0, y - 1) * w + x];
                g[i] = Math.Abs(dx) + Math.Abs(dy);
            }
        return Models.Box(g, w, h, 3);
    }

    // MARK: person parts (same rules as the Mac app)

    static readonly int[] EyeR = { 33, 7, 163, 144, 145, 153, 154, 155, 133, 173, 157, 158, 159, 160, 161, 246 };
    static readonly int[] EyeL = { 263, 249, 390, 373, 374, 380, 381, 382, 362, 398, 384, 385, 386, 387, 388, 466 };
    static readonly int[] BrowR = { 46, 53, 52, 65, 55, 107, 66, 105, 63, 70 };
    static readonly int[] BrowL = { 276, 283, 282, 295, 285, 336, 296, 334, 293, 300 };
    static readonly int[] Lips = { 61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185 };
    static readonly int[] InnerLips = { 78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308, 415, 310, 311, 312, 13, 82, 81, 80, 191 };
    static readonly int[] Oval = { 10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148, 176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109 };

    /// White shapes on black, w×h, 0…1.
    static float[] Raster(int w, int h, Action<SKCanvas, SKPaint> draw)
    {
        using var bmp = new SKBitmap(new SKImageInfo(w, h, SKColorType.Alpha8, SKAlphaType.Premul));
        using (var c = new SKCanvas(bmp))
        using (var paint = new SKPaint { IsAntialias = true, Color = SKColors.White })
        {
            c.Clear(SKColors.Transparent);
            draw(c, paint);
        }
        var px = bmp.GetPixelSpan();
        var o = new float[w * h];
        int row = bmp.RowBytes;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) o[y * w + x] = px[y * row + x] / 255f;
        return o;
    }

    static SKPath Poly((double x, double y)[] mesh, int[] idx)
    {
        var p = new SKPath();
        p.MoveTo((float)mesh[idx[0]].x, (float)mesh[idx[0]].y);
        for (int i = 1; i < idx.Length; i++) p.LineTo((float)mesh[idx[i]].x, (float)mesh[idx[i]].y);
        p.Close();
        return p;
    }

    public static (double y, double cb, double cr) Ycc(byte[] px, int i)
    {
        double r = px[i * 3], g = px[i * 3 + 1], b = px[i * 3 + 2];
        return (0.299 * r + 0.587 * g + 0.114 * b, 128 - 0.168736 * r - 0.331264 * g + 0.5 * b, 128 + 0.5 * r - 0.418688 * g - 0.081312 * b);
    }

    public static float[] Parts(Analysis a, Person p, HashSet<string> parts)
    {
        int w = a.Img.W, h = a.Img.H, n = w * h;
        var m = p.Mask;
        if (parts.Contains(PersonPart.Entire)) return m;

        float[] face = new float[n], eyes = new float[n], brows = new float[n], lips = new float[n], mouth = new float[n];
        double hairBottom = double.NegativeInfinity, hairX0 = 0, hairX1 = -1;
        if (p.Face?.Mesh is { } mesh)
        {
            double fx0 = Oval.Min(i => mesh[i].x), fx1 = Oval.Max(i => mesh[i].x), fy0 = Oval.Min(i => mesh[i].y), fy1 = Oval.Max(i => mesh[i].y);
            double fw = fx1 - fx0, fh = fy1 - fy0;
            float line = (float)Math.Max(2, fw * 0.025);
            face = Raster(w, h, (c, pt) => { using var path = Poly(mesh, Oval); c.DrawPath(path, pt); });
            eyes = Raster(w, h, (c, pt) =>
            {
                pt.StrokeWidth = line; pt.StrokeJoin = SKStrokeJoin.Round; pt.Style = SKPaintStyle.StrokeAndFill;
                foreach (var e in new[] { EyeR, EyeL }) { using var path = Poly(mesh, e); c.DrawPath(path, pt); }
            });
            brows = Raster(w, h, (c, pt) =>
            {
                pt.StrokeWidth = (float)Math.Max(2, fh * 0.02); pt.StrokeJoin = SKStrokeJoin.Round; pt.Style = SKPaintStyle.StrokeAndFill;
                foreach (var e in new[] { BrowR, BrowL }) { using var path = Poly(mesh, e); c.DrawPath(path, pt); }
            });
            lips = Raster(w, h, (c, pt) =>
            {
                pt.StrokeWidth = line * 0.6f; pt.StrokeJoin = SKStrokeJoin.Round; pt.Style = SKPaintStyle.StrokeAndFill;
                using var path = Poly(mesh, Lips); c.DrawPath(path, pt);
            });
            if (parts.Contains(PersonPart.Teeth)) mouth = Raster(w, h, (c, pt) => { using var path = Poly(mesh, InnerLips); c.DrawPath(path, pt); });
            hairBottom = fy1 - fh * 0.3;   // hair: above the lower part of the face
            hairX0 = fx0 - fw * 0.55; hairX1 = fx1 + fw * 0.55;
        }

        (double cb, double cr)? reference = null;
        if (p.Face?.Mesh != null)
        {
            double sb = 0, sr = 0, c = 0;
            for (int i = 0; i < n; i++)
                if (face[i] > 0.5f && m[i] > 0.5f && eyes[i] == 0 && brows[i] == 0 && lips[i] == 0) { var (_, cb, cr) = Ycc(a.Img.P, i); sb += cb; sr += cr; c++; }
            if (c > 50) reference = (sb / c, sr / c);
        }
        bool Skin(int i)
        {
            var (y, cb, cr) = Ycc(a.Img.P, i);
            if (y <= 25) return false;
            if (reference is { } r) return Math.Abs(cb - r.cb) < 13 && Math.Abs(cr - r.cr) < 13;
            return cr > 133 && cr < 178 && cb > 77 && cb < 130;
        }

        var o = new float[n];
        for (int i = 0; i < n; i++)
        {
            float v = m[i];
            bool inFace = face[i] > 0.5f, feature = eyes[i] > 0 || brows[i] > 0 || lips[i] > 0;
            float on = 0;
            if (parts.Contains(PersonPart.Eyes)) on = Math.Max(on, eyes[i]);
            if (parts.Contains(PersonPart.Eyebrows)) on = Math.Max(on, brows[i]);
            if (parts.Contains(PersonPart.Lips)) on = Math.Max(on, lips[i]);
            if (mouth[i] > 0)
            {
                // teeth: light, not red (lips and tongue are left out)
                var (ty, tcb, tcr) = Ycc(a.Img.P, i);
                float t = (float)(Math.Clamp((ty - 70) / 40, 0, 1) * Math.Clamp((158 - tcr) / 14, 0, 1));
                on = Math.Max(on, mouth[i] * t);
            }
            if (v > 0.03f)
            {
                double x = i % w, y = i / w;
                bool isSkin = Skin(i);
                bool isHair = !inFace && y <= hairBottom && x >= hairX0 && x <= hairX1 && !isSkin;
                if (parts.Contains(PersonPart.FaceSkin) && inFace && !feature) on = Math.Max(on, Math.Min(Math.Max(v, 0.6f), face[i]));
                if (parts.Contains(PersonPart.Hair) && isHair) on = Math.Max(on, v);
                if (parts.Contains(PersonPart.BodySkin) && !inFace && !isHair && isSkin) on = Math.Max(on, v);
                if (parts.Contains(PersonPart.Clothes) && !inFace && !isHair && !isSkin) on = Math.Max(on, v);
            }
            o[i] = on;
        }
        return o;
    }
}
