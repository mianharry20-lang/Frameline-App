using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace Frameline.Model;

// Field names are the JSON keys (the same keys as the Mac app), so presets and Claude's
// settings use one vocabulary on both systems.
#pragma warning disable IDE1006

public sealed class CurvePoint
{
    public double x { get; set; }
    public double y { get; set; }
    public CurvePoint() { }
    public CurvePoint(double x, double y) { this.x = x; this.y = y; }
}

public sealed class HSLBands
{
    public double[] hue { get; set; } = new double[8];
    public double[] sat { get; set; } = new double[8];
    public double[] lum { get; set; } = new double[8];
}

public sealed class GradeWheel
{
    public double hue { get; set; }
    public double sat { get; set; }
    public double lum { get; set; }
}

public sealed class ColorGrading
{
    public GradeWheel shadows { get; set; } = new();
    public GradeWheel midtones { get; set; } = new();
    public GradeWheel highlights { get; set; } = new();
    public GradeWheel global { get; set; } = new();
    public double blending { get; set; } = 50;
    public double balance { get; set; }
}

public sealed class Calibration
{
    public double shadowTint { get; set; }
    public double redHue { get; set; }
    public double redSat { get; set; }
    public double greenHue { get; set; }
    public double greenSat { get; set; }
    public double blueHue { get; set; }
    public double blueSat { get; set; }
    public bool IsZero => shadowTint == 0 && redHue == 0 && redSat == 0 && greenHue == 0 && greenSat == 0 && blueHue == 0 && blueSat == 0;
}

/// Normalised crop rectangle (0…1, top-left origin) in the straightened frame.
public sealed class CropRect
{
    public double x { get; set; }
    public double y { get; set; }
    public double w { get; set; } = 1;
    public double h { get; set; } = 1;
    public bool IsFull => x == 0 && y == 0 && w == 1 && h == 1;
}

public static class MaskKind
{
    public const string Radial = "radial", Linear = "linear", Brush = "brush", Subject = "subject", People = "people",
        Sky = "sky", Luminance = "luminance", Color = "color";
    public static readonly string[] All = { Radial, Linear, Brush, Subject, People, Sky, Luminance, Color };
    public static string Title(string k) => k switch
    {
        Radial => "Radial Gradient", Linear => "Linear Gradient", Brush => "Brush", Subject => "Subject", People => "People",
        Sky => "Sky", Luminance => "Luminance Range", Color => "Colour Range", _ => k,
    };
    public static bool IsAI(string k) => k is Subject or People or Sky;
}

public static class PersonPart
{
    public const string Entire = "entire", FaceSkin = "faceSkin", BodySkin = "bodySkin", Eyebrows = "eyebrows", Eyes = "eyes",
        Lips = "lips", Hair = "hair", Clothes = "clothes", Teeth = "teeth";
    public static readonly string[] All = { Entire, FaceSkin, BodySkin, Eyebrows, Eyes, Lips, Teeth, Hair, Clothes };
    public static string Title(string p) => p switch
    {
        Entire => "Entire Person", FaceSkin => "Face Skin", BodySkin => "Body Skin", Eyebrows => "Eyebrows", Eyes => "Eyes",
        Lips => "Lips", Teeth => "Teeth", Hair => "Hair", Clothes => "Clothes", _ => p,
    };
}

public sealed class BrushDab
{
    public double x { get; set; }
    public double y { get; set; }
    public double r { get; set; }
    public double flow { get; set; } = 1;
    public bool erase { get; set; }
}

public sealed class RangeRefine
{
    public int mode { get; set; }            // 0 off, 1 luminance, 2 colour
    public double lo { get; set; }
    public double hi { get; set; } = 100;
    public double smooth { get; set; } = 30;
    public double hue { get; set; } = 210;
    public double hueRange { get; set; } = 40;
    public double satMin { get; set; } = 10;
}

public sealed class LocalAdjust
{
    public double exposure { get; set; }
    public double contrast { get; set; }
    public double highlights { get; set; }
    public double shadows { get; set; }
    public double whites { get; set; }
    public double blacks { get; set; }
    public double temp { get; set; }
    public double tint { get; set; }
    public double saturation { get; set; }
    public double clarity { get; set; }
    public double dehaze { get; set; }
    public double sharpness { get; set; }
    public double smooth { get; set; }       // skin smoothing 0…100
    [JsonIgnore]
    public bool IsZero => exposure == 0 && contrast == 0 && highlights == 0 && shadows == 0 && whites == 0 && blacks == 0
        && temp == 0 && tint == 0 && saturation == 0 && clarity == 0 && dehaze == 0 && sharpness == 0 && smooth == 0;
}

public sealed class Mask
{
    public string id { get; set; } = Guid.NewGuid().ToString().ToUpperInvariant();
    public string name { get; set; } = "Mask";
    public string kind { get; set; } = MaskKind.Radial;
    public bool hidden { get; set; }
    public bool invert { get; set; }
    public double feather { get; set; } = 50;
    // radial
    public double cx { get; set; } = 0.5;
    public double cy { get; set; } = 0.5;
    public double rx { get; set; } = 0.2;
    public double ry { get; set; } = 0.15;
    public double angle { get; set; }
    // linear
    public double x0 { get; set; } = 0.5;
    public double y0 { get; set; } = 0.1;
    public double x1 { get; set; } = 0.5;
    public double y1 { get; set; } = 0.5;
    public List<BrushDab> dabs { get; set; } = new();
    public string? aiFile { get; set; }
    public List<int> people { get; set; } = new();
    public List<string> parts { get; set; } = new();
    public RangeRefine range { get; set; } = new();
    public LocalAdjust adj { get; set; } = new();
}

public sealed class Spot
{
    public string id { get; set; } = Guid.NewGuid().ToString().ToUpperInvariant();
    public double x { get; set; }
    public double y { get; set; }
    public double sx { get; set; }
    public double sy { get; set; }
    public double r { get; set; } = 0.02;
    public double feather { get; set; } = 50;
    public bool heal { get; set; } = true;
}

public sealed class DevelopSettings
{
    public bool bw { get; set; }
    // Basic
    public double temp { get; set; }
    public double tint { get; set; }
    public double exposure { get; set; }
    public double contrast { get; set; }
    public double highlights { get; set; }
    public double shadows { get; set; }
    public double whites { get; set; }
    public double blacks { get; set; }
    public double texture { get; set; }
    public double clarity { get; set; }
    public double dehaze { get; set; }
    public double vibrance { get; set; }
    public double saturation { get; set; }
    public double dynamicRange { get; set; }
    public bool hdr { get; set; }
    public double hdrAmount { get; set; } = 50;
    // Tone curve
    public List<CurvePoint> curveRGB { get; set; } = Identity();
    public List<CurvePoint> curveR { get; set; } = Identity();
    public List<CurvePoint> curveG { get; set; } = Identity();
    public List<CurvePoint> curveB { get; set; } = Identity();
    public double pcHighlights { get; set; }
    public double pcLights { get; set; }
    public double pcDarks { get; set; }
    public double pcShadows { get; set; }
    // Colour
    public HSLBands hsl { get; set; } = new();
    public ColorGrading grading { get; set; } = new();
    public Calibration calibration { get; set; } = new();
    // Detail
    public double sharpenAmount { get; set; } = 40;
    public double sharpenRadius { get; set; } = 1.0;
    public double sharpenDetail { get; set; } = 25;
    public double sharpenMasking { get; set; }
    public double nrLuminance { get; set; }
    public double nrColor { get; set; } = 25;
    public double denoise { get; set; }
    // Lens
    public bool lensProfile { get; set; } = true;
    public double lensDistortion { get; set; }
    public double lensVignetting { get; set; }
    public double caRemoval { get; set; }
    public string lensID { get; set; } = "";
    public double lensFocal { get; set; }
    public double lensDistortionAmount { get; set; } = 100;
    public double lensVignettingAmount { get; set; } = 100;
    // Transform
    public double tVertical { get; set; }
    public double tHorizontal { get; set; }
    public double tScale { get; set; } = 100;
    public double tOffsetX { get; set; }
    public double tOffsetY { get; set; }
    // Effects
    public double vignetteAmount { get; set; }
    public double vignetteMidpoint { get; set; } = 50;
    public double vignetteFeather { get; set; } = 50;
    public double grainAmount { get; set; }
    public double grainSize { get; set; } = 25;
    public double grainRoughness { get; set; } = 50;
    public double glowAmount { get; set; }
    public double glowSize { get; set; } = 40;
    public double glowThreshold { get; set; } = 60;
    public double glowWarmth { get; set; }
    public double starAmount { get; set; }
    public double starLength { get; set; } = 40;
    public double starPoints { get; set; } = 6;
    public double starAngle { get; set; } = 15;
    public double starThreshold { get; set; } = 80;
    // Geometry
    public CropRect crop { get; set; } = new();
    public double angle { get; set; }
    public string aspect { get; set; } = "original";
    public bool flipH { get; set; }
    // Local
    public List<Mask> masks { get; set; } = new();
    public List<Spot> spots { get; set; } = new();
    // Panels switched off
    public Dictionary<string, bool> off { get; set; } = new();

    public static List<CurvePoint> Identity() => new() { new(0, 0), new(1, 1) };

    public DevelopSettings Clone() => SettingsJson.Decode(SettingsJson.Encode(this));

    [JsonIgnore] public bool IsDefault => SettingsJson.Key(this) == SettingsJson.Key(new DevelopSettings());

    /// Settings with switched-off panels neutralised – what the renderer uses.
    [JsonIgnore]
    public DevelopSettings Effective
    {
        get
        {
            if (off.Values.All(v => !v)) return this;
            var s = Clone();
            var d = new DevelopSettings();
            bool Off(string k) => off.TryGetValue(k, out var v) && v;
            if (Off("basic"))
            {
                s.temp = s.tint = s.exposure = s.contrast = s.highlights = s.shadows = s.whites = s.blacks = 0;
                s.texture = s.clarity = s.dehaze = s.vibrance = s.saturation = 0; s.bw = false; s.dynamicRange = 0; s.hdr = false;
            }
            if (Off("curve")) { s.curveRGB = Identity(); s.curveR = Identity(); s.curveG = Identity(); s.curveB = Identity(); s.pcHighlights = s.pcLights = s.pcDarks = s.pcShadows = 0; }
            if (Off("hsl")) s.hsl = new();
            if (Off("grading")) s.grading = new();
            if (Off("calibration")) s.calibration = new();
            if (Off("detail")) { s.sharpenAmount = 0; s.nrLuminance = 0; s.nrColor = 0; s.denoise = 0; }
            if (Off("lens")) { s.lensDistortion = 0; s.lensVignetting = 0; s.caRemoval = 0; s.lensProfile = false; s.lensID = ""; }
            if (Off("transform")) { s.tVertical = 0; s.tHorizontal = 0; s.tScale = 100; s.tOffsetX = 0; s.tOffsetY = 0; }
            if (Off("effects")) { s.vignetteAmount = 0; s.grainAmount = 0; s.glowAmount = 0; s.starAmount = 0; }
            if (Off("masks")) { s.masks = new(); s.spots = new(); }
            _ = d;
            return s;
        }
    }

    /// "Before" view: no development, geometry kept.
    [JsonIgnore]
    public DevelopSettings BeforeVersion
    {
        get
        {
            var s = new DevelopSettings
            {
                crop = SettingsJson.Decode<CropRect>(SettingsJson.Encode(crop)) ?? new(), angle = angle, aspect = aspect, flipH = flipH,
                sharpenAmount = 0, nrColor = 0, lensProfile = lensProfile,
            };
            return s;
        }
    }
}

/// Groups for copy / paste / sync / presets.
public static class SettingGroups
{
    public static readonly (string name, string[] keys)[] All =
    {
        ("Treatment (Colour / B&W)", new[] { "bw" }),
        ("White Balance", new[] { "temp", "tint" }),
        ("Exposure", new[] { "exposure" }),
        ("Contrast", new[] { "contrast" }),
        ("Highlights & Shadows", new[] { "highlights", "shadows" }),
        ("Dynamic Range & HDR", new[] { "dynamicRange", "hdr", "hdrAmount" }),
        ("Whites & Blacks", new[] { "whites", "blacks" }),
        ("Texture, Clarity, Dehaze", new[] { "texture", "clarity", "dehaze" }),
        ("Vibrance & Saturation", new[] { "vibrance", "saturation" }),
        ("Tone Curve", new[] { "curveRGB", "curveR", "curveG", "curveB", "pcHighlights", "pcLights", "pcDarks", "pcShadows" }),
        ("Colour Mixer", new[] { "hsl" }),
        ("Colour Grading", new[] { "grading" }),
        ("Calibration", new[] { "calibration" }),
        ("Sharpening", new[] { "sharpenAmount", "sharpenRadius", "sharpenDetail", "sharpenMasking" }),
        ("Noise Reduction", new[] { "nrLuminance", "nrColor", "denoise" }),
        ("Lens Corrections", new[] { "lensProfile", "lensDistortion", "lensVignetting", "caRemoval", "lensID", "lensFocal", "lensDistortionAmount", "lensVignettingAmount" }),
        ("Transform", new[] { "tVertical", "tHorizontal", "tScale", "tOffsetX", "tOffsetY" }),
        ("Vignette & Grain", new[] { "vignetteAmount", "vignetteMidpoint", "vignetteFeather", "grainAmount", "grainSize", "grainRoughness" }),
        ("Glow & Starburst", new[] { "glowAmount", "glowSize", "glowThreshold", "glowWarmth", "starAmount", "starLength", "starPoints", "starAngle", "starThreshold" }),
        ("Masks", new[] { "masks" }),
        ("Spot Removal", new[] { "spots" }),
        ("Crop & Straighten", new[] { "crop", "angle", "aspect", "flipH" }),
    };
    public static readonly HashSet<string> Geometry = new() { "Masks", "Spot Removal", "Crop & Straighten" };
    public static HashSet<string> DefaultSelection => All.Select(g => g.name).Where(n => !Geometry.Contains(n)).ToHashSet();
}

/// JSON helpers for whole and partial settings (presets, copy/paste, Claude).
public static class SettingsJson
{
    public static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = null,
        NumberHandling = JsonNumberHandling.AllowReadingFromString | JsonNumberHandling.AllowNamedFloatingPointLiterals,
        ReadCommentHandling = JsonCommentHandling.Skip,
        AllowTrailingCommas = true,
        WriteIndented = false,
    };

    public static string Encode<T>(T v) => JsonSerializer.Serialize(v, Options);
    public static T? Decode<T>(string json) { try { return JsonSerializer.Deserialize<T>(json, Options); } catch { return default; } }

    public static JsonObject ToObject(DevelopSettings s) => (JsonNode.Parse(Encode(s)) as JsonObject)!;

    /// Lenient: unknown keys are ignored, wrong types fall back to defaults key by key.
    public static DevelopSettings Decode(string json)
    {
        var node = Parse(json);
        return node is null ? new DevelopSettings() : FromObject(node);
    }
    public static JsonObject? Parse(string json) { try { return JsonNode.Parse(json) as JsonObject; } catch { return null; } }

    public static DevelopSettings FromObject(JsonObject o)
    {
        try { return JsonSerializer.Deserialize<DevelopSettings>(o.ToJsonString(), Options) ?? new(); }
        catch
        {
            // key by key, so one bad value doesn't lose the rest
            var s = ToObject(new DevelopSettings());
            foreach (var (k, v) in o)
            {
                var trial = s.DeepClone().AsObject();
                trial[k] = v?.DeepClone();
                try { JsonSerializer.Deserialize<DevelopSettings>(trial.ToJsonString(), Options); s = trial; } catch { }
            }
            return JsonSerializer.Deserialize<DevelopSettings>(s.ToJsonString(), Options) ?? new();
        }
    }

    public static JsonObject Merge(JsonObject baseObj, JsonObject over)
    {
        var o = baseObj.DeepClone().AsObject();
        foreach (var (k, v) in over)
        {
            if (v is JsonObject vo && o[k] is JsonObject bo) o[k] = Merge(bo, vo);
            else o[k] = v?.DeepClone();
        }
        return o;
    }

    public static JsonObject Pick(DevelopSettings s, IEnumerable<string> groups)
    {
        var all = ToObject(s);
        var set = groups.ToHashSet();
        var o = new JsonObject();
        foreach (var g in SettingGroups.All.Where(g => set.Contains(g.name)))
            foreach (var k in g.keys) if (all[k] is { } v) o[k] = v.DeepClone();
        return o;
    }

    /// Partial settings on top of `b`.
    public static DevelopSettings Apply(JsonObject partial, DevelopSettings b) => FromObject(Merge(ToObject(b), partial));

    /// A whole "look": develop settings reset first; geometry, local work and lens kept.
    public static DevelopSettings ApplyLook(JsonObject partial, DevelopSettings b)
    {
        var s = FromObject(Merge(ToObject(new DevelopSettings()), partial));
        s.crop = b.crop; s.angle = b.angle; s.aspect = b.aspect; s.flipH = b.flipH;
        s.masks = b.masks; s.spots = b.spots;
        s.tVertical = b.tVertical; s.tHorizontal = b.tHorizontal; s.tScale = b.tScale; s.tOffsetX = b.tOffsetX; s.tOffsetY = b.tOffsetY;
        s.lensProfile = b.lensProfile; s.lensDistortion = b.lensDistortion;
        s.lensID = b.lensID; s.lensFocal = b.lensFocal; s.lensDistortionAmount = b.lensDistortionAmount; s.lensVignettingAmount = b.lensVignettingAmount;
        return s.Clone();
    }

    /// Stable text key (same settings → same key, across launches).
    public static string Key(DevelopSettings s) => Encode(s);
    public static string Hash(DevelopSettings s)
    {
        var b = SHA256.HashData(Encoding.UTF8.GetBytes(Encode(s)));
        return Convert.ToHexString(b, 0, 10).ToLowerInvariant();
    }
}
