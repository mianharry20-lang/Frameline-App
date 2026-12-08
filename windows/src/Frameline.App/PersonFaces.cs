using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Threading;

namespace Frameline.App;

/// A small round picture of a person's clearest face, so "Person 3" can be recognised at a glance.
public static class PersonFaces
{
    static readonly Dictionary<string, Avalonia.Media.Imaging.Bitmap> cache = new();
    static readonly SemaphoreSlim gate = new(2);

    public static Control View(Library lib, string personId)
    {
        var img = new Image { Width = 22, Height = 22, Stretch = Stretch.UniformToFill };
        var holder = new Border { Width = 22, Height = 22, CornerRadius = new CornerRadius(11), ClipToBounds = true, Background = Ui.Fill, Child = img, VerticalAlignment = Avalonia.Layout.VerticalAlignment.Center };
        lock (cache) { if (cache.TryGetValue(personId, out var c)) { img.Source = c; return holder; } }
        Photo? bestP = null; FaceRef? bestF = null;
        foreach (var p in lib.Photos)
            foreach (var f in p.faces ?? new List<FaceRef>())
                if (f.person == personId && f.w > (bestF?.w ?? 0)) { bestP = p; bestF = f; }
        if (bestP == null || bestF == null) return holder;
        string path = lib.PathFor(bestP); var face = bestF;
        _ = Task.Run(async () =>
        {
            await gate.WaitAsync();
            try
            {
                var src = Codec.Decode(path, 1024);
                if (src == null) return;
                double pad = 0.3;
                double x0 = (face.x - face.w * pad) * src.W, y0 = (face.y - face.h * pad) * src.H;
                double side = Math.Min(face.w * (1 + 2 * pad) * src.W, face.h * (1 + 2 * pad) * src.H);
                double cx = x0 + face.w * (1 + 2 * pad) * src.W / 2, cy = y0 + face.h * (1 + 2 * pad) * src.H / 2;
                int s = (int)Math.Max(4, Math.Min(side, Math.Min(src.W, src.H)));
                int x = (int)Math.Clamp(cx - s / 2.0, 0, src.W - s), y = (int)Math.Clamp(cy - s / 2.0, 0, src.H - s);
                var crop = src.Crop(x, y, s, s);
                if (crop.Long > 64) crop = crop.Fit(64);
                await Dispatcher.UIThread.InvokeAsync(() =>
                {
                    var bmp = Ui.ToBitmap(crop);
                    lock (cache) cache[personId] = bmp;
                    img.Source = bmp;
                });
            }
            catch { }
            finally { gate.Release(); }
        });
        return holder;
    }
}
