using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;

namespace Frameline.App;

/// RGB histogram with clipping indicators.
public sealed class HistogramView : Control
{
    readonly AppState S = AppState.Current;
    public HistogramView() { Height = 110; S.ImageChanged += InvalidateVisual; }
    public override void Render(DrawingContext ctx)
    {
        var b = new Rect(Bounds.Size);
        ctx.FillRectangle(Ui.Canvas, b, 4);
        var h = S.Histo; if (h == null) return;
        // scale by a high percentile of the bins (not a single spike) and draw with a square root, like Lightroom
        var all = new List<float>();
        for (int i = 1; i < 255; i++) { all.Add(h.R[i]); all.Add(h.G[i]); all.Add(h.B[i]); }
        all.Sort();
        float max = MathF.Sqrt(Math.Max(1e-9f, all[(int)(all.Count * 0.985)]));
        void plot(float[] v, Color c)
        {
            var g = new StreamGeometry();
            using (var gc = g.Open())
            {
                gc.BeginFigure(new Point(0, b.Height), true);
                for (int i = 0; i < 256; i++) gc.LineTo(new Point(i / 255.0 * b.Width, b.Height - Math.Min(1, MathF.Sqrt(v[i]) / max) * (b.Height - 6)));
                gc.LineTo(new Point(b.Width, b.Height)); gc.EndFigure(true);
            }
            ctx.DrawGeometry(new SolidColorBrush(c), null, g);
        }
        plot(h.R, Color.FromArgb(110, 255, 70, 70)); plot(h.G, Color.FromArgb(110, 70, 230, 90)); plot(h.B, Color.FromArgb(110, 80, 130, 255));
        if (h.ClipHigh > 0.002) ctx.DrawRectangle(Brushes.White, null, new Rect(b.Width - 12, 4, 8, 8));
        if (h.ClipLow > 0.002) ctx.DrawRectangle(Brushes.DeepSkyBlue, null, new Rect(4, 4, 8, 8));
    }
}

/// Point curve editor: click to add, drag to move, double-click a point to remove it.
public sealed class CurveEditor : Control
{
    readonly AppState S = AppState.Current;
    public int Channel;   // 0 rgb, 1 r, 2 g, 3 b
    int drag = -1;
    public CurveEditor() { Height = 220; S.SettingsChanged += InvalidateVisual; S.ActiveChanged += InvalidateVisual; Cursor = new Cursor(StandardCursorType.Cross); }

    List<CurvePoint> Points
    {
        get => Channel switch { 1 => S.Settings.curveR, 2 => S.Settings.curveG, 3 => S.Settings.curveB, _ => S.Settings.curveRGB };
        set { switch (Channel) { case 1: S.Settings.curveR = value; break; case 2: S.Settings.curveG = value; break; case 3: S.Settings.curveB = value; break; default: S.Settings.curveRGB = value; break; } }
    }
    Point ToView(double x, double y) => new(x * Bounds.Width, (1 - y) * Bounds.Height);
    (double x, double y) FromView(Point p) => (Math.Clamp(p.X / Bounds.Width, 0, 1), Math.Clamp(1 - p.Y / Bounds.Height, 0, 1));

    public override void Render(DrawingContext ctx)
    {
        var b = new Rect(Bounds.Size);
        ctx.FillRectangle(Ui.Canvas, b, 4);
        var grid = new Pen(new SolidColorBrush(Color.FromArgb(40, 255, 255, 255)), 1);
        for (int i = 1; i < 4; i++) { ctx.DrawLine(grid, new Point(b.Width * i / 4, 0), new Point(b.Width * i / 4, b.Height)); ctx.DrawLine(grid, new Point(0, b.Height * i / 4), new Point(b.Width, b.Height * i / 4)); }
        ctx.DrawLine(grid, new Point(0, b.Height), new Point(b.Width, 0));
        var color = Channel switch { 1 => Colors.IndianRed, 2 => Colors.MediumSeaGreen, 3 => Colors.CornflowerBlue, _ => Colors.White };
        var pts = Points;
        var f = ColorLut.Monotone(pts);
        var g = new StreamGeometry();
        using (var gc = g.Open())
        {
            gc.BeginFigure(ToView(0, f(0)), false);
            for (int i = 1; i <= 128; i++) { double x = i / 128.0; gc.LineTo(ToView(x, Math.Clamp(f(x), 0, 1))); }
        }
        ctx.DrawGeometry(null, new Pen(new SolidColorBrush(color), 1.6), g);
        foreach (var p in pts) ctx.DrawEllipse(Brushes.Black, new Pen(new SolidColorBrush(color), 1.4), ToView(p.x, p.y), 4.5, 4.5);
    }

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        var p = e.GetPosition(this); var pts = Points;
        int hit = pts.FindIndex(q => Math.Abs(ToView(q.x, q.y).X - p.X) < 8 && Math.Abs(ToView(q.x, q.y).Y - p.Y) < 8);
        if (e.ClickCount == 2 && hit > 0 && hit < pts.Count - 1) { pts.RemoveAt(hit); S.Commit("Tone Curve"); InvalidateVisual(); return; }
        if (hit < 0)
        {
            var (x, y) = FromView(p);
            var np = new CurvePoint(x, y);
            pts.Add(np); pts.Sort((a, c) => a.x.CompareTo(c.x));
            hit = pts.IndexOf(np);
        }
        drag = hit; e.Pointer.Capture(this); S.Interacting = true;
        InvalidateVisual();
    }
    protected override void OnPointerMoved(PointerEventArgs e)
    {
        if (drag < 0) return;
        var pts = Points; var (x, y) = FromView(e.GetPosition(this));
        double lo = drag > 0 ? pts[drag - 1].x + 0.01 : 0, hi = drag < pts.Count - 1 ? pts[drag + 1].x - 0.01 : 1;
        if (drag == 0) hi = Math.Min(hi, 0.9); if (drag == pts.Count - 1) lo = Math.Max(lo, 0.1);
        pts[drag].x = Math.Clamp(x, lo, hi); pts[drag].y = y;
        S.Live(); InvalidateVisual();
    }
    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        if (drag < 0) return;
        drag = -1; e.Pointer.Capture(null); S.Interacting = false; S.Commit("Tone Curve");
    }
}

/// A colour wheel for Colour Grading: angle = hue, distance = saturation.
public sealed class GradeWheelView : Control
{
    readonly AppState S = AppState.Current;
    readonly Func<GradeWheel> wheel;
    readonly string name;
    bool dragging;
    public GradeWheelView(string name, Func<GradeWheel> wheel, double size = 110) { this.name = name; this.wheel = wheel; Width = size; Height = size; S.SettingsChanged += InvalidateVisual; S.ActiveChanged += InvalidateVisual; }

    public override void Render(DrawingContext ctx)
    {
        double r = Math.Min(Bounds.Width, Bounds.Height) / 2 - 2; var c = new Point(Bounds.Width / 2, Bounds.Height / 2);
        for (int i = 0; i < 72; i++)
        {
            double a0 = i * 5 * Math.PI / 180, a1 = (i + 1) * 5.5 * Math.PI / 180 - 0.5 * 5 * i * Math.PI / 180 * 0;
            var g = new StreamGeometry();
            using (var gc = g.Open())
            {
                gc.BeginFigure(c, true);
                gc.LineTo(new Point(c.X + r * Math.Cos(a0), c.Y - r * Math.Sin(a0)));
                gc.LineTo(new Point(c.X + r * Math.Cos(a0 + 5.5 * Math.PI / 180), c.Y - r * Math.Sin(a0 + 5.5 * Math.PI / 180)));
                gc.EndFigure(true);
            }
            var brush = new RadialGradientBrush { Center = new RelativePoint(c, RelativeUnit.Absolute), GradientOrigin = new RelativePoint(c, RelativeUnit.Absolute), RadiusX = new RelativeScalar(r, RelativeUnit.Absolute), RadiusY = new RelativeScalar(r, RelativeUnit.Absolute) };
            brush.GradientStops.Add(new GradientStop(Color.FromRgb(128, 128, 128), 0));
            brush.GradientStops.Add(new GradientStop(HsvColor.ToRgb(i * 5, 0.85, 0.85), 1));
            ctx.DrawGeometry(brush, null, g);
        }
        ctx.DrawEllipse(null, new Pen(Ui.Line, 1), c, r, r);
        var w = wheel();
        double a = w.hue * Math.PI / 180, d = w.sat / 100 * r;
        ctx.DrawEllipse(Brushes.White, new Pen(Brushes.Black, 1.2), new Point(c.X + d * Math.Cos(a), c.Y - d * Math.Sin(a)), 5, 5);
    }
    void Set(Point p, bool fine)
    {
        double r = Math.Min(Bounds.Width, Bounds.Height) / 2 - 2; var c = new Point(Bounds.Width / 2, Bounds.Height / 2);
        double dx = p.X - c.X, dy = c.Y - p.Y;
        var w = wheel();
        w.hue = Math.Round(((Math.Atan2(dy, dx) * 180 / Math.PI) + 360) % 360);
        w.sat = Math.Round(Math.Clamp(Math.Sqrt(dx * dx + dy * dy) / r * 100, 0, 100));
        S.Live(); InvalidateVisual();
    }
    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        if (e.ClickCount == 2) { var w = wheel(); w.hue = 0; w.sat = 0; S.Commit("Colour Grading"); return; }
        dragging = true; e.Pointer.Capture(this); S.Interacting = true; Set(e.GetPosition(this), false);
    }
    protected override void OnPointerMoved(PointerEventArgs e) { if (dragging) Set(e.GetPosition(this), false); }
    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        if (!dragging) return; dragging = false; e.Pointer.Capture(null); S.Interacting = false; S.Commit("Colour Grading");
    }
}
