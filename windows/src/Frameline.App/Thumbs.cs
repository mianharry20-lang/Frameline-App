using System.Collections.Concurrent;
using Avalonia.Media.Imaging;
using Avalonia.Threading;

namespace Frameline.App;

/// Thumbnails with the photo's edits, cached in memory and on disk (%LOCALAPPDATA%\Frameline\thumbs).
public static class Thumbs
{
    public const int Size = 400;
    static readonly ConcurrentDictionary<string, Bitmap> memory = new();
    static readonly ConcurrentDictionary<string, List<Action<Bitmap>>> waiting = new();
    static readonly SemaphoreSlim workers = new(Math.Max(2, Environment.ProcessorCount / 2));
    static readonly LinkedList<string> order = new();
    const int MaxMemory = 600;

    static string Key(Photo p) => p.id + "-" + SettingsJson.Hash(p.settings);
    static string BaseFile(Library lib, Photo p) => Path.Combine(Prefs.ThumbDir, Hash(lib.PathFor(p)) + "-base.png");
    static string ThumbFile(Photo p) => Path.Combine(Prefs.ThumbDir, Key(p) + ".jpg");
    static string Hash(string s)
    {
        var b = System.Security.Cryptography.SHA1.HashData(System.Text.Encoding.UTF8.GetBytes(s));
        return Convert.ToHexString(b, 0, 10);
    }

    /// Deletes every cached preview of photos that left the library, so no copy of a client photo stays behind.
    public static void Forget(Library lib, IEnumerable<Photo> gone)
    {
        var keep = lib.Photos.Select(p => BaseFile(lib, p)).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var p in gone)
        {
            foreach (var k in memory.Keys.Where(k => k.StartsWith(p.id + "-")).ToList()) memory.TryRemove(k, out _);
            try
            {
                if (!Directory.Exists(Prefs.ThumbDir)) continue;
                foreach (var f in Directory.EnumerateFiles(Prefs.ThumbDir, p.id + "-*.jpg")) File.Delete(f);
                var b = BaseFile(lib, p);
                if (!keep.Contains(b) && File.Exists(b)) File.Delete(b);
            }
            catch { }
        }
    }

    /// Returns the cached thumbnail now, or null and calls `ready` on the UI thread when it is made.
    public static Bitmap? Get(Library lib, Photo p, Action<Bitmap> ready)
    {
        string key = Key(p);
        if (memory.TryGetValue(key, out var bmp)) return bmp;
        var list = waiting.GetOrAdd(key, _ => new List<Action<Bitmap>>());
        bool start;
        lock (list) { start = list.Count == 0; list.Add(ready); }
        if (!start) return null;
        var settings = p.settings.Clone(); string path = lib.PathFor(p), baseFile = BaseFile(lib, p), thumbFile = ThumbFile(p);
        double full = Math.Max(p.width, p.height);
        Task.Run(async () =>
        {
            await workers.WaitAsync();
            Bitmap? made = null;
            try { made = Make(path, baseFile, thumbFile, settings, full); }
            catch { }
            finally { workers.Release(); }
            if (made == null) { waiting.TryRemove(key, out _); return; }
            Remember(key, made);
            Dispatcher.UIThread.Post(() =>
            {
                if (!waiting.TryRemove(key, out var l)) return;
                List<Action<Bitmap>> copy; lock (l) copy = l.ToList();
                foreach (var a in copy) a(made);
            });
        });
        return null;
    }

    static void Remember(string key, Bitmap b)
    {
        lock (order)
        {
            memory[key] = b; order.AddLast(key);
            while (order.Count > MaxMemory) { var k = order.First!.Value; order.RemoveFirst(); memory.TryRemove(k, out _); }
        }
    }

    static Bitmap? Make(string path, string baseFile, string thumbFile, DevelopSettings s, double full)
    {
        Directory.CreateDirectory(Prefs.ThumbDir);
        if (File.Exists(thumbFile)) { try { return new Bitmap(thumbFile); } catch { } }
        ImageF? src = null;
        if (File.Exists(baseFile)) src = Codec.Decode(baseFile);
        if (src == null)
        {
            src = Codec.Decode(path, Size);
            if (src == null) return null;
            try { File.WriteAllBytes(baseFile, Codec.EncodePng(src)); } catch { }
        }
        var img = s.IsDefault ? src : Eng.Shared.Output(src, s, new Eng.Options { FullScale = full > 0 ? src.Long / full : 0.1 });
        var bytes = Codec.EncodeJpeg(img, 85);
        try { File.WriteAllBytes(thumbFile, bytes); } catch { }
        using var ms = new MemoryStream(bytes);
        return new Bitmap(ms);
    }

    /// Small source image of a photo (cached), for culling and quick work.
    public static ImageF? Base(Library lib, Photo p)
    {
        string f = BaseFile(lib, p);
        if (File.Exists(f)) { var b = Codec.Decode(f); if (b != null) return b; }
        var src = Codec.Decode(lib.PathFor(p), Size);
        if (src != null) { try { Directory.CreateDirectory(Prefs.ThumbDir); File.WriteAllBytes(f, Codec.EncodePng(src)); } catch { } }
        return src;
    }
}
