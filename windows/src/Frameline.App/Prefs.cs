using System.Text.Json;
using System.Text.Json.Nodes;

namespace Frameline.App;

/// Small app preferences stored in %APPDATA%\Frameline\prefs.json.
public static class Prefs
{
    public static readonly string Dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData) is { Length: > 0 } a ? a : Path.GetTempPath(), "Frameline");
    static readonly string FilePath = Path.Combine(Dir, "prefs.json");
    static JsonObject data = Load();
    static readonly object gate = new();

    static JsonObject Load()
    {
        try { return JsonNode.Parse(File.ReadAllText(FilePath)) as JsonObject ?? new(); } catch { return new(); }
    }
    static void Save()
    {
        try { Directory.CreateDirectory(Dir); File.WriteAllText(FilePath, data.ToJsonString(new JsonSerializerOptions { WriteIndented = true })); } catch { }
    }

    public static string? Str(string key) { lock (gate) return data[key]?.GetValue<string>(); }
    public static double Num(string key, double def) { lock (gate) { try { return data[key]?.GetValue<double>() ?? def; } catch { return def; } } }
    public static bool Bool(string key, bool def) { lock (gate) { try { return data[key]?.GetValue<bool>() ?? def; } catch { return def; } } }
    public static JsonNode? Node(string key) { lock (gate) return data[key]?.DeepClone(); }
    public static void Set(string key, JsonNode? v) { lock (gate) { data[key] = v; Save(); } }
    public static void Set(string key, string? v) => Set(key, v == null ? null : JsonValue.Create(v));
    public static void Set(string key, double v) => Set(key, JsonValue.Create(v));
    public static void Set(string key, bool v) => Set(key, JsonValue.Create(v));

    /// Cache folder for thumbnails (%LOCALAPPDATA%\Frameline\thumbs).
    public static readonly string ThumbDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData) is { Length: > 0 } l ? l : Path.GetTempPath(), "Frameline", "thumbs");
}
