using Frameline.Imaging;
using Frameline.Model;

namespace Frameline.Engine;

/// Multi-camera shoots: line up each camera's clock with a reference camera and match its colours.
/// Same rules as the Mac app.
public static class CameraSync
{
    public const string Unknown = "Unknown camera";
    public static string CameraOf(Photo p) => string.IsNullOrWhiteSpace(p.exif.camera) ? Unknown : p.exif.camera.Trim();

    public sealed record Group(string Camera, List<Photo> Photos)
    {
        public DateTime First => Photos.Min(p => p.captured);
        public DateTime Last => Photos.Max(p => p.captured);
    }

    public static List<Group> Groups(IEnumerable<Photo> photos) =>
        photos.GroupBy(CameraOf).Select(g => new Group(g.Key, g.OrderBy(p => p.captured).ToList())).OrderByDescending(g => g.Photos.Count).ToList();

    /// Moves a camera's photos so that its clock is `shift` seconds off its own (undoing any earlier shift).
    public static void SetShift(Photo p, double shift)
    {
        p.captured = p.captured.AddSeconds(shift - p.timeShift);
        p.timeShift = shift;
    }

    /// The shift that puts `other` at the same moment as `reference` (two photos of the same moment).
    public static double ShiftFromPair(Photo reference, Photo other) => (reference.captured - other.captured).TotalSeconds + other.timeShift;

    public static string FormatShift(double s)
    {
        var t = TimeSpan.FromSeconds(Math.Abs(Math.Round(s)));
        return (s < 0 ? "−" : "+") + $"{(int)t.TotalHours}:{t.Minutes:00}:{t.Seconds:00}";
    }

    /// "+1:02:03", "-0:00:30", "90" (seconds) or "-5m" style input; null when it can't be read.
    public static double? ParseShift(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return 0;
        var s = text.Trim().Replace('−', '-').Replace(" ", "");
        int sign = 1;
        if (s.StartsWith('-')) { sign = -1; s = s[1..]; } else if (s.StartsWith('+')) s = s[1..];
        if (s.EndsWith('h') && double.TryParse(s[..^1], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var h)) return sign * h * 3600;
        if (s.EndsWith('m') && double.TryParse(s[..^1], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var mi)) return sign * mi * 60;
        if (s.EndsWith('s')) s = s[..^1];
        var parts = s.Split(':');
        if (parts.Length > 3 || parts.Any(x => x.Length == 0)) return null;
        double total = 0;
        foreach (var x in parts)
        {
            if (!double.TryParse(x, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v) || v < 0) return null;
            total = total * 60 + v;
        }
        return sign * total;
    }

    // MARK: colour

    public readonly record struct Stats(double R, double G, double B, double Lum, double Sat);

    /// Average colour of the mid-tones, middle brightness and saturation of a set of developed previews.
    public static Stats Measure(IEnumerable<ImageF> images)
    {
        double r = 0, g = 0, b = 0, sat = 0; long n = 0;
        var lums = new List<float>();
        foreach (var im in images)
        {
            var P = im.P;
            for (int i = 0; i < P.Length; i += 3)
            {
                float y = ImageF.Luma(P[i], P[i + 1], P[i + 2]);
                lums.Add(y);
                if (y < 0.03f || y > 0.8f) continue;
                r += P[i]; g += P[i + 1]; b += P[i + 2];
                float mx = Math.Max(P[i], Math.Max(P[i + 1], P[i + 2])), mn = Math.Min(P[i], Math.Min(P[i + 1], P[i + 2]));
                sat += mx > 0 ? (mx - mn) / mx : 0; n++;
            }
        }
        if (n == 0 || lums.Count == 0) return new Stats(1, 1, 1, 0.18, 0);
        lums.Sort();
        return new Stats(r / n, g / n, b / n, lums[lums.Count / 2], sat / n);
    }

    /// What to add to a camera's Temp, Tint, Exposure and Saturation so it looks like the reference camera.
    public static (double temp, double tint, double exposure, double saturation) Match(Stats reference, Stats cam)
    {
        // colour of the camera relative to the reference: the white balance that makes that cast neutral
        double R = cam.R / Math.Max(1e-6, reference.R), G = cam.G / Math.Max(1e-6, reference.G), B = cam.B / Math.Max(1e-6, reference.B);
        double t = Math.Log(B / R) / 0.6, m = (Math.Log(G) - 0.5 * (Math.Log(R) + Math.Log(B))) / 0.25;
        double temp = Math.Clamp(Math.Round(t * 100), -100, 100), tint = Math.Clamp(Math.Round(m * 100), -100, 100);
        double exp = Math.Clamp(Math.Round(Math.Log2(Math.Max(1e-4, reference.Lum) / Math.Max(1e-4, cam.Lum)) * 100) / 100, -1.5, 1.5);
        double sat = cam.Sat < 0.01 ? 0 : Math.Clamp(Math.Round((reference.Sat / cam.Sat - 1) * 100), -40, 40);
        return (temp, tint, exp, sat);
    }

    /// Match refined by rendering: `render` shows the camera's sample with a correction; a few rounds close the gap.
    public static (double temp, double tint, double exposure, double saturation) Solve(Stats reference, Stats cam, Func<(double temp, double tint, double exposure, double saturation), Stats> render)
    {
        var d = Match(reference, cam);
        for (int round = 0; round < 3; round++)
        {
            var r = Match(reference, render(d));
            if (Math.Abs(r.temp) < 2 && Math.Abs(r.tint) < 2 && Math.Abs(r.exposure) < 0.03 && Math.Abs(r.saturation) < 3) break;
            d = (Math.Clamp(d.temp + r.temp, -100, 100), Math.Clamp(d.tint + r.tint, -100, 100), Math.Clamp(Math.Round((d.exposure + r.exposure) * 100) / 100, -2, 2), Math.Clamp(d.saturation + r.saturation, -60, 60));
        }
        return d;
    }
}
