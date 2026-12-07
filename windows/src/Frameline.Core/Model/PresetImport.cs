using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Frameline.Model;

/// Reads Lightroom / Camera Raw presets (.xmp, .lrtemplate, DNG "mobile presets", or a .zip of them).
/// Only the settings a preset really contains are kept, so applying it changes just those sliders.
public static class PresetImport
{
    public sealed class Found { public string Name = ""; public string? Group; public JsonObject Dict = new(); }
    public sealed class Outcome { public List<Found> Presets = new(); public List<string> Skipped = new(); }

    public static readonly string[] FileExtensions = { "xmp", "lrtemplate", "dng", "zip" };

    public static Outcome Load(IEnumerable<string> paths)
    {
        var o = new Outcome();
        foreach (var p in paths) Collect(p, null, o);
        return o;
    }

    static void Collect(string path, string? parentGroup, Outcome o)
    {
        if (Directory.Exists(path))
        {
            foreach (var i in Directory.EnumerateFileSystemEntries(path).Where(x => !Path.GetFileName(x).StartsWith('.')).OrderBy(x => x, StringComparer.Ordinal))
                Collect(i, Path.GetFileName(path.TrimEnd(Path.DirectorySeparatorChar)), o);
            return;
        }
        if (!File.Exists(path)) return;
        var ext = Path.GetExtension(path).TrimStart('.').ToLowerInvariant();
        if (!FileExtensions.Contains(ext)) return;
        var fallback = Path.GetFileNameWithoutExtension(path);
        if (ext == "zip")
        {
            try
            {
                using var z = ZipFile.OpenRead(path);
                foreach (var en in z.Entries.OrderBy(e => e.FullName, StringComparer.Ordinal))
                {
                    var eext = Path.GetExtension(en.Name).TrimStart('.').ToLowerInvariant();
                    if (en.Length == 0 || en.Name.StartsWith('.') || en.FullName.Contains("__MACOSX") || eext == "zip" || !FileExtensions.Contains(eext)) continue;
                    if (en.Length > 64_000_000) { o.Skipped.Add(en.Name); continue; }
                    using var s = en.Open();
                    var bytes = ReadUpTo(s, eext == "dng" ? 4_000_000 : 8_000_000);
                    var dir = Path.GetDirectoryName(en.FullName.Replace('\\', '/'))?.Replace('\\', '/');
                    var group = string.IsNullOrEmpty(dir) ? fallback : dir.Split('/').Last();
                    AddText(Encoding.UTF8.GetString(bytes), Path.GetFileNameWithoutExtension(en.Name), eext == "lrtemplate", group, en.Name, o);
                }
            }
            catch { o.Skipped.Add(Path.GetFileName(path)); }
            return;
        }
        try
        {
            using var fs = File.OpenRead(path);
            var data = ReadUpTo(fs, ext == "dng" ? 4_000_000 : 8_000_000);
            AddText(Encoding.UTF8.GetString(data), fallback, ext == "lrtemplate", parentGroup, Path.GetFileName(path), o);
        }
        catch { o.Skipped.Add(Path.GetFileName(path)); }
    }

    static byte[] ReadUpTo(Stream s, int max)
    {
        using var ms = new MemoryStream();
        var buf = new byte[81920]; int n;
        while (ms.Length < max && (n = s.Read(buf, 0, (int)Math.Min(buf.Length, max - ms.Length))) > 0) ms.Write(buf, 0, n);
        return ms.ToArray();
    }

    static void AddText(string text, string fallback, bool lua, string? group, string fileName, Outcome o)
    {
        var f = Parse(text, fallback, lua);
        if (f == null) { o.Skipped.Add(fileName); return; }
        f.Group ??= group;
        o.Presets.Add(f);
    }

    public static Found? Parse(string text, string fallbackName, bool lua)
    {
        var r = new Reader(text, lua);
        var d = new JsonObject();
        void Num(string key, string to) { if (r.Number(key) is double v) d[to] = v; }
        if ((r.Number("Exposure2012") ?? r.Number("Exposure")) is double ex) d["exposure"] = ex;
        Num("Contrast2012", "contrast"); Num("Highlights2012", "highlights"); Num("Shadows2012", "shadows");
        Num("Whites2012", "whites"); Num("Blacks2012", "blacks");
        Num("Texture", "texture");
        if ((r.Number("Clarity2012") ?? r.Number("Clarity")) is double cl) d["clarity"] = cl;
        Num("Dehaze", "dehaze"); Num("Vibrance", "vibrance"); Num("Saturation", "saturation");
        Num("IncrementalTemperature", "temp"); Num("IncrementalTint", "tint");
        if (r.Bool("ConvertToGrayscale") is bool g) d["bw"] = g;
        Num("ParametricHighlights", "pcHighlights"); Num("ParametricLights", "pcLights");
        Num("ParametricDarks", "pcDarks"); Num("ParametricShadows", "pcShadows");
        foreach (var (k, to) in new[] { ("ToneCurvePV2012", "curveRGB"), ("ToneCurvePV2012Red", "curveR"), ("ToneCurvePV2012Green", "curveG"), ("ToneCurvePV2012Blue", "curveB") })
            if (r.Curve(k) is { Count: >= 2 } c)
                d[to] = new JsonArray(c.Select(p => (JsonNode)new JsonObject { ["x"] = p.x / 255, ["y"] = p.y / 255 }).ToArray());

        var bands = new[] { "Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta" };
        var hsl = new JsonObject();
        foreach (var (kind, to) in new[] { ("Hue", "hue"), ("Saturation", "sat"), ("Luminance", "lum") })
        {
            var vals = bands.Select(b => r.Number($"{kind}Adjustment{b}")).ToArray();
            if (vals.Any(v => v != null)) hsl[to] = new JsonArray(vals.Select(v => (JsonNode)(v ?? 0)).ToArray());
        }
        if (hsl.Count > 0)
        {
            foreach (var k in new[] { "hue", "sat", "lum" }) if (!hsl.ContainsKey(k)) hsl[k] = new JsonArray(Enumerable.Repeat(0.0, 8).Select(v => (JsonNode)v).ToArray());
            d["hsl"] = hsl;
        }

        var grading = new JsonObject();
        void Wheel(string name, string[] hue, string[] sat, string[] lum)
        {
            var w = new JsonObject();
            if (hue.Select(r.Number).FirstOrDefault(v => v != null) is double h) w["hue"] = h;
            if (sat.Select(r.Number).FirstOrDefault(v => v != null) is double s) w["sat"] = s;
            if (lum.Select(r.Number).FirstOrDefault(v => v != null) is double l) w["lum"] = l;
            if (w.Count > 0) grading[name] = w;
        }
        Wheel("shadows", new[] { "SplitToningShadowHue", "ColorGradeShadowHue" }, new[] { "SplitToningShadowSaturation", "ColorGradeShadowSat" }, new[] { "ColorGradeShadowLum" });
        Wheel("midtones", new[] { "ColorGradeMidtoneHue" }, new[] { "ColorGradeMidtoneSat" }, new[] { "ColorGradeMidtoneLum" });
        Wheel("highlights", new[] { "SplitToningHighlightHue", "ColorGradeHighlightHue" }, new[] { "SplitToningHighlightSaturation", "ColorGradeHighlightSat" }, new[] { "ColorGradeHighlightLum" });
        Wheel("global", new[] { "ColorGradeGlobalHue" }, new[] { "ColorGradeGlobalSat" }, new[] { "ColorGradeGlobalLum" });
        if (r.Number("ColorGradeBlending") is double bl) grading["blending"] = bl;
        if (r.Number("SplitToningBalance") is double ba) grading["balance"] = ba;
        if (grading.Count > 0) d["grading"] = grading;

        var cal = new JsonObject();
        foreach (var (k, to) in new[] { ("ShadowTint", "shadowTint"), ("RedHue", "redHue"), ("RedSaturation", "redSat"), ("GreenHue", "greenHue"), ("GreenSaturation", "greenSat"), ("BlueHue", "blueHue"), ("BlueSaturation", "blueSat") })
            if (r.Number(k) is double v) cal[to] = v;
        if (cal.Count > 0) d["calibration"] = cal;

        if (r.Number("Sharpness") is double sh) d["sharpenAmount"] = sh;
        Num("SharpenRadius", "sharpenRadius"); Num("SharpenDetail", "sharpenDetail"); Num("SharpenEdgeMasking", "sharpenMasking");
        Num("LuminanceSmoothing", "nrLuminance"); Num("ColorNoiseReduction", "nrColor");
        Num("PostCropVignetteAmount", "vignetteAmount"); Num("PostCropVignetteMidpoint", "vignetteMidpoint");
        Num("PostCropVignetteFeather", "vignetteFeather");
        Num("GrainAmount", "grainAmount"); Num("GrainSize", "grainSize"); Num("GrainFrequency", "grainRoughness");

        if (d.Count == 0) return null;
        return new Found { Name = r.Title() ?? fallbackName, Group = r.Group(), Dict = d };
    }

    sealed class Reader
    {
        readonly string text; readonly bool lua;
        public Reader(string text, bool lua) { this.text = text; this.lua = lua; }

        string? Raw(string key)
        {
            var k = Regex.Escape(key);
            var patterns = lua ? new[] { $"(?<![A-Za-z0-9_]){k}\\s*=\\s*([^,\\n}}]+)" } : new[] { $"crs:{k}=\"([^\"]*)\"", $"<crs:{k}>([^<]*)</crs:{k}>" };
            foreach (var p in patterns) if (First(p, text) is string m) return m.Trim();
            return null;
        }
        public double? Number(string key)
        {
            var s = Raw(key);
            if (s == null) return null;
            s = s.Trim('"', '\'', ' ');
            if (s.StartsWith('+')) s = s[1..];
            return double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : null;
        }
        public bool? Bool(string key)
        {
            var s = Raw(key)?.ToLowerInvariant();
            if (s == null) return null;
            if (s.Contains("true")) return true;
            if (s.Contains("false")) return false;
            return null;
        }
        public List<(double x, double y)>? Curve(string key)
        {
            var k = Regex.Escape(key);
            var nums = new List<double>();
            if (lua)
            {
                var body = First($"(?<![A-Za-z0-9_]){k}\\s*=\\s*\\{{([^}}]*)\\}}", text);
                if (body == null) return null;
                foreach (var t in body.Split(new[] { ',', '\n', '\t', ' ', '\r' }, StringSplitOptions.RemoveEmptyEntries))
                    if (double.TryParse(t, NumberStyles.Float, CultureInfo.InvariantCulture, out var v)) nums.Add(v);
            }
            else
            {
                var body = First($"<crs:{k}>\\s*<rdf:Seq>([\\s\\S]*?)</rdf:Seq>", text);
                if (body == null) return null;
                foreach (var li in All("<rdf:li>([^<]*)</rdf:li>", body))
                    foreach (var t in li.Split(','))
                        if (double.TryParse(t.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var v)) nums.Add(v);
            }
            if (nums.Count < 4 || nums.Count % 2 != 0) return null;
            var o = new List<(double, double)>();
            for (int i = 0; i < nums.Count; i += 2) o.Add((nums[i], nums[i + 1]));
            return o;
        }
        public string? Title()
        {
            if (lua) return First("(?<![A-Za-z0-9_])title\\s*=\\s*\"([^\"]+)\"", text) ?? First("(?<![A-Za-z0-9_])title\\s*=\\s*ZSTR\\s*\"[^\"]*=([^\"]+)\"", text);
            return First("<crs:Name>\\s*<rdf:Alt>\\s*<rdf:li[^>]*>([^<]+)</rdf:li>", text);
        }
        public string? Group() => lua ? null : First("<crs:Group>\\s*<rdf:Alt>\\s*<rdf:li[^>]*>([^<]+)</rdf:li>", text);

        static string? First(string pattern, string s)
        {
            try { var m = Regex.Match(s, pattern, RegexOptions.None, TimeSpan.FromSeconds(2)); return m.Success && m.Groups.Count > 1 ? m.Groups[1].Value : null; }
            catch { return null; }
        }
        static IEnumerable<string> All(string pattern, string s) => Regex.Matches(s, pattern).Select(m => m.Groups[1].Value);
    }
}
