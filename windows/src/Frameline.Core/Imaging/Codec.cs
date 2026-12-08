using System.Runtime.InteropServices;
using MetadataExtractor;
using MetadataExtractor.Formats.Exif;
using Sdcb.LibRaw;
using SkiaSharp;

namespace Frameline.Imaging;

/// What a photo file says about itself.
public sealed class PhotoInfo
{
    public int Width, Height;            // oriented pixel size
    public DateTime? Taken;
    public string Camera = "", Lens = "";
    public double Iso, Shutter, Aperture, Focal;
    public int Rating;
}

/// Reading and writing image files. Everything is decoded to linear-light RGB floats, oriented upright.
public static class Codec
{
    public static readonly string[] RawExtensions = { "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "dng", "pef", "srw", "3fr", "iiq", "erf", "mef", "mos", "mrw", "x3f", "rwl", "kdc", "dcr" };
    public static readonly string[] BitmapExtensions = { "jpg", "jpeg", "png", "webp", "bmp", "gif", "heic", "heif", "avif", "tif", "tiff" };

    public static string Ext(string path) => Path.GetExtension(path).TrimStart('.').ToLowerInvariant();
    public static bool IsRaw(string path) => RawExtensions.Contains(Ext(path));
    public static bool IsSupported(string path) => IsRaw(path) || BitmapExtensions.Contains(Ext(path));

    /// Decodes a photo. `maxPixels` (long edge) lets big files decode faster at a smaller size.
    public static ImageF? Decode(string path, int? maxPixels = null)
    {
        try
        {
            ImageF? img = null;
            if (IsRaw(path)) img = DecodeRaw(path, maxPixels);
            img ??= DecodeBitmap(path, maxPixels);
            if (img == null && IsRaw(path)) img = RawPreview(path);
            if (img != null && maxPixels is int mp && img.Long > mp) img = img.Fit(mp);
            return img;
        }
        catch { return null; }
    }

    static ImageF? DecodeBitmap(string path, int? maxPixels)
    {
        using var stream = File.OpenRead(path);
        using var codec = SKCodec.Create(stream);
        if (codec == null) return null;
        var info = codec.Info;
        var size = info.Size;
        if (maxPixels is int mp && Math.Max(size.Width, size.Height) > mp * 2)
            size = codec.GetScaledDimensions((float)mp * 2 / Math.Max(size.Width, size.Height));
        var target = new SKImageInfo(size.Width, size.Height, SKColorType.Rgba8888, SKAlphaType.Unpremul, SKColorSpace.CreateSrgb());
        using var bmp = new SKBitmap(target);
        var r = codec.GetPixels(target, bmp.GetPixels());
        if (r != SKCodecResult.Success && r != SKCodecResult.IncompleteInput) return null;
        var img = FromBitmap(bmp);
        return Orient(img, codec.EncodedOrigin);
    }

    /// 8-bit sRGB bitmap → linear floats.
    public static ImageF FromBitmap(SKBitmap bmp)
    {
        var img = new ImageF(bmp.Width, bmp.Height);
        var bytes = bmp.Bytes;
        int bpp = bmp.BytesPerPixel, stride = bmp.RowBytes;
        bool bgra = bmp.ColorType == SKColorType.Bgra8888;
        var lut = new float[256];
        for (int i = 0; i < 256; i++) lut[i] = (float)Srgb.Decode(i / 255.0);
        ImageF.Rows(img.H, y =>
        {
            int o = y * img.W * 3, s = y * stride;
            for (int x = 0; x < img.W; x++, o += 3, s += bpp)
            {
                if (bpp == 1) { float v = lut[bytes[s]]; img.P[o] = img.P[o + 1] = img.P[o + 2] = v; continue; }
                img.P[o] = lut[bytes[s + (bgra ? 2 : 0)]]; img.P[o + 1] = lut[bytes[s + 1]]; img.P[o + 2] = lut[bytes[s + (bgra ? 0 : 2)]];
            }
        });
        return img;
    }

    static ImageF Orient(ImageF img, SKEncodedOrigin o)
    {
        if (o == SKEncodedOrigin.TopLeft || o == SKEncodedOrigin.Default) return img;
        bool swap = o is SKEncodedOrigin.LeftTop or SKEncodedOrigin.RightTop or SKEncodedOrigin.RightBottom or SKEncodedOrigin.LeftBottom;
        int W = img.W, H = img.H, nw = swap ? H : W, nh = swap ? W : H;
        var outImg = new ImageF(nw, nh);
        ImageF.Rows(nh, y =>
        {
            for (int x = 0; x < nw; x++)
            {
                // (x, y) in the upright image → (sx, sy) in the stored one
                (int sx, int sy) = o switch
                {
                    SKEncodedOrigin.TopRight => (W - 1 - x, y),
                    SKEncodedOrigin.BottomRight => (W - 1 - x, H - 1 - y),
                    SKEncodedOrigin.BottomLeft => (x, H - 1 - y),
                    SKEncodedOrigin.LeftTop => (y, x),
                    SKEncodedOrigin.RightTop => (y, H - 1 - x),
                    SKEncodedOrigin.RightBottom => (W - 1 - y, H - 1 - x),
                    SKEncodedOrigin.LeftBottom => (W - 1 - y, x),
                    _ => (x, y),
                };
                Array.Copy(img.P, (sy * W + sx) * 3, outImg.P, (y * nw + x) * 3, 3);
            }
        });
        return outImg;
    }

    /// The colour temperature the camera recorded for a RAW photo (kelvin), from its white balance multipliers.
    public static double? AsShotKelvin(string path)
    {
        try
        {
            using var ctx = RawContext.OpenFile(path);
            double[] cam = { ctx.CameraMultipler[0], ctx.CameraMultipler[1], ctx.CameraMultipler[2] };
            double[] pre = { ctx.PreMultipler[0], ctx.PreMultipler[1], ctx.PreMultipler[2] };
            if (cam.Any(v => v <= 0) || pre.Any(v => v <= 0)) return null;
            // illuminant in white-balanced camera space, then in linear sRGB
            double[] n = { pre[0] / cam[0], pre[1] / cam[1], pre[2] / cam[2] };
            double r = 0, g = 0, b = 0;
            for (int j = 0; j < 3; j++) { r += ctx.RgbCamera[0, j] * n[j]; g += ctx.RgbCamera[1, j] * n[j]; b += ctx.RgbCamera[2, j] * n[j]; }
            if (r <= 0 || g <= 0 || b <= 0) return null;
            double X = 0.4124 * r + 0.3576 * g + 0.1805 * b, Y = 0.2126 * r + 0.7152 * g + 0.0722 * b, Z = 0.0193 * r + 0.1192 * g + 0.9505 * b;
            double sum = X + Y + Z, x = X / sum, y = Y / sum;
            double m = (x - 0.3320) / (0.1858 - y);
            double k = 449 * m * m * m + 3525 * m * m + 6823.3 * m + 5520.33;   // McCamy
            return k > 1500 && k < 50000 ? Math.Round(k / 50) * 50 : null;
        }
        catch { return null; }
    }

    static ImageF? DecodeRaw(string path, int? maxPixels)
    {
        using var ctx = RawContext.OpenFile(path);
        ctx.Unpack();
        bool half = maxPixels is int mp && Math.Max(ctx.Width, ctx.Height) > mp * 2.2;
        ctx.DcrawProcess(c =>
        {
            c.UseCameraWb = true;
            c.UseCameraMatrix = true;
            c.OutputColor = LibRawColorSpace.SRGB;
            c.OutputBps = 16;
            c.Gamma[0] = 1; c.Gamma[1] = 1;
            c.NoAutoBright = true;
            c.HalfSize = half;
            c.HighlightMode = 2;   // blend: keeps colour in bright parts instead of pink/flat white
        });
        using var pi = ctx.MakeDcrawMemoryImage();
        if (pi.Bits != 16 || pi.Channels < 3) return null;
        var data = pi.AsSpan<ushort>();
        var img = new ImageF(pi.Width, pi.Height);
        int ch = pi.Channels;
        for (int i = 0, j = 0; i < img.W * img.H; i++, j += ch)
        {
            img.P[i * 3] = data[j] / 65535f; img.P[i * 3 + 1] = data[j + 1] / 65535f; img.P[i * 3 + 2] = data[j + 2] / 65535f;
        }
        return img;
    }

    /// The JPEG preview inside a RAW file (fallback for cameras LibRaw cannot develop).
    static ImageF? RawPreview(string path)
    {
        try
        {
            using var ctx = RawContext.OpenFile(path);
            ctx.UnpackThumbnail(0);
            using var th = ctx.MakeDcrawMemoryThumbnail();
            if (th.ImageType != ProcessedImageType.Jpeg) return null;
            var bytes = th.AsSpan<byte>().ToArray();
            using var bmp = SKBitmap.Decode(bytes);
            return bmp == null ? null : FromBitmap(bmp.Copy(SKColorType.Rgba8888));
        }
        catch { return null; }
    }

    /// Reads EXIF (date, camera, lens, exposure) and the upright size without decoding pixels.
    public static PhotoInfo Info(string path)
    {
        var info = new PhotoInfo();
        try
        {
            var dirs = ImageMetadataReader.ReadMetadata(path);
            var ifd0 = dirs.OfType<ExifIfd0Directory>().FirstOrDefault();
            var sub = dirs.OfType<ExifSubIfdDirectory>().FirstOrDefault();
            string make = ifd0?.GetDescription(ExifDirectoryBase.TagMake) ?? "", model = ifd0?.GetDescription(ExifDirectoryBase.TagModel) ?? "";
            info.Camera = model.StartsWith(make, StringComparison.OrdinalIgnoreCase) || make.Length == 0 ? model.Trim() : (make.Trim() + " " + model.Trim());
            info.Lens = sub?.GetDescription(ExifDirectoryBase.TagLensModel) ?? "";
            if (sub != null)
            {
                if (sub.TryGetDateTime(ExifDirectoryBase.TagDateTimeOriginal, out var dt)) info.Taken = dt;
                if (sub.TryGetDouble(ExifDirectoryBase.TagIsoEquivalent, out var iso)) info.Iso = iso;
                if (sub.TryGetDouble(ExifDirectoryBase.TagExposureTime, out var sh)) info.Shutter = sh;
                if (sub.TryGetDouble(ExifDirectoryBase.TagFNumber, out var fn)) info.Aperture = fn;
                if (sub.TryGetDouble(ExifDirectoryBase.TagFocalLength, out var fl)) info.Focal = fl;
            }
            if (info.Taken == null && ifd0 != null && ifd0.TryGetDateTime(ExifDirectoryBase.TagDateTime, out var d2)) info.Taken = d2;
        }
        catch { }
        try
        {
            if (IsRaw(path))
            {
                using var ctx = RawContext.OpenFile(path);
                info.Width = ctx.Width; info.Height = ctx.Height;
                // the upright size is corrected by the library after the first full decode
            }
            else
            {
                using var stream = File.OpenRead(path);
                using var codec = SKCodec.Create(stream);
                if (codec != null)
                {
                    info.Width = codec.Info.Width; info.Height = codec.Info.Height;
                    if (codec.EncodedOrigin is SKEncodedOrigin.LeftTop or SKEncodedOrigin.RightTop or SKEncodedOrigin.RightBottom or SKEncodedOrigin.LeftBottom)
                        (info.Width, info.Height) = (info.Height, info.Width);
                }
            }
        }
        catch { }
        return info;
    }

    // MARK: writing

    /// Linear floats → 8-bit sRGB bitmap.
    public static SKBitmap ToBitmap(ImageF img)
    {
        var bmp = new SKBitmap(new SKImageInfo(img.W, img.H, SKColorType.Rgba8888, SKAlphaType.Opaque));
        var px = new byte[img.W * img.H * 4];
        ImageF.Rows(img.H, y =>
        {
            int i = y * img.W * 3, o = y * img.W * 4;
            for (int x = 0; x < img.W; x++, i += 3, o += 4)
            {
                px[o] = Srgb.ToByte(img.P[i]); px[o + 1] = Srgb.ToByte(img.P[i + 1]); px[o + 2] = Srgb.ToByte(img.P[i + 2]); px[o + 3] = 255;
            }
        });
        Marshal.Copy(px, 0, bmp.GetPixels(), px.Length);
        return bmp;
    }

    public static byte[] EncodeJpeg(ImageF img, int quality)
    {
        using var bmp = ToBitmap(img);
        using var data = bmp.Encode(SKEncodedImageFormat.Jpeg, Math.Clamp(quality, 1, 100));
        return data.ToArray();
    }
    public static byte[] EncodePng(ImageF img)
    {
        using var bmp = ToBitmap(img);
        using var data = bmp.Encode(SKEncodedImageFormat.Png, 100);
        return data.ToArray();
    }

    /// Uncompressed 16-bit RGB TIFF (sRGB-encoded), readable by every editor.
    public static byte[] EncodeTiff16(ImageF img, string? copyright = null)
    {
        int W = img.W, H = img.H;
        var cr = System.Text.Encoding.ASCII.GetBytes((copyright ?? "") + "\0");
        bool hasCr = cr.Length > 1;
        int entries = 11 + (hasCr ? 1 : 0);
        int ifdOff = 8, ifdSize = 2 + entries * 12 + 4;
        int bpsOff = ifdOff + ifdSize, crOff = bpsOff + 6, dataOff = crOff + (hasCr ? cr.Length + (cr.Length & 1) : 0);
        int dataLen = W * H * 6;
        var buf = new byte[dataOff + dataLen];
        var bw = new BinaryWriter(new MemoryStream(buf));
        bw.Write((byte)'I'); bw.Write((byte)'I'); bw.Write((ushort)42); bw.Write(ifdOff);
        bw.Write((ushort)entries);
        void Tag(ushort tag, ushort type, int count, int value) { bw.Write(tag); bw.Write(type); bw.Write(count); if (type == 3 && count == 1) { bw.Write((ushort)value); bw.Write((ushort)0); } else bw.Write(value); }
        Tag(256, 4, 1, W); Tag(257, 4, 1, H); Tag(258, 3, 3, bpsOff); Tag(259, 3, 1, 1); Tag(262, 3, 1, 2);
        Tag(273, 4, 1, dataOff); Tag(274, 3, 1, 1); Tag(277, 3, 1, 3); Tag(278, 4, 1, H); Tag(279, 4, 1, dataLen);
        Tag(284, 3, 1, 1);
        if (hasCr) Tag(33432, 2, cr.Length, crOff);
        bw.Write(0);
        bw.Write((ushort)16); bw.Write((ushort)16); bw.Write((ushort)16);
        if (hasCr) bw.Write(cr);
        ImageF.Rows(H, y =>
        {
            int o = dataOff + y * W * 6, i = y * W * 3;
            for (int x = 0; x < W * 3; x++, o += 2)
            {
                ushort v = (ushort)Math.Clamp((int)(Srgb.EncodeF(img.P[i + x]) * 65535 + 0.5f), 0, 65535);
                buf[o] = (byte)v; buf[o + 1] = (byte)(v >> 8);
            }
        });
        return buf;
    }

    /// Loads a grayscale mask image (PNG) as a plane 0…1.
    public static Plane? LoadMask(string path)
    {
        try
        {
            using var bmp = SKBitmap.Decode(path);
            if (bmp == null) return null;
            using var g = bmp.Copy(SKColorType.Gray8) ?? bmp.Copy(SKColorType.Rgba8888);
            var p = new Plane(g.Width, g.Height);
            var b = g.Bytes; int bpp = g.BytesPerPixel, stride = g.RowBytes;
            for (int y = 0; y < g.Height; y++) for (int x = 0; x < g.Width; x++) p.P[y * g.Width + x] = b[y * stride + x * bpp] / 255f;
            return p;
        }
        catch { return null; }
    }

    public static void SaveMask(Plane p, string path)
    {
        using var bmp = new SKBitmap(new SKImageInfo(p.W, p.H, SKColorType.Gray8, SKAlphaType.Opaque));
        var px = new byte[p.W * p.H];
        for (int i = 0; i < px.Length; i++) px[i] = (byte)Math.Clamp((int)(p.P[i] * 255 + 0.5f), 0, 255);
        Marshal.Copy(px, 0, bmp.GetPixels(), px.Length);
        using var data = bmp.Encode(SKEncodedImageFormat.Png, 100);
        File.WriteAllBytes(path, data.ToArray());
    }
}
