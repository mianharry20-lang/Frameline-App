using System.Net.Http;
using System.Text.Json;

namespace Frameline.Model;

/// Check for Updates: only when the user clicks it. One plain download of a small public file; nothing about
/// the user, the computer or the licence is sent.
public static class UpdateCheck
{
    public const string DefaultUrl = "https://raw.githubusercontent.com/mianharry20-lang/Frameline-App/HEAD/update.json";

    public sealed record Info(string Latest, string Download, string Notes, bool Newer);

    public static Info? Parse(string json, string platform, string current)
    {
        try
        {
            using var d = JsonDocument.Parse(json);
            if (!d.RootElement.TryGetProperty(platform, out var p)) return null;
            string v = p.TryGetProperty("version", out var ve) ? ve.GetString() ?? "" : "";
            string dl = p.TryGetProperty("download", out var de) ? de.GetString() ?? "" : "";
            string notes = d.RootElement.TryGetProperty("notes", out var ne) ? ne.GetString() ?? "" : "";
            if (v == "") return null;
            if (dl != "" && !dl.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) dl = "";
            return new Info(v, dl, notes, Compare(v, current) > 0);
        }
        catch { return null; }
    }

    /// 1.10 > 1.9; missing parts count as 0 (1.6 == 1.6.0).
    public static int Compare(string a, string b)
    {
        int[] P(string s) => s.Trim().TrimStart('v', 'V').Split('.').Select(x => int.TryParse(new string(x.TakeWhile(char.IsDigit).ToArray()), out var n) ? n : 0).ToArray();
        var x = P(a); var y = P(b);
        for (int i = 0; i < Math.Max(x.Length, y.Length); i++)
        {
            int u = i < x.Length ? x[i] : 0, v = i < y.Length ? y[i] : 0;
            if (u != v) return u.CompareTo(v);
        }
        return 0;
    }

    /// Automatic check on start: at most once every 20 hours, and only while switched on.
    public static bool AutoDue(bool on, double lastUnix, double nowUnix) => on && (lastUnix <= 0 || nowUnix - lastUnix > 20 * 3600 || nowUnix < lastUnix);

    /// The automatic check announces only a newer version the user did not choose to skip.
    public static bool ShouldAnnounce(Info info, string? skipped) => info.Newer && (string.IsNullOrEmpty(skipped) || Compare(info.Latest, skipped) != 0);

    public static async Task<(Info? info, string? error)> Run(string url, string platform, string current)
    {
        if (!url.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return (null, "The update address must start with https://");
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(12) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd("Bildfang-update-check");
            var json = await http.GetStringAsync(url);
            var info = Parse(json, platform, current);
            return info == null ? (null, "The update file could not be read") : (info, null);
        }
        catch (Exception e) { return (null, "No connection to the update address (" + e.GetType().Name.Replace("Exception", "") + ")"); }
    }
}
