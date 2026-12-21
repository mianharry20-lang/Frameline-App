using System.Diagnostics;
using Frameline.Engine;
using Frameline.Imaging;
using Frameline.Model;
using Eng = Frameline.Engine.Engine;

// `Frameline.Tests [photo]`: checks the Windows picture engine with no window. Same checks as the Mac
// app's --enginetest. Prints PASS / FAIL lines and "RESULT PASS" or "RESULT FAIL (n)".
var lines = new List<string>();
int fails = 0;
void Check(string name, bool ok, string detail = "") { lines.Add($"{(ok ? "PASS" : "FAIL")} {name}{(detail.Length > 0 ? "  (" + detail + ")" : "")}"); if (!ok) fails++; Console.WriteLine(lines[^1]); }
void Info(string s) { lines.Add("INFO " + s); Console.WriteLine(lines[^1]); }
T Time<T>(string name, double limit, Func<T> f)
{
    var sw = Stopwatch.StartNew(); var r = f(); sw.Stop();
    double ms = sw.Elapsed.TotalMilliseconds;
    lines.Add($"TIME {name}: {ms:0.0} ms (limit {limit:0})"); Console.WriteLine(lines[^1]);
    if (ms > limit) { fails++; lines.Add($"FAIL {name} too slow"); Console.WriteLine(lines[^1]); }
    return r;
}
static double Lum((double r, double g, double b) c) => 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b;
static double SatOf((double r, double g, double b) c) { double mx = Math.Max(c.r, Math.Max(c.g, c.b)), mn = Math.Min(c.r, Math.Min(c.g, c.b)); return mx > 0 ? (mx - mn) / mx : 0; }
static ImageF Rect(ImageF img, int x, int y, int w, int h, float r, float g, float b)
{
    for (int yy = y; yy < y + h; yy++) for (int xx = x; xx < x + w; xx++) { int i = (yy * img.W + xx) * 3; img.P[i] = r; img.P[i + 1] = g; img.P[i + 2] = b; }
    return img;
}
static ImageF Ramp(int w, int h, (float r, float g, float b) a, (float r, float g, float b) z, double gamma = 1)
{
    var img = new ImageF(w, h);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++)
    {
        float t = (float)Math.Pow(x / (double)(w - 1), gamma); int i = (y * w + x) * 3;
        img.P[i] = a.r + (z.r - a.r) * t; img.P[i + 1] = a.g + (z.g - a.g) * t; img.P[i + 2] = a.b + (z.b - a.b) * t;
    }
    return img;
}
static byte[] Pixels(ImageF img) { var s = img.Resize(96, 96); return s.P.Select(Srgb.ToByte).ToArray(); }

var e = Eng.Shared;
e.LoadMaskFile = Codec.LoadMask;
var o = new Eng.Options();

// test picture: a photo, or a made-up scene with skin, sky, a dark suit and a ramp
ImageF src;
string? photo = args.FirstOrDefault();
if (photo != null && Codec.Decode(photo, 1600) is ImageF ph) { src = ph; Info("test photo: " + Path.GetFileName(photo)); }
else
{
    src = Ramp(1600, 1000, (0.01f, 0.01f, 0.012f), (0.95f, 0.9f, 0.85f));
    Rect(src, 300, 400, 300, 300, 0.45f, 0.28f, 0.2f);      // skin
    Rect(src, 700, 300, 300, 600, 0.01f, 0.013f, 0.07f);    // navy suit
    Rect(src, 1100, 100, 400, 300, 0.2f, 0.35f, 0.7f);      // sky
    Info("test photo: made-up scene");
}
var basePx = Pixels(e.Output(src, new DevelopSettings(), o));

// ── every built-in preset changes the picture, quickly
{
    int changed = 0; (string n, double ms) slowest = ("", 0);
    foreach (var p in Presets.Builtin)
    {
        var st = SettingsJson.ApplyLook(p.Dict, new DevelopSettings());
        var sw = Stopwatch.StartNew();
        var px = Pixels(e.Output(src, st, o));
        double ms = sw.Elapsed.TotalMilliseconds;
        if (ms > slowest.ms) slowest = (p.Name, ms);
        if (!px.SequenceEqual(basePx)) changed++; else Check($"preset {p.Id} changes the picture", false);
    }
    Check($"all {Presets.Builtin.Length} built-in presets change the picture", changed == Presets.Builtin.Length);
    lines.Add($"TIME slowest preset render ({slowest.n}): {slowest.ms:0.0} ms (limit 3000)"); Console.WriteLine(lines[^1]);
    if (slowest.ms > 3000) { fails++; Check("preset render speed", false); }
    var tops = Presets.Builtin.Select(p => Presets.Split(p.Folder).top).ToHashSet();
    Check("preset categories: Wedding, Event, Photo Shoot, Video Shoot, Essentials", new[] { "Wedding", "Event", "Photo Shoot", "Video Shoot", "Essentials" }.All(tops.Contains), string.Join(", ", tops.OrderBy(x => x)));
}

// ── navy suit stays navy under every preset (in gamut, and RAW-style out of gamut)
{
    (string n, double grow) worst = ("", 0);
    foreach (var (n, ni) in new[] { (0.010f, 0.013f, 0.070f), (-0.006f, 0.010f, 0.085f) }.Select((v, i) => (v, i)))
    {
        var navy = ImageF.Solid(64, 64, n.Item1, n.Item2, n.Item3);
        double s0 = SatOf(e.Developed(navy, new DevelopSettings(), o).Average(24, 24, 40, 40));
        foreach (var p in Presets.Builtin.Where(p => !p.Folder.Contains("Effects")))
        {
            var c = e.Developed(navy, SettingsJson.ApplyLook(p.Dict, new DevelopSettings()), o).Average(24, 24, 40, 40);
            double grow = SatOf(c) - s0;
            if (grow > worst.grow) worst = ($"{p.Name} (navy {ni + 1})", grow);
            if (Math.Min(c.r, Math.Min(c.g, c.b)) < -0.001) Check($"no negative colour after {p.Name}", false);
        }
    }
    Check("navy suit stays navy under every preset", worst.grow < 0.12, worst.grow > 0 ? $"most: {worst.n} +{worst.grow:0.00}" : "");
}

// ── shadows / highlights: no halo at an edge
{
    var scene = Rect(ImageF.Solid(1000, 600, 0.02f, 0.02f, 0.02f), 500, 0, 500, 600, 0.5f, 0.5f, 0.5f);
    var st = new DevelopSettings { shadows = 100, highlights = -60 };
    var outImg = e.Developed(scene, st, o);
    double Y(int x) => Lum(outImg.Average(x - 4, 296, x + 4, 304));
    double dn = Y(490), df = Y(100), bn = Y(510), bf = Y(900);
    Check("shadows lift the dark side", df > 0.03, $"{df:0.000}");
    Check("shadows / highlights leave no halo at edges", Math.Abs(dn - df) < 0.25 * df && Math.Abs(bn - bf) < 0.08 * bf, $"dark {dn:0.000}/{df:0.000} bright {bn:0.000}/{bf:0.000}");
    var lifted = Lum(e.Developed(ImageF.Solid(1000, 600, 0.02f, 0.02f, 0.02f), new DevelopSettings { shadows = 40 }, o).Average(296, 296, 304, 304));
    Check("shadows +40 lifts gently (no grey wash)", lifted > 0.02 && lifted < 0.12, $"0.020 → {lifted:0.000}");
}

// ── Balance Tone
{
    var ramp = Ramp(1200, 800, (0, 0, 0), (1.8f, 1.7f, 1.6f));
    var st = new DevelopSettings { exposure = 0.5 };
    var before = e.MeasureTone(ramp, st, new());
    var rep = Time("Balance Tone, one photo", 3000, () => e.BalanceTone(ramp, st, new()));
    var after = e.MeasureTone(ramp, rep.Settings, new());
    Check("Balance Tone recovers blown highlights", after.ClipHigh < before.ClipHigh * 0.6, $"clipped {before.ClipHigh * 100:0.0}% → {after.ClipHigh * 100:0.0}% ({string.Join(", ", rep.Notes)})");
    var deep = Ramp(1200, 800, (0, 0, 0), (1.8f, 1.7f, 1.6f), 3);
    var dark = new DevelopSettings { exposure = -2.5 };
    var d0 = e.MeasureTone(deep, dark, new());
    var drep = e.BalanceTone(deep, dark, new());
    var d1 = e.MeasureTone(deep, drep.Settings, new());
    Check("Balance Tone opens crushed shadows", d1.Crushed < d0.Crushed && drep.Settings.shadows > 0, $"black {d0.Crushed * 100:0.0}% → {d1.Crushed * 100:0.0}% ({string.Join(", ", drep.Notes)})");
    var again = e.BalanceTone(ramp, rep.Settings, new());
    Check("Balance Tone is stable", Math.Abs(again.Settings.highlights - rep.Settings.highlights) <= 20 && Math.Abs(again.Settings.shadows - rep.Settings.shadows) <= 20);
    var real = Time("Balance Tone on the test photo", 4000, () => e.BalanceTone(src, new DevelopSettings()));
    Info("Balance Tone on the test photo: " + (real.Notes.Count == 0 ? "already clean" : string.Join(", ", real.Notes)));
    var auto = Time("Auto Tone", 5000, () => e.AutoTone(src, new DevelopSettings()));
    var ast = e.MeasureTone(src.Fit(1000), auto, new());
    Check("Auto Tone result is clean (little clipping)", ast.ClipHigh < 0.02 && ast.Crushed < 0.05, $"clipped {ast.ClipHigh * 100:0.0}%, black {ast.Crushed * 100:0.0}%");
}

// ── Match look
{
    var warm = new DevelopSettings { temp = 45, curveRGB = new() { new(0, 0.14), new(1, 0.9) }, saturation = -30 };
    var rf = Eng.Profile(e.Output(src, warm, o));
    var d = Time("match a reference look", 3000, () => e.MatchLook(rf, src, new DevelopSettings()));
    var m = SettingsJson.ApplyLook(d, new DevelopSettings());
    Check("match look copies warmth and lower saturation", m.temp > 10 && m.saturation < 0, $"temp {m.temp:0} (made with 45), sat {m.saturation:0} (made with -30), black lift {m.curveRGB[0].y:0.00}, blacks {m.blacks:0}");
    var got = Eng.Profile(e.Output(src, m, o));
    double cg = got.Cast[1].r - got.Cast[1].b, cr = rf.Cast[1].r - rf.Cast[1].b;
    Check("matched photo is close to the reference", Math.Abs(got.P50 - rf.P50) < 0.05 && Math.Abs(got.P01 - rf.P01) < 0.04 && Math.Abs(cg - cr) < 0.02 && Math.Abs(got.Chroma / Math.Max(0.005, rf.Chroma) - 1) < 0.15,
        $"mid {got.P50:0.00} vs {rf.P50:0.00}, black {got.P01:0.00} vs {rf.P01:0.00}, warm {cg:0.000} vs {cr:0.000}, colour {got.Chroma:0.000} vs {rf.Chroma:0.000}");
}

// ── kelvin
{
    double t = WBPreset.Temp(6500, 5500);
    Check("kelvin → Temp: 6500 K on a 5500 K photo is warmer", t > 0 && Math.Abs(WBPreset.KelvinFor(t, 5500) - 6500) < 150, $"temp {t:0}");
}

// ── geometry: crop, straighten, flip
{
    var s = new DevelopSettings { crop = new CropRect { x = 0.1, y = 0.2, w = 0.5, h = 0.5 } };
    var g = new Geometry(s, 1600, 1000);
    Check("crop gives the right size", g.OutSize == (800, 500), $"{g.OutSize}");
    var p = g.SrcToOut(new PointD(0.1, 0.2));
    Check("crop maps the corner to 0,0", Math.Abs(p.X) < 1e-6 && Math.Abs(p.Y) < 1e-6, $"{p.X:0.000},{p.Y:0.000}");
    var back = g.OutToSrc(new PointD(0.5, 0.5));
    Check("crop centre round-trips", Math.Abs(back.X - 0.35) < 1e-6 && Math.Abs(back.Y - 0.45) < 1e-6);
    var outImg = e.Output(src, s, o);
    var expect = src.Average(160 + 395, 200 + 245, 160 + 405, 200 + 255);
    var seen = e.Output(src, new DevelopSettings { sharpenAmount = 0, crop = s.crop }, o).Average(395, 245, 405, 255);
    var plain = e.Output(src, new DevelopSettings { sharpenAmount = 0 }, o).Average(160 + 395, 200 + 245, 160 + 405, 200 + 255);
    Check("crop shows the right part of the photo", Math.Abs(Lum(seen) - Lum(plain)) < 0.01, $"{Lum(seen):0.000} vs {Lum(plain):0.000}");
    var r = new Geometry(new DevelopSettings { angle = 10 }, 1600, 1000);
    var corner = r.OutToSrc(new PointD(0, 0));
    Check("straighten fills the frame (no empty corners)", corner.X >= -1e-6 && corner.X <= 1 && corner.Y >= -1e-6 && corner.Y <= 1, $"{corner.X:0.000},{corner.Y:0.000}");
    var f = e.Output(src, new DevelopSettings { flipH = true, sharpenAmount = 0 }, o);
    var nf = e.Output(src, new DevelopSettings { sharpenAmount = 0 }, o);
    Check("flip mirrors the photo", Math.Abs(Lum(f.Average(10, 500, 20, 510)) - Lum(nf.Average(1580, 500, 1590, 510))) < 0.01);
}

// ── masks: radial, linear, brush, range, local adjustment
{
    var flat = ImageF.Solid(400, 300, 0.18f, 0.18f, 0.18f);
    var m = new Mask { kind = MaskKind.Radial, cx = 0.5, cy = 0.5, rx = 0.2, ry = 0.2, feather = 20, adj = new LocalAdjust { exposure = 1 } };
    var mk = e.Mask(m, flat, null)!;
    Check("radial mask: inside 1, outside 0", mk.P[150 * 400 + 200] > 0.99 && mk.P[10 * 400 + 10] < 0.01);
    var lin = e.Mask(new Mask { kind = MaskKind.Linear, x0 = 0.5, y0 = 0.0, x1 = 0.5, y1 = 1.0 }, flat, null)!;
    Check("linear mask runs from the first point to the second", lin.P[5 * 400 + 200] > 0.9 && lin.P[295 * 400 + 200] < 0.1);
    var brush = e.Mask(new Mask { kind = MaskKind.Brush, feather = 0, dabs = new() { new BrushDab { x = 0.25, y = 0.5, r = 0.05, flow = 1 } } }, flat, null)!;
    Check("brush mask paints where the dab is", brush.P[150 * 400 + 100] > 0.8 && brush.P[150 * 400 + 300] < 0.01);
    var st = new DevelopSettings { sharpenAmount = 0, masks = new() { m } };
    var res = e.Output(flat, st, o);
    Check("local exposure brightens only inside the mask", Lum(res.Average(195, 145, 205, 155)) > 0.3 && Math.Abs(Lum(res.Average(5, 5, 15, 15)) - 0.18) < 0.01);
    var two = Rect(ImageF.Solid(400, 300, 0.02f, 0.02f, 0.02f), 200, 0, 200, 300, 0.6f, 0.6f, 0.6f);
    var lm = e.Mask(new Mask { kind = MaskKind.Luminance, range = new RangeRefine { lo = 50, hi = 100, smooth = 10 } }, two, null)!;
    Check("luminance range selects the bright half", lm.P[150 * 400 + 300] > 0.9 && lm.P[150 * 400 + 50] < 0.1);
}

// ── file round trip: JPEG, PNG, 16-bit TIFF
{
    var dir = Path.Combine(Path.GetTempPath(), "bildfang-test-" + Environment.ProcessId);
    Directory.CreateDirectory(dir);
    var small = src.Fit(800);
    var jpg = Path.Combine(dir, "a.jpg"); File.WriteAllBytes(jpg, Codec.EncodeJpeg(small, 92));
    var back = Codec.Decode(jpg);
    Check("JPEG writes and reads back", back != null && back.W == small.W && Math.Abs(Lum(back.Average(0, 0, back.W, back.H)) - Lum(small.Average(0, 0, small.W, small.H))) < 0.01);
    var png = Path.Combine(dir, "a.png"); File.WriteAllBytes(png, Codec.EncodePng(small));
    Check("PNG writes and reads back", Codec.Decode(png)?.W == small.W);
    var tif = Codec.EncodeTiff16(small, "Shot by Haris");
    Check("16-bit TIFF has the right size", tif.Length > small.W * small.H * 6 && tif[0] == 'I' && tif[2] == 42);
    var info = Codec.Info(jpg);
    Check("photo size is read without decoding", info.Width == small.W && info.Height == small.H, $"{info.Width}x{info.Height}");
    var mpath = Path.Combine(dir, "m.png");
    Codec.SaveMask(new Plane(64, 32, 0.5f), mpath);
    var ml = Codec.LoadMask(mpath);
    Check("mask PNG round trip", ml != null && ml.W == 64 && Math.Abs(ml.P[100] - 0.5f) < 0.01);
    Directory.Delete(dir, true);
}

// ── Lightroom preset import
{
    var xmp = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
     <rdf:Description xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:Exposure2012="+0.50" crs:Contrast2012="-12"
      crs:HueAdjustmentOrange="-8" crs:SaturationAdjustmentBlue="-20" crs:SplitToningShadowHue="210" crs:SplitToningShadowSaturation="15" crs:ConvertToGrayscale="False">
      <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">Test XMP Look</rdf:li></rdf:Alt></crs:Name>
      <crs:Group><rdf:Alt><rdf:li xml:lang="x-default">Test Pack</rdf:li></rdf:Alt></crs:Group>
      <crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 20</rdf:li><rdf:li>128, 128</rdf:li><rdf:li>255, 240</rdf:li></rdf:Seq></crs:ToneCurvePV2012>
     </rdf:Description></rdf:RDF></x:xmpmeta>
    """;
    var x = PresetImport.Parse(xmp, "x", false);
    var xs = x == null ? null : SettingsJson.Apply(x.Dict, new DevelopSettings());
    Check("Lightroom .xmp preset is read", x?.Name == "Test XMP Look" && x.Group == "Test Pack" && xs!.exposure == 0.5 && xs.contrast == -12
        && xs.hsl.hue[1] == -8 && xs.hsl.sat[5] == -20 && xs.grading.shadows.hue == 210 && xs.curveRGB.Count == 3);
    var lua = """
    s = { id = "X", internalName = "Lua Look", title = "Lua Look", type = "Develop",
      value = { settings = { Clarity2012 = 15, IncrementalTemperature = 12, Vibrance = 20,
        ToneCurvePV2012 = { 0, 0, 128, 140, 255, 255, }, }, uuid = "X", }, version = 0, }
    """;
    var l = PresetImport.Parse(lua, "y", true);
    var ls = l == null ? null : SettingsJson.Apply(l.Dict, new DevelopSettings());
    Check("Lightroom .lrtemplate preset is read", l?.Name == "Lua Look" && ls!.clarity == 15 && ls.temp == 12 && ls.vibrance == 20 && ls.curveRGB.Count == 3);
    var zdir = Path.Combine(Path.GetTempPath(), "bildfang-zip-" + Environment.ProcessId);
    Directory.CreateDirectory(zdir);
    var zp = Path.Combine(zdir, "Pack.zip");
    using (var z = System.IO.Compression.ZipFile.Open(zp, System.IO.Compression.ZipArchiveMode.Create))
    {
        using (var w = new StreamWriter(z.CreateEntry("Wedding Pack/One.xmp").Open())) w.Write(xmp.Replace("Test XMP Look", "One"));
        using (var w = new StreamWriter(z.CreateEntry("Wedding Pack/Two.lrtemplate").Open())) w.Write(lua);
        using (var w = new StreamWriter(z.CreateEntry("__MACOSX/._One.xmp").Open())) w.Write("junk");
    }
    var outz = PresetImport.Load(new[] { zp });
    Check("a .zip of presets installs every preset in it", outz.Presets.Count == 2 && outz.Presets.Any(p => p.Name == "One"), $"{outz.Presets.Count} found, {outz.Skipped.Count} skipped");
    Directory.Delete(zdir, true);
}

// ── library: import, rate, virtual copy, reload, remove
{
    var root = Path.Combine(Path.GetTempPath(), "bildfang-lib-" + Environment.ProcessId);
    var inbox = Path.Combine(root + "-in");
    Directory.CreateDirectory(inbox);
    File.WriteAllBytes(Path.Combine(inbox, "one.jpg"), Codec.EncodeJpeg(src.Fit(600), 90));
    File.WriteAllBytes(Path.Combine(inbox, "two.jpg"), Codec.EncodeJpeg(src.Fit(500), 90));
    var lib = new Library(root);
    var (added, skipped, failed) = lib.Import(new[] { inbox });
    Check("import copies photos into the library", added.Count == 2 && failed == 0 && lib.Photos.All(p => File.Exists(lib.PathFor(p))), $"{added.Count} added, {failed} failed");
    var again = lib.Import(new[] { inbox });
    Check("importing the same photos again skips them", again.added.Count == 0 && again.skipped == 2);
    lib.Update(added[0], p => { p.rating = 4; p.settings.exposure = 0.7; });
    var vc = lib.VirtualCopy(added[0]);
    lib.SaveNow();
    var re = new Library(root);
    Check("catalog saves and loads (rating, edit, virtual copy)", re.Photo(added[0])?.rating == 4 && re.Photo(added[0])?.settings.exposure == 0.7 && re.Photo(vc)?.virtualCopy != null && re.Photos.Count == 3);
    Check("unsafe catalog paths never leave the library", !Library.IsSafeRelativePath("../x.jpg") && !Library.IsSafeRelativePath("C:/x.jpg") && !Library.IsSafeRelativePath("a\\b.jpg") && Library.IsSafeRelativePath("2024/05-01/a.jpg"));
    {   // client proofing gallery: page data, code round trip, picks come back as flags + collection
        var order = re.Photos.Select(p => p.id).ToList();
        var g = Proofing.Remember(re, "Mehndi <Night>", order);
        var page = Proofing.Page(g.id, "Mehndi </script> Night", "Studio", order.Select((_, i) => $"photos/{i + 1:000}.jpg").ToList());
        Check("proofing page carries its data safely", page.Contains("\"photos/001.jpg\"") && page.Contains(g.id) && !page.Contains("Mehndi </script>") && page.Contains("/*END*/"));
        var parsed = Proofing.Parse("hi!\nMy selection: 2 photos\n[BILDFANG-PICKS|" + g.id + "|Ayesha|1,3-3]\nthanks");
        Check("client selection code is read back", parsed.Count == 1 && parsed[0].Who == "Ayesha" && parsed[0].Numbers.SequenceEqual(new[] { 1, 3 }));
        Check("number ranges are written compactly", Proofing.Ranges(new[] { 1, 2, 3, 5, 7, 8 }) == "1-3,5,7,8");
        var res = Proofing.Apply(re, "[BILDFANG-PICKS|" + g.id + "|Ayesha|1,3,9]");
        var col = res[0].Collection;
        Check("client picks become Picks and a collection", res[0].Found == 2 && res[0].Missing == 1 && re.Photo(order[0])!.flag == 1 && re.Photo(order[2])!.flag == 1 && col != null && col.photoIDs.Count == 2 && col.name.Contains("Ayesha"),
            $"{res[0].Found} found, {res[0].Missing} missing");
        Check("unknown gallery codes are reported, not guessed", Proofing.Apply(re, "[BILDFANG-PICKS|nope|x|1]")[0].Collection == null);
    }
    re.Remove(new HashSet<string> { added[1] }, true);
    Check("remove deletes the photo and its file", re.Photo(added[1]) == null && re.Photos.Count == 2);
    Directory.Delete(root, true); Directory.Delete(inbox, true);
}

// ── library: add without copying (photos stay on a NAS / external disk)
{
    var root = Path.Combine(Path.GetTempPath(), "bildfang-link-" + Environment.ProcessId);
    var nas = Path.Combine(root + "-nas", "Waleema", "ARW");
    Directory.CreateDirectory(nas);
    File.WriteAllBytes(Path.Combine(nas, "nas-one.jpg"), Codec.EncodeJpeg(src.Fit(700), 90));
    File.WriteAllBytes(Path.Combine(nas, "nas-two.jpg"), Codec.EncodeJpeg(src.Fit(650), 90));
    var lib = new Library(root);
    var (added, _, failed) = lib.Import(new[] { nas }, copy: false);
    int copied = Directory.Exists(lib.Originals) ? Directory.GetFiles(lib.Originals, "*", SearchOption.AllDirectories).Length : 0;
    Check("add without copying: photos are added, nothing copied", added.Count == 2 && failed == 0 && copied == 0, $"{added.Count} added, {copied} files in Originals");
    var p1 = lib.Photo(added[0])!;
    Check("linked photo opens from where it is", p1.linked != null && lib.PathFor(p1) == p1.linked && Codec.Decode(lib.PathFor(p1), 400) != null && lib.IsAvailable(p1));
    lib.Update(added[0], p => p.settings.exposure = 0.5); lib.SaveNow();
    var re = new Library(root); var r1 = re.Photo(added[0])!;
    Check("linked photo survives a reload with its edit", r1.linked == p1.linked && r1.settings.exposure == 0.5);
    var vc = re.VirtualCopy(added[0]);
    Check("virtual copy of a linked photo points to the same file", re.PathFor(re.Photo(vc!)!) == p1.linked);
    var moved = p1.linked + ".away"; File.Move(p1.linked!, moved);
    Check("a disconnected NAS shows the photo as missing (no crash)", !re.IsAvailable(r1) && Codec.Decode(re.PathFor(r1), 400) == null);
    File.Move(moved, p1.linked!);
    re.Remove(re.Photos.Select(p => p.id).ToHashSet(), true);
    Check("remove never deletes the photographer's own files", File.Exists(p1.linked) && File.Exists(Path.Combine(nas, "nas-two.jpg")) && re.Photos.Count == 0);
    Check("unsafe linked paths are refused", Library.LinkedPath("relative/x.jpg") == null && Library.LinkedPath(Path.Combine(nas, "..", "x.jpg")) == null && Library.LinkedPath(p1.linked!) != null);
    Directory.Delete(root, true); Directory.Delete(root + "-nas", true);
}

// ── AI culling: blur, burst grouping, best of a burst
{
    var dir = Path.Combine(Path.GetTempPath(), "bildfang-cull-" + Environment.ProcessId);
    Directory.CreateDirectory(dir);
    // a detailed scene (checks + ramp), a blurred copy, a shifted burst frame and a different scene
    var sharpImg = src.Fit(1000).Clone();
    for (int y = 0; y < sharpImg.H; y++) for (int x = 0; x < sharpImg.W; x++) if (((x / 6) + (y / 6)) % 2 == 0 && y > sharpImg.H / 2) { int i = (y * sharpImg.W + x) * 3; sharpImg.P[i] *= 0.4f; sharpImg.P[i + 1] *= 0.4f; sharpImg.P[i + 2] *= 0.4f; }
    var blurImg = Filters.Blur(sharpImg, 6);
    var burst2 = sharpImg.Crop(4, 2, sharpImg.W, sharpImg.H);
    var other = Ramp(1000, 625, (0.4f, 0.05f, 0.05f), (0.05f, 0.05f, 0.4f));
    for (int y = 0; y < other.H; y++) for (int x = 0; x < other.W; x++) if (((x / 9) + (y / 9)) % 2 == 0 && y < other.H / 2) { int i = (y * other.W + x) * 3; other.P[i] += 0.3f; }
    var t0 = new DateTime(2025, 1, 1, 12, 0, 0, DateTimeKind.Utc);
    var files = new (string name, ImageF img, DateTime t)[] { ("a.jpg", sharpImg, t0), ("b.jpg", burst2, t0.AddSeconds(1)), ("c.jpg", blurImg, t0.AddSeconds(2)), ("d.jpg", other, t0.AddSeconds(60)) };
    var raws = new List<Culler.Raw>();
    foreach (var f in files) { var pth = Path.Combine(dir, f.name); File.WriteAllBytes(pth, Codec.EncodeJpeg(f.img, 92)); raws.Add(Culler.Analyze(pth, f.t)!); }
    var res = Time("analyse and cull 4 photos", 4000, () => Culler.Finish(raws, 1));
    Info($"distances: burst {Culler.Distance(raws[0].Print, raws[1].Print):0.000}, blurred {Culler.Distance(raws[0].Print, raws[2].Print):0.000}, other scene {Culler.Distance(raws[0].Print, raws[3].Print):0.000}");
    Check("blurry photo is found", res[2].issues.Contains("blur") && !res[0].issues.Contains("blur"), $"sharpness {res[0].sharpness:0} vs {res[2].sharpness:0}");
    Check("burst frames are grouped, the other scene is not", res[0].group > 0 && res[0].group == res[1].group && res[3].group != res[0].group);
    Check("the best of the burst is a sharp frame", (res[0].best || res[1].best) && !res[2].best);
    var dec = Culler.Decision(res[2], new CullOptions());
    Check("blurry photo is rejected", dec.flag == -1);
    // closed eyes: a couple's kiss / forehead pose is kept, a blink next to an open-eyed frame is not
    {
        Culler.Raw R(int faces, int closed, DateTime t, float[]? print) => new() { Info = new CullInfo { sharpness = 900, subjectSharpness = 900, brightness = 0.5, p05 = 0.1, p50 = 0.45, p95 = 0.9, faces = faces, eyesClosed = closed, faceQuality = 0.8 }, Print = print, Date = t };
        var pr = raws[0].Print; var far = raws[3].Print;
        var pose = Culler.Finish(new List<Culler.Raw> { R(2, 2, t0, pr) }, 1)[0];
        Check("couple with eyes closed on purpose (kiss, foreheads) is not called a blink", !pose.issues.Contains("eyes") && Culler.Decision(pose, new CullOptions()).flag != -1);
        var burst = Culler.Finish(new List<Culler.Raw> { R(2, 2, t0, pr), R(2, 0, t0.AddSeconds(1), pr) }, 1);
        Check("same moment with eyes open next to it: the closed frame is a blink", burst[0].issues.Contains("eyes") && !burst[1].issues.Contains("eyes"));
        var group = Culler.Finish(new List<Culler.Raw> { R(4, 2, t0, far) }, 1)[0];
        Check("group photo with half the eyes shut is still a blink", group.issues.Contains("eyes"));
    }
    Directory.Delete(dir, true);
}

// ── activation: the keys are found in a pasted email
{
    var rnd = new Random(7); var bytes = new byte[82]; rnd.NextBytes(bytes);
    var lic = Frameline.Licensing.License.Group(Frameline.Licensing.License.Base32(bytes), 6);
    // an email client may wrap the long key after any dash
    var wrapped = string.Join("-\n", lic.Split('-').Chunk(7).Select(c => string.Join("-", c)));
    var mail = "Hi Ali,\n\nThank you for buying Bildfang.\nYour Computer ID: TY02-B2NR-VJ1K-ZJQY\n\nProduct key:\nbild 7q4km-abcde-fghjk-mnpqr\n\nLicense key:\n" + wrapped + "\n\nRegards, Haris";
    var (p, l) = Frameline.Licensing.License.ExtractKeys(mail);
    Check("product key is found in a pasted email", p == "BILD-7Q4KM-ABCDE-FGHJK-MNPQR", p ?? "none");
    Check("license key is found in a pasted email, even wrapped", l == lic);
    var (p2, l2) = Frameline.Licensing.License.ExtractKeys("Computer ID: TY02-B2NR-VJ1K-ZJQY");
    Check("a Computer ID alone is not taken for a key", p2 == null && l2 == null);
    Check("just the license key on its own is found", Frameline.Licensing.License.ExtractKeys(lic).license == lic);

    // one email for two computers (Studio): each computer picks the key made for it
    using var ec = System.Security.Cryptography.ECDsa.Create(System.Security.Cryptography.ECCurve.NamedCurves.nistP256);
    var pp = ec.ExportParameters(false);
    var pub = Convert.ToBase64String(new byte[] { 4 }.Concat(pp.Q.X!).Concat(pp.Q.Y!).ToArray());
    const string prod = "BILD-7Q4KM-ABCDE-FGHJK-MNPQR";
    var hash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes("FRAMELINE-PRODUCT-v1|" + prod))).ToLowerInvariant();
    string Make(byte[] machine)
    {
        var payload = new byte[18]; payload[0] = 1; payload[4] = 9; payload[7] = 3; machine.CopyTo(payload, 8);
        var msg = System.Text.Encoding.UTF8.GetBytes("FRAMELINE-LICENSE-v1|" + prod + "|").Concat(payload).ToArray();
        var sig = ec.SignData(msg, System.Security.Cryptography.HashAlgorithmName.SHA256, System.Security.Cryptography.DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        return Frameline.Licensing.License.Group(Frameline.Licensing.License.Base32(payload.Concat(sig).ToArray()), 6);
    }
    var m1 = Frameline.Licensing.License.MachineHash("PC-ONE"); var m2 = Frameline.Licensing.License.MachineHash("PC-TWO");
    var k1 = Make(m1); var k2 = Make(m2);
    var both = $"Product key: {prod}\n\nComputer 1 licence key:\n{k1}\n\nComputer 2 licence key:\n{k2}\n";
    bool For(byte[] m, string pk, string lk) => Frameline.Licensing.License.Check(pk, lk, m, 2, DateTime.UtcNow, pub, hash).state == Frameline.Licensing.LicenseState.Valid;
    var got1 = Frameline.Licensing.License.ExtractKeys(both, (pk, lk) => For(m1, pk, lk));
    var got2 = Frameline.Licensing.License.ExtractKeys(both, (pk, lk) => For(m2, pk, lk));
    Check("with two keys in one email, each computer takes its own", got1.license == k1 && got2.license == k2 && For(m2, got2.product!, got2.license!));
}

// ── free trial: 7 days, kept in several places, sealed to this computer
{
    var mine = Frameline.Licensing.License.MachineHash("PC-ONE");
    var other = Frameline.Licensing.License.MachineHash("PC-TWO");
    var store = new Dictionary<string, string?>();
    var slots = new[] { "reg", "roam", "local" }.Select(n => (Frameline.Licensing.Trial.ISlot)new MemSlot(store, n)).ToList();
    var day0 = new DateTime(2026, 12, 8, 10, 0, 0, DateTimeKind.Utc);
    Frameline.Licensing.TrialStatus T(int day, byte[]? m = null) => Frameline.Licensing.Trial.Check(slots, m ?? mine, day0.AddDays(day));
    var t0 = T(0);
    Check("first start: trial runs, 7 days left", t0.Phase == Frameline.Licensing.TrialPhase.Active && t0.DaysLeft == 7);
    Check("the trial record is written in every place", store.Count == 3 && store.Values.All(v => v == store["reg"]));
    Check("after 3 days: 4 days left", T(3).DaysLeft == 4);
    Check("7th day (the last): 1 day left", T(6) is { Phase: Frameline.Licensing.TrialPhase.Active, DaysLeft: 1 });
    Check("8th day: the trial has ended", T(7).Phase == Frameline.Licensing.TrialPhase.Ended);
    store.Clear(); T(0); T(4);
    Check("setting the clock back ends the trial", T(1) is { Phase: Frameline.Licensing.TrialPhase.Ended, ClockBack: true });
    store.Clear(); T(0); store["roam"] = null; store["local"] = null;
    Check("deleting two of the three copies does not restart the trial", T(7).Phase == Frameline.Licensing.TrialPhase.Ended);
    store.Clear(); T(0); var rec = store["reg"]!;
    foreach (var k in store.Keys.ToList()) store[k] = rec.Replace(".", ".9", StringComparison.Ordinal).Substring(0, rec.Length);
    Check("an edited record does not give a new trial", T(1).Phase == Frameline.Licensing.TrialPhase.Ended);
    store.Clear(); T(0, other);
    Check("a record copied from another computer does not give a new trial", T(1).Phase == Frameline.Licensing.TrialPhase.Ended);
    store.Clear(); T(0); var early = store["reg"]; store.Clear(); T(5); store["local"] = early;
    Check("the earliest start found wins", T(5).DaysLeft == 2);
}

// ── multi-camera sync ──
{
    Check("time offsets are read: +1:02:03, -0:00:30, 90, -5m", CameraSync.ParseShift("+1:02:03") == 3723 && CameraSync.ParseShift("-0:00:30") == -30 && CameraSync.ParseShift("90") == 90 && CameraSync.ParseShift("-5m") == -300 && CameraSync.ParseShift("abc") == null);
    var t0 = new DateTime(2026, 12, 8, 14, 0, 0, DateTimeKind.Utc);
    var a = new Photo { captured = t0 }; var b = new Photo { captured = t0.AddMinutes(-62).AddSeconds(5) };
    var shift = CameraSync.ShiftFromPair(a, b);
    CameraSync.SetShift(b, shift);
    Check("two photos of the same moment line the clocks up", Math.Abs((b.captured - a.captured).TotalSeconds) < 0.5, CameraSync.FormatShift(shift));
    CameraSync.SetShift(b, shift); CameraSync.SetShift(b, 0);
    Check("setting the shift again does not add up, and 0 undoes it", Math.Abs((b.captured - t0.AddMinutes(-62).AddSeconds(5)).TotalSeconds) < 0.5);
    // camera B renders bluer and darker than camera A
    var scene = Ramp(400, 260, (0.02f, 0.02f, 0.02f), (0.7f, 0.65f, 0.6f));
    var camB = scene.Clone(); for (int i = 0; i < camB.P.Length; i += 3) { camB.P[i] *= 0.6f; camB.P[i + 1] *= 0.7f; camB.P[i + 2] *= 0.85f; }
    var sa = CameraSync.Measure(new[] { scene }); var sb = CameraSync.Measure(new[] { camB });
    ImageF Fix((double temp, double tint, double exposure, double saturation) q) => e.Output(camB, new DevelopSettings { temp = q.temp, tint = q.tint, exposure = q.exposure, saturation = q.saturation }, new Eng.Options { FullScale = 1 });
    var d = CameraSync.Solve(sa, sb, q => CameraSync.Measure(new[] { Fix(q) }));
    var fixedB = Fix(d);
    var sf = CameraSync.Measure(new[] { fixedB });
    double Gap(CameraSync.Stats s) => Math.Abs(Math.Log(s.B / s.R) - Math.Log(sa.B / sa.R)) + Math.Abs(Math.Log(s.G / Math.Sqrt(s.R * s.B)) - Math.Log(sa.G / Math.Sqrt(sa.R * sa.B)));
    double before = Gap(sb), after = Gap(sf);
    Check("colour match: the second camera gets warmer and brighter, close to the first", d.temp > 0 && d.exposure > 0 && after < before * 0.4 && Math.Abs(Math.Log(sf.Lum / sa.Lum)) < 0.25,
        $"temp {d.temp:+0;-0}, tint {d.tint:+0;-0}, exp {d.exposure:+0.00}, sat {d.saturation:+0;-0}; cast gap {before:0.000} → {after:0.000}, lum {sb.Lum:0.000}→{sf.Lum:0.000} (ref {sa.Lum:0.000})");
}

// ── social sizes ──
{
    var land = Ramp(3000, 2000, (0.1f, 0.2f, 0.3f), (0.9f, 0.8f, 0.7f));
    var sizes = new[] { (1, 1080, 1350), (2, 1080, 1920), (3, 1080, 1080), (4, 1080, 566) };
    bool allOk = true;
    foreach (var (id, w, h) in sizes) foreach (var fit in new[] { 0, 1, 2 }) { var f = Social.Frame(land, id, fit); allOk &= f.W == w && f.H == h; }
    Check("Instagram sizes come out at exactly 1080×1350, 1080×1920, 1080×1080, 1080×566", allOk);
    var white = Social.Frame(land, 1, 2);
    var top = white.Average(0, 0, 1080, 40);
    Check("whole photo with white border: border is white, photo in the middle", top.r > 0.95 && top.g > 0.95 && Math.Abs(white.Average(500, 640, 580, 710).r - land.Average(1460, 960, 1540, 1040).r) < 0.05);
    var blur = Social.Frame(land, 2, 1);
    Check("blurred border is darker than the photo", blur.Average(0, 0, 1080, 100).g < land.Average(0, 0, 3000, 2000).g);
}

// ── night mode (noise measured, noise reduction set to match) ──
{
    var rnd = new Random(7);
    ImageF Noisy(double sigma)
    {
        var im = Ramp(1200, 800, (0.01f, 0.012f, 0.02f), (0.09f, 0.08f, 0.07f));
        for (int i = 0; i < im.P.Length; i += 3)
        {
            double n = 0; for (int k = 0; k < 12; k++) n += rnd.NextDouble(); n = (n - 6) * sigma;
            for (int c = 0; c < 3; c++) { float gm = Srgb.EncodeF(im.P[i + c]); im.P[i + c] = Srgb.DecodeF(Math.Clamp(gm + (float)n, 0f, 1f)); }
        }
        return im;
    }
    double clean = Night.Noise(Noisy(0)), mid = Night.Noise(Noisy(0.01)), high = Night.Noise(Noisy(0.03));
    Check("noise is measured", clean < 0.002 && Math.Abs(mid - 0.01) < 0.004 && Math.Abs(high - 0.03) < 0.008, $"clean {clean:0.0000}, 0.01 → {mid:0.0000}, 0.03 → {high:0.0000}");
    var eng = Eng.Shared;
    var r1 = Night.Apply(eng, Noisy(0.03), new DevelopSettings(), 1200, 0);
    var r0 = Night.Apply(eng, Noisy(0), new DevelopSettings(), 1200, 0);
    Check("night mode: noisy dark photo gets strong noise reduction and Auto Tone, clean one little", r1.Settings.nrLuminance >= 30 && r1.Settings.exposure > 0 && r0.Settings.nrLuminance <= 10, $"{r1.Note} | {r0.Note}");
    var before = Noisy(0.03); var after = eng.Output(before, r1.Settings, new Eng.Options());
    double nb = Night.Noise(eng.Output(before, new DevelopSettings { exposure = r1.Settings.exposure }, new Eng.Options())), na = Night.Noise(after);
    Check("night mode lowers visible noise", na < nb * 0.6, $"{nb:0.0000} → {na:0.0000}");
    if (Environment.GetEnvironmentVariable("BILDFANG_AI_PHOTOS") is { } nd && Directory.Exists(nd))
        foreach (var f in Directory.GetFiles(nd, "w*.jpg").OrderBy(x => x).Take(6))
        {
            var full = Codec.Decode(f)!; var r = Night.Apply(eng, full, new DevelopSettings(), full.Long, 0);
            Console.WriteLine($"INFO night {Path.GetFileName(f)} {full.W}×{full.H}: {r.Note} (σ {r.Noise:0.0000})");
        }
}

// ── update check (only on click; just reads a public file) ──
{
    var j = "{\"windows\":{\"version\":\"1.10.0\",\"download\":\"https://example.com/x.exe\"},\"mac\":{\"version\":\"1.6\",\"download\":\"http://bad\"},\"notes\":\"n\"}";
    var w = UpdateCheck.Parse(j, "windows", "1.9.3"); var m = UpdateCheck.Parse(j, "mac", "1.6.0");
    Check("update check compares versions and keeps only https links", w is { Newer: true, Download: "https://example.com/x.exe" } && m is { Newer: false, Download: "" }
        && UpdateCheck.Compare("1.6", "1.6.0") == 0 && UpdateCheck.Parse("nonsense", "mac", "1") == null);
    var repo = Path.Combine(AppContext.BaseDirectory, "../../../../../../update.json");
    { var nw = new UpdateCheck.Info("1.10", "", "", true); double now = 2_000_000_000;
      Check("automatic update check: once a day, skip a version, can be turned off",
        UpdateCheck.AutoDue(true, 0, now) && !UpdateCheck.AutoDue(true, now - 3600, now) && UpdateCheck.AutoDue(true, now - 21 * 3600, now) && !UpdateCheck.AutoDue(false, 0, now)
        && UpdateCheck.ShouldAnnounce(nw, null) && !UpdateCheck.ShouldAnnounce(nw, "1.10.0") && UpdateCheck.ShouldAnnounce(nw, "1.9") && !UpdateCheck.ShouldAnnounce(nw with { Newer = false }, null)); }
    if (File.Exists(repo)) Check("update.json in the repository is valid", UpdateCheck.Parse(File.ReadAllText(repo), "windows", "0") is { Newer: true } && UpdateCheck.Parse(File.ReadAllText(repo), "mac", "0") != null);
}

// ── album design ──
{
    var ps = new List<Photo>();
    var shapes = new[] { (6000, 4000), (4000, 6000), (4000, 6000), (6000, 4000), (6000, 4000), (4000, 6000), (6000, 4000), (6000, 4000), (4000, 6000), (6000, 2000), (6000, 4000) };
    foreach (var (w, h) in shapes) ps.Add(new Photo { width = w, height = h });
    var d = Album.AutoLayout(ps, 0, 3);
    var placed = d.spreads.SelectMany(s => s.photos).ToList();
    Check("album: every photo is placed once, in story order per spread", placed.Count == ps.Count && placed.Distinct().Count() == ps.Count
        && d.spreads.All(s => Album.Templates[s.template].Length == s.photos.Count), $"{d.spreads.Count} spreads: {string.Join(" ", d.spreads.Select(s => s.photos.Count))}");
    double worst = d.spreads.Max(s => Album.Score(s.template, s.photos.Select(id => Album.PhotoAspect(ps.First(p => p.id == id))).ToList(), d.Aspect));
    Check("album: photos keep their shape (little cropping)", worst < 0.45, $"worst {worst:0.00}; " + string.Join(" ", d.spreads.Select(s => $"t{s.template}[" + string.Join(",", s.photos.Select(id => Album.PhotoAspect(ps.First(p => p.id == id)).ToString("0.0"))) + "]")));
    var (W, H) = Album.Pixels(d, 300);
    Check("album: 12×36 spread at 300 dpi is 10800×3600", W == 10800 && H == 3600);
    bool inside = true, gutter = true;
    for (int t = 0; t < Album.Templates.Length; t++)
        foreach (var (x, y, w, h) in Album.Cells(d, t, 3600, 1200))
        {
            inside &= x >= 0 && y >= 0 && x + w <= 3600 && y + h <= 1200;
            if (t != 0) gutter &= x + w <= 1800 || x >= 1800;
        }
    Check("album: cells stay inside the page and off the fold", inside && gutter);
    var s0 = d.spreads[0];
    var img = Album.Render(d, s0, 900, 300, (id, le) => ImageF.Solid(300, 200, 0.2f, 0.4f, 0.6f));
    var edge = img.Average(0, 0, 900, 4); var mid = img.Average(440, 140, 460, 160);
    Check("album: spread renders with white margins and photos", img.W == 900 && edge.r > 0.95 && (mid.r < 0.95 || s0.photos.Count == 2), $"edge {edge.r:0.00}");
    int next = Album.NextTemplate(s0.template, s0.photos.Count);
    Check("album: another layout for the same photos", Album.Templates[next].Length == s0.photos.Count && (Album.TemplatesFor(s0.photos.Count).Count() == 1 || next != s0.template));
}

// ── on-device AI (ONNX models in the Models folder) ──
{
    var ai = Frameline.Vision.VisionAi.TryLoad();
    Check("AI models are installed next to the program", ai != null, Frameline.Vision.Models.FindDir() ?? "not found");
    if (ai != null)
    {
        var flat = ImageF.Solid(800, 533, 0.2f, 0.2f, 0.2f);
        Check("AI: no faces in an empty picture", Time("AI faces (empty)", 5000, () => ai.FindFaces(flat)).Count == 0);
        // sky: blue gradient over green grass with a dark tree
        var land = new ImageF(900, 600);
        for (int y = 0; y < 600; y++) for (int x = 0; x < 900; x++)
        {
            int i = (y * 900 + x) * 3; float t = y / 300f;
            if (y < 300) { land.P[i] = 0.10f + 0.25f * t; land.P[i + 1] = 0.25f + 0.25f * t; land.P[i + 2] = 0.75f + 0.1f * t; }
            else { float n = ((x * 7 + y * 13) % 11) / 30f; land.P[i] = 0.05f + n * 0.2f; land.P[i + 1] = 0.25f + n; land.P[i + 2] = 0.04f; }
        }
        Rect(land, 600, 150, 60, 300, 0.02f, 0.03f, 0.02f);
        var sky = Time("AI sky mask", 8000, () => ai.MakeMask(MaskKind.Sky, land, null, null));
        double Mean(Plane p, int x0, int y0, int x1, int y1) { double s = 0; int n = 0; for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) { s += p.P[y * p.W + x]; n++; } return s / n; }
        Check("AI: sky mask covers the sky and not the grass or tree", sky != null && Mean(sky, 50, 20, 550, 260) > 0.85 && Mean(sky, 50, 360, 850, 580) < 0.05 && Mean(sky, 615, 200, 645, 280) < 0.2,
            sky == null ? "none" : $"sky {Mean(sky, 50, 20, 550, 260):0.00}, grass {Mean(sky, 50, 360, 850, 580):0.00}, tree {Mean(sky, 615, 200, 645, 280):0.00}");
        // subject: a bright object on a plain dark background
        var obj = ImageF.Solid(640, 480, 0.03f, 0.03f, 0.04f);
        for (int y = 0; y < 480; y++) for (int x = 0; x < 640; x++) if ((x - 320) * (x - 320) + (y - 240) * (y - 240) < 110 * 110) { int i = (y * 640 + x) * 3; obj.P[i] = 0.8f; obj.P[i + 1] = 0.3f; obj.P[i + 2] = 0.1f; }
        var subj = Time("AI subject mask", 8000, () => ai.MakeMask(MaskKind.Subject, obj, null, null));
        Check("AI: subject mask finds the object", subj != null && Mean(subj, 290, 210, 350, 270) > 0.7 && Mean(subj, 0, 0, 100, 100) < 0.1,
            subj == null ? "none" : $"object {Mean(subj, 290, 210, 350, 270):0.00}, background {Mean(subj, 0, 0, 100, 100):0.00}");

        // real photos (local runs: BILDFANG_AI_PHOTOS=folder with the demo wedding photos)
        var dir = Environment.GetEnvironmentVariable("BILDFANG_AI_PHOTOS");
        if (dir != null && Directory.Exists(dir))
        {
            List<Frameline.Engine.FaceInfo> F(string n) => ai.FindFaces(Codec.Decode(Path.Combine(dir, n), 1024)!.Fit(1024));
            var f13 = Time("AI faces + eyes (2 faces)", 3000, () => F("w13.jpg"));
            Check("AI: couple photo has 2 faces, eyes open", f13.Count == 2 && f13.All(f => f.EyesClosed == false), string.Join(" ", f13.Select(f => $"{f.Box.W:0.00}/{f.EyesClosed}")));
            var f05 = F("w05.jpg");
            Check("AI: closed eyes are found", f05.Count == 1 && f05[0].EyesClosed == true);
            var f02 = F("w02.jpg");
            Check("AI: open eyes are not called closed", f02.Count == 1 && f02[0].EyesClosed == false);
            Check("AI: no faces when people face away", F("w11.jpg").Count == 0);
            var cpl = Codec.Decode(Path.Combine(dir, "w13.jpg"), 1600)!;
            var ppl = Time("AI people", 8000, () => ai.FindPeople(cpl));
            Check("AI: two people found, left to right", ppl.Count == 2 && ppl[0].X < ppl[1].X, string.Join(" ", ppl.Select(b => $"{b.X:0.00}")));
            var skin = ai.MakeMask(MaskKind.People, cpl, new List<int> { 2 }, new List<string> { PersonPart.FaceSkin });
            var whole = ai.MakeMask(MaskKind.People, cpl, new List<int> { 2 }, null);
            double Cov(Plane? p) => p == null ? 0 : p.P.Count(v => v > 0.5f) / (double)p.P.Length;
            // people grouping: the same faces in another copy of a photo group together, other people stay apart
            var gl = new Library(Path.Combine(Path.GetTempPath(), "bf-people-" + Guid.NewGuid().ToString("N")[..6]));
            var big = Codec.Decode(Path.Combine(dir, "w13.jpg"), 1600)!; var small = big.Fit(900);
            for (int y = 0; y < small.H; y++) for (int x = 0; x < small.W; x++) { int i = (y * small.W + x) * 3; small.P[i] *= 1.25f; small.P[i + 1] *= 1.15f; }
            foreach (var (img, n) in new[] { (big, "w13.jpg"), (small, "w13b.jpg"), (Codec.Decode(Path.Combine(dir, "w01.jpg"), 1600)!, "w01.jpg"), (Codec.Decode(Path.Combine(dir, "w02.jpg"), 1600)!, "w02.jpg") })
                gl.Photos.Add(new Photo { name = n, faces = ai.FacePrints(img) });
            Time("AI group people", 1000, () => FaceGroups.Group(gl));
            var pa = gl.Photos[0].faces!.Select(f => f.person).ToList(); var pb = gl.Photos[1].faces!.Select(f => f.person).ToList();
            var others = gl.Photos.Skip(2).SelectMany(p => p.faces!).Select(f => f.person).ToList();
            Check("AI: the same two people are found again in an edited, smaller copy", pa.Count == 2 && pa.Distinct().Count() == 2 && pa.OrderBy(x => x).SequenceEqual(pb.OrderBy(x => x)), $"{pa.Count}/{pb.Count} faces, {gl.People.Count} people");
            Check("AI: people from other photos are not mixed in", !others.Any(pa.Contains), $"{others.Count} other faces");
            Check("AI: face skin is a small part of the person", Cov(skin) > 0.003 && Cov(skin) < Cov(whole) * 0.4, $"{Cov(skin):0.000} of {Cov(whole):0.000}");
        }
        else Info("AI photo checks skipped (set BILDFANG_AI_PHOTOS)");
    }
}

lines.Add(fails == 0 ? "RESULT PASS" : $"RESULT FAIL ({fails})");
Console.WriteLine(lines[^1]);
return fails == 0 ? 0 : 1;

sealed class MemSlot(Dictionary<string, string?> store, string name) : Frameline.Licensing.Trial.ISlot
{
    public string? Read() => store.TryGetValue(name, out var v) ? v : null;
    public void Write(string value) => store[name] = value;
}
