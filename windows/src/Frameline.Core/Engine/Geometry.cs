using Frameline.Model;
using Frameline.Imaging;

namespace Frameline.Engine;

public readonly record struct PointD(double X, double Y);
public readonly record struct RectD(double X, double Y, double W, double H)
{
    public double MaxX => X + W; public double MaxY => Y + H;
}

/// 3×3 projective matrix (row-major).
public sealed class Mat3
{
    public readonly double[] M;
    public Mat3(double[] m) { M = m; }
    public static Mat3 Identity => new(new double[] { 1, 0, 0, 0, 1, 0, 0, 0, 1 });
    /// Affine (a b c d tx ty) as in CGAffineTransform: x' = a x + c y + tx, y' = b x + d y + ty.
    public static Mat3 Affine(double a, double b, double c, double d, double tx, double ty) => new(new[] { a, c, tx, b, d, ty, 0, 0, 1 });
    public static Mat3 Translate(double x, double y) => Affine(1, 0, 0, 1, x, y);
    public static Mat3 Scale(double x, double y) => Affine(x, 0, 0, y, 0, 0);
    public static Mat3 Rotate(double t) => Affine(Math.Cos(t), Math.Sin(t), -Math.Sin(t), Math.Cos(t), 0, 0);

    public static Mat3 operator *(Mat3 a, Mat3 b)
    {
        var r = new double[9];
        for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++) { double s = 0; for (int k = 0; k < 3; k++) s += a.M[i * 3 + k] * b.M[k * 3 + j]; r[i * 3 + j] = s; }
        return new Mat3(r);
    }
    public PointD Apply(PointD p)
    {
        double w = M[6] * p.X + M[7] * p.Y + M[8];
        if (Math.Abs(w) < 1e-12) w = 1e-12;
        return new((M[0] * p.X + M[1] * p.Y + M[2]) / w, (M[3] * p.X + M[4] * p.Y + M[5]) / w);
    }
    public Mat3 Inverse
    {
        get
        {
            var a = M;
            double det = a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6]);
            double d = Math.Abs(det) < 1e-15 ? 1e-15 : det;
            return new Mat3(new[] {
                (a[4] * a[8] - a[5] * a[7]) / d, (a[2] * a[7] - a[1] * a[8]) / d, (a[1] * a[5] - a[2] * a[4]) / d,
                (a[5] * a[6] - a[3] * a[8]) / d, (a[0] * a[8] - a[2] * a[6]) / d, (a[2] * a[3] - a[0] * a[5]) / d,
                (a[3] * a[7] - a[4] * a[6]) / d, (a[1] * a[6] - a[0] * a[7]) / d, (a[0] * a[4] - a[1] * a[3]) / d });
        }
    }
    public static Mat3 Homography(PointD[] s, PointD[] d)
    {
        var A = new double[8, 9];
        for (int i = 0; i < 4; i++)
        {
            double x = s[i].X, y = s[i].Y, u = d[i].X, v = d[i].Y;
            double[] r1 = { x, y, 1, 0, 0, 0, -u * x, -u * y, u }, r2 = { 0, 0, 0, x, y, 1, -v * x, -v * y, v };
            for (int k = 0; k < 9; k++) { A[2 * i, k] = r1[k]; A[2 * i + 1, k] = r2[k]; }
        }
        for (int c = 0; c < 8; c++)
        {
            int p = c;
            for (int r = c; r < 8; r++) if (Math.Abs(A[r, c]) > Math.Abs(A[p, c])) p = r;
            for (int k = 0; k < 9; k++) (A[c, k], A[p, k]) = (A[p, k], A[c, k]);
            double pv = Math.Abs(A[c, c]) < 1e-12 ? 1e-12 : A[c, c];
            for (int k = c; k < 9; k++) A[c, k] /= pv;
            for (int r = 0; r < 8; r++)
            {
                if (r == c) continue;
                double f = A[r, c];
                if (f != 0) for (int k = c; k < 9; k++) A[r, k] -= f * A[c, k];
            }
        }
        return new Mat3(new[] { A[0, 8], A[1, 8], A[2, 8], A[3, 8], A[4, 8], A[5, 8], A[6, 8], A[7, 8], 1 });
    }
}

/// All geometric work of a develop setting for a W×H image. Internally bottom-left origin
/// (same maths as the Mac app); the helpers use the top-left normalised coordinates of the settings.
public sealed class Geometry
{
    public readonly double W, H;
    public readonly bool UsePerspective;
    public readonly Mat3 Persp;
    public readonly Mat3 Affine;
    public readonly RectD CropRect;
    public readonly Mat3 Forward;

    public static double CoverScale(double W, double H, double deg)
    {
        double a = Math.Abs(deg * Math.PI / 180), c = Math.Cos(a), s = Math.Sin(a);
        return Math.Max((W * c + H * s) / W, (W * s + H * c) / H);
    }

    public Geometry(DevelopSettings s, double width, double height, bool cropMode = false)
    {
        W = width; H = height;
        double dv = s.tVertical / 100 * 0.25 * W, dh = s.tHorizontal / 100 * 0.25 * H;
        UsePerspective = dv != 0 || dh != 0;
        var src = new[] { new PointD(0, 0), new PointD(W, 0), new PointD(W, H), new PointD(0, H) };
        var quad = new[] { new PointD(0, 0), new PointD(W, -dh), new PointD(W + dv, H + dh), new PointD(-dv, H) };
        Persp = UsePerspective ? Mat3.Homography(src, quad) : Mat3.Identity;
        double inward = 1 + 2 * Math.Max(0, -dv) / W + 2 * Math.Max(0, -dh) / H;
        double k = CoverScale(W, H, s.angle) * inward * Math.Max(0.5, s.tScale / 100);
        double theta = -s.angle * Math.PI / 180, cx = W / 2, cy = H / 2;
        Affine = Mat3.Translate(cx + s.tOffsetX / 100 * W, cy + s.tOffsetY / 100 * H) * Mat3.Rotate(theta) * Mat3.Scale(s.flipH ? -k : k, k) * Mat3.Translate(-cx, -cy);
        var c = cropMode ? new CropRect() : s.crop;
        CropRect = new RectD(c.x * W, (1 - c.y - c.h) * H, c.w * W, c.h * H);
        Forward = Mat3.Translate(-CropRect.X, -CropRect.Y) * Affine * Persp;
    }

    public (int w, int h) OutSize => (Math.Max(1, (int)Math.Round(CropRect.W)), Math.Max(1, (int)Math.Round(CropRect.H)));

    public PointD SrcToOut(PointD p)
    {
        var q = Forward.Apply(new(p.X * W, (1 - p.Y) * H));
        return new(q.X / CropRect.W, 1 - q.Y / CropRect.H);
    }
    public PointD OutToSrc(PointD p)
    {
        var q = Forward.Inverse.Apply(new(p.X * CropRect.W, (1 - p.Y) * CropRect.H));
        return new(q.X / W, 1 - q.Y / H);
    }
    public PointD FrameToOut(PointD p) => new((p.X * W - CropRect.X) / CropRect.W, (p.Y * H - (H - CropRect.MaxY)) / CropRect.H);
    public PointD OutToFrame(PointD p) => new((p.X * CropRect.W + CropRect.X) / W, (p.Y * CropRect.H + (H - CropRect.MaxY)) / H);

    public bool IsIdentity => !UsePerspective && CropRect.X == 0 && CropRect.Y == 0 && CropRect.W == W && CropRect.H == H
        && Affine.M[0] == 1 && Affine.M[1] == 0 && Affine.M[2] == 0 && Affine.M[3] == 0 && Affine.M[4] == 1 && Affine.M[5] == 0;

    /// Renders the developed (source-space) image through the geometry.
    public ImageF Render(ImageF img)
    {
        if (IsIdentity && img.W == (int)W && img.H == (int)H) return img;
        var (ow, oh) = OutSize;
        var inv = Forward.Inverse;
        var o = new ImageF(ow, oh);
        double sx = img.W / W, sy = img.H / H;
        ImageF.Rows(oh, y =>
        {
            for (int x = 0; x < ow; x++)
            {
                var q = inv.Apply(new(x + 0.5, oh - (y + 0.5)));
                img.Sample((float)(q.X * sx), (float)((H - q.Y) * sy), out var r, out var g, out var b);
                int i = (y * ow + x) * 3; o.P[i] = r; o.P[i + 1] = g; o.P[i + 2] = b;
            }
        });
        return o;
    }
}
