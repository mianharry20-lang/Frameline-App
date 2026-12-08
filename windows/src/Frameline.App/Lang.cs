using System.Text.Json;

namespace Frameline.App;

/// Interface language: English or Urdu (اردو). The Urdu words are in shared/ur.json (same list as the Mac app).
/// Labels, buttons, menus and panel names are translated; changing the language takes effect after a restart.
public static class L
{
    static Dictionary<string, string>? ur;
    public static bool Urdu { get; private set; }

    public static void Load()
    {
        Urdu = (Prefs.Str("lang") ?? "en") == "ur";
        if (!Urdu) return;
        try
        {
            using var s = typeof(L).Assembly.GetManifestResourceStream("ur.json");
            if (s != null) ur = JsonSerializer.Deserialize<Dictionary<string, string>>(s);
        }
        catch { ur = null; }
        if (ur == null) Urdu = false;
    }

    /// Number of Urdu words shipped (self-test).
    public static int Count()
    {
        try { using var s = typeof(L).Assembly.GetManifestResourceStream("ur.json"); return s == null ? 0 : JsonSerializer.Deserialize<Dictionary<string, string>>(s)?.Count ?? 0; }
        catch { return 0; }
    }

    /// The Urdu text for an English label (or the label itself). Leading symbols such as "▦  " are kept.
    public static string T(string s)
    {
        if (!Urdu || ur == null || string.IsNullOrEmpty(s)) return s;
        if (ur.TryGetValue(s, out var t)) return t;
        int i = 0; while (i < s.Length && !char.IsLetterOrDigit(s[i]) && s[i] != '+') i++;
        if (i > 0 && i < s.Length && ur.TryGetValue(s[i..], out var t2)) return s[..i] + t2;
        return s;
    }
}
