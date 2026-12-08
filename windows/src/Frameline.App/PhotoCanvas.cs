using Avalonia.VisualTree;
using Avalonia.Styling;
using Avalonia.Platform.Storage;
using Avalonia.Controls.Primitives;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using Avalonia.Media.Imaging;

namespace Frameline.App;

/// The photo in Develop: zoom & pan, before/after split, and the crop, spot, mask and white-balance tools.
public sealed class PhotoCanvas : Control
{
    readonly AppState S = AppState.Current;
    WriteableBitmap? bmp, beforeBmp, zoomBmp;
    ImageF? bmpOf, beforeOf, zoomOf;
    public const double MaxZoom = 8;

    public PhotoCanvas()
    {
        ClipToBounds = true; Focusable = true;
        S.ImageChanged += Changed; S.SettingsChanged += InvalidateVisual; S.Changed += InvalidateVisual;
    }
    void Changed()
    {
        if (S.Rendered != bmpOf) { bmp = S.Rendered == null ? null : Ui.ToBitmap(S.Rendered); bmpOf = S.Rendered; }
        if (S.RenderedBefore != beforeOf) { beforeBmp = S.RenderedBefore == null ? null : Ui.ToBitmap(S.RenderedBefore); beforeOf = S.RenderedBefore; }
        if (S.ZoomRendered != zoomOf) { zoomBmp = S.ZoomRendered == null ? null : Ui.ToBitmap(S.ZoomRendered); zoomOf = S.ZoomRendered; }
        InvalidateVisual();
    }

    // MARK: geometry of the view
    /// Output size in original-photo pixels (zoom 1 = one photo pixel per screen pixel).
    (double w, double h) OutputOriginal
    {
        get
        {
            var r = S.Rendered; var p = S.Active; var src = S.Proxy;
            if (r == null || p == null || src == null) return (1, 1);
            double k = (Math.Max(p.width, p.height) > 0 ? Math.Max(p.width, p.height) : src.Long) / (double)Math.Max(1, S.RenderedInputLong);
            return (r.W * k, r.H * k);
        }
    }
    double Scale => TopLevel.GetTopLevel(this)?.RenderScaling ?? 1;
    public double FitZoom { get { var (w, h) = OutputOriginal; var b = Bounds; return Math.Min((b.Width - 40) * Scale / w, (b.Height - 40) * Scale / h); } }

    /// Where the photo is drawn, in view coordinates.
    public Rect PhotoRect
    {
        get
        {
            var (ow, oh) = OutputOriginal; var b = Bounds;
            if (S.Zoom is not double z)
            {
                double f = FitZoom / Scale, w = ow * f, h = oh * f;
                return new Rect((b.Width - w) / 2, (b.Height - h) / 2, w, h);
            }
            double W = ow * z / Scale, H = oh * z / Scale;
            var p = ClampPan(S.Pan, z);
            double x0 = W <= b.Width ? (b.Width - W) / 2 : b.Width / 2 - p.x * W;
            double y0 = H <= b.Height ? (b.Height - H) / 2 : b.Height / 2 - p.y * H;
            return new Rect(x0, y0, W, H);
        }
    }
    (double x, double y) ClampPan((double x, double y) p, double z)
    {
        var (ow, oh) = OutputOriginal; var b = Bounds;
        double w = ow * z / Scale, h = oh * z / Scale;
        static double c(double x, double img, double view) { if (img <= view || img <= 0) return 0.5; double m = view / 2 / img; return Math.Clamp(x, m, 1 - m); }
        return (c(p.x, w, b.Width), c(p.y, h, b.Height));
    }

    public void SetZoom(double? z, Point? anchor = null)
    {
        if (S.Tool == Tool.Crop) return;
        var b = Bounds;
        if (z is not double nz || nz <= FitZoom * 1.001) { if (S.Zoom != null) { S.Zoom = null; S.ZoomRendered = null; InvalidateVisual(); } return; }
        nz = Math.Min(nz, MaxZoom);
        lastZoom = nz;
        var a = anchor ?? new Point(b.Width / 2, b.Height / 2);
        var cur = PhotoRect;
        double nx = Math.Clamp((a.X - cur.X) / Math.Max(cur.Width, 1), 0, 1), ny = Math.Clamp((a.Y - cur.Y) / Math.Max(cur.Height, 1), 0, 1);
        var (ow, oh) = OutputOriginal;
        double W = ow * nz / Scale, H = oh * nz / Scale;
        S.Pan = ClampPan(((b.Width / 2 - (a.X - nx * W)) / W, (b.Height / 2 - (a.Y - ny * H)) / H), nz);
        S.Zoom = nz;
        S.ScheduleRender();
        InvalidateVisual();
    }
    double? lastZoom;
    public void ZoomBy(double f, Point? anchor = null) => SetZoom((S.Zoom ?? FitZoom) * f, anchor ?? hover);
    public void ToggleZoom(Point? at = null) { if (S.Zoom != null) SetZoom(null); else SetZoom(lastZoom is double l && l > FitZoom * 1.001 ? l : 1, at); }

    // conversions: view point ↔ output-normalised ↔ source-normalised
    (double x, double y) ViewToOut(Point p) { var r = PhotoRect; return ((p.X - r.X) / r.Width, (p.Y - r.Y) / r.Height); }
    Point OutToView(double x, double y) { var r = PhotoRect; return new Point(r.X + x * r.Width, r.Y + y * r.Height); }
    Frameline.Engine.Geometry Geo => new(S.Settings, S.Proxy?.W ?? 1, S.Proxy?.H ?? 1, S.Tool == Tool.Crop);
    (double x, double y) ViewToSrc(Point p) { var o = ViewToOut(p); var q = Geo.OutToSrc(new PointD(o.x, o.y)); return (q.X, q.Y); }
    Point SrcToView(double x, double y) { var q = Geo.SrcToOut(new PointD(x, y)); return OutToView(q.X, q.Y); }
    /// Screen pixels per unit of source width (for radii stored in source-width units).
    double SrcWidthPx { get { var a = SrcToView(0.5, 0.5); var b = SrcToView(0.6, 0.5); return Math.Max(1, Math.Sqrt(Math.Pow(b.X - a.X, 2) + Math.Pow(b.Y - a.Y, 2)) * 10); } }

    // MARK: drawing
    public override void Render(DrawingContext ctx)
    {
        var b = new Rect(Bounds.Size);
        ctx.FillRectangle(Ui.Canvas, b);
        var useZoom = S.Zoom != null && zoomBmp != null && S.ZoomIsCurrent && !S.Interacting;
        var img = useZoom ? zoomBmp : bmp;
        if (img == null)
        {
            var t = new FormattedText(S.Active == null ? "Choose a photo in the Library" : "Loading…", System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight, Typeface.Default, 14, Ui.Dim);
            ctx.DrawText(t, new Point((b.Width - t.Width) / 2, (b.Height - t.Height) / 2));
            return;
        }
        var r = PhotoRect;
        var mode = (S.Zoom ?? FitZoom) >= 2 ? BitmapInterpolationMode.None : BitmapInterpolationMode.HighQuality;
        using (ctx.PushRenderOptions(new RenderOptions { BitmapInterpolationMode = mode }))
        {
            ctx.DrawImage(img, new Rect(img.Size), r);
            if (S.Split && beforeBmp != null && S.Tool != Tool.Crop)
            {
                double sx = b.Width * S.SplitPos;
                if (sx > r.X)
                {
                    var clip = new Rect(r.X, r.Y, Math.Max(0, Math.Min(sx, r.Right) - r.X), r.Height);
                    using (ctx.PushClip(clip)) ctx.DrawImage(beforeBmp, new Rect(beforeBmp.Size), r);
                }
                ctx.DrawLine(new Pen(Brushes.White, 1.5), new Point(sx, 0), new Point(sx, b.Height));
                var h = new Rect(sx - 9, b.Height / 2 - 18, 18, 36);
                ctx.DrawRectangle(Brushes.White, null, h, 4, 4);
                Tag(ctx, "Before", new Point(Math.Max(8, sx - 70), 10)); Tag(ctx, "After", new Point(Math.Min(b.Width - 60, sx + 12), 10));
            }
        }
        if (S.Before && !S.Split) Tag(ctx, "Before", new Point(10, 10));
        switch (S.Tool)
        {
            case Tool.Crop: DrawCrop(ctx, r); break;
            case Tool.Spot: DrawSpots(ctx); break;
            case Tool.Mask: DrawMasks(ctx); break;
        }
        if (S.Zoom is double z) Tag(ctx, $"{z * 100:F0} %", new Point(b.Width - 70, b.Height - 30));
    }

    static void Tag(DrawingContext ctx, string s, Point p)
    {
        var t = new FormattedText(s, System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight, Typeface.Default, 11.5, Brushes.White);
        ctx.DrawRectangle(new SolidColorBrush(Color.FromArgb(150, 0, 0, 0)), null, new Rect(p.X - 6, p.Y - 3, t.Width + 12, t.Height + 6), 4, 4);
        ctx.DrawText(t, p);
    }

    static readonly Pen white = new(Brushes.White, 1.2), dash = new(Brushes.White, 1, new DashStyle(new double[] { 4, 3 }, 0)), shadow = new(new SolidColorBrush(Color.FromArgb(140, 0, 0, 0)), 3);
    static void Handle(DrawingContext ctx, Point p, double s = 5, bool on = true)
    {
        ctx.DrawEllipse(on ? Brushes.White : Brushes.Black, new Pen(on ? Brushes.Black : Brushes.White, 1.2), p, s, s);
    }

    Rect CropViewRect(Rect r)
    {
        var c = S.Settings.crop;
        return new Rect(r.X + c.x * r.Width, r.Y + c.y * r.Height, c.w * r.Width, c.h * r.Height);
    }
    void DrawCrop(DrawingContext ctx, Rect r)
    {
        var c = CropViewRect(r);
        var dim = new SolidColorBrush(Color.FromArgb(150, 0, 0, 0));
        ctx.FillRectangle(dim, new Rect(r.X, r.Y, r.Width, c.Y - r.Y));
        ctx.FillRectangle(dim, new Rect(r.X, c.Bottom, r.Width, r.Bottom - c.Bottom));
        ctx.FillRectangle(dim, new Rect(r.X, c.Y, c.X - r.X, c.Height));
        ctx.FillRectangle(dim, new Rect(c.Right, c.Y, r.Right - c.Right, c.Height));
        ctx.DrawRectangle(null, white, c);
        var thin = new Pen(new SolidColorBrush(Color.FromArgb(120, 255, 255, 255)), 0.8);
        for (int i = 1; i < 3; i++)
        {
            ctx.DrawLine(thin, new Point(c.X + c.Width * i / 3, c.Y), new Point(c.X + c.Width * i / 3, c.Bottom));
            ctx.DrawLine(thin, new Point(c.X, c.Y + c.Height * i / 3), new Point(c.Right, c.Y + c.Height * i / 3));
        }
        foreach (var p in CropHandles(c)) ctx.FillRectangle(Brushes.White, new Rect(p.X - 4, p.Y - 4, 8, 8));
    }
    static Point[] CropHandles(Rect c) => new[] { c.TopLeft, new Point(c.Center.X, c.Y), c.TopRight, new Point(c.Right, c.Center.Y), c.BottomRight, new Point(c.Center.X, c.Bottom), c.BottomLeft, new Point(c.X, c.Center.Y) };

    void DrawSpots(DrawingContext ctx)
    {
        double k = SrcWidthPx;
        foreach (var sp in S.Settings.spots)
        {
            var d = SrcToView(sp.x, sp.y); var s = SrcToView(sp.sx, sp.sy); double rr = sp.r * k;
            bool on = sp.id == S.SelectedSpot;
            ctx.DrawEllipse(null, shadow, d, rr, rr); ctx.DrawEllipse(null, on ? white : dash, d, rr, rr);
            if (on) { ctx.DrawEllipse(null, dash, s, rr, rr); ctx.DrawLine(dash, d, s); }
        }
        if (hover is Point h && dragging == null) ctx.DrawEllipse(null, dash, h, S.SpotSize * k, S.SpotSize * k);
    }

    void DrawMasks(DrawingContext ctx)
    {
        double k = SrcWidthPx;
        foreach (var m in S.Settings.masks)
        {
            bool on = m.id == S.SelectedMask;
            if (m.kind == MaskKind.Radial)
            {
                var c = SrcToView(m.cx, m.cy);
                if (on)
                {
                    var t = Matrix.CreateTranslation(-c.X, -c.Y) * Matrix.CreateRotation(-m.angle * Math.PI / 180) * Matrix.CreateTranslation(c.X, c.Y);
                    using (ctx.PushTransform(t))
                    {
                        ctx.DrawEllipse(null, shadow, c, m.rx * k, m.ry * k);
                        ctx.DrawEllipse(null, white, c, m.rx * k, m.ry * k);
                        double fe = 1 - Math.Min(0.98, m.feather / 100);
                        ctx.DrawEllipse(null, dash, c, m.rx * k * fe, m.ry * k * fe);
                    }
                    foreach (var hp in RadialHandles(m, k)) Handle(ctx, hp, 4.5);
                }
                Handle(ctx, c, 6, on);
            }
            else if (m.kind == MaskKind.Linear)
            {
                var a = SrcToView(m.x0, m.y0); var b = SrcToView(m.x1, m.y1);
                if (on)
                {
                    double dx = b.X - a.X, dy = b.Y - a.Y, len = Math.Max(1, Math.Sqrt(dx * dx + dy * dy)), nx = -dy / len * 2000, ny = dx / len * 2000;
                    ctx.DrawLine(white, new Point(a.X - nx, a.Y - ny), new Point(a.X + nx, a.Y + ny));
                    ctx.DrawLine(dash, new Point(b.X - nx, b.Y - ny), new Point(b.X + nx, b.Y + ny));
                    ctx.DrawLine(dash, a, b);
                    Handle(ctx, b, 4.5);
                }
                Handle(ctx, a, 6, on);
            }
            else if (m.kind == MaskKind.Brush && on && hover is Point h)
            {
                double rr = S.BrushSize * k;
                ctx.DrawEllipse(null, white, h, rr, rr);
                ctx.DrawEllipse(null, dash, h, rr * (1 - m.feather / 200), rr * (1 - m.feather / 200));
            }
        }
    }
    Point[] RadialHandles(Mask m, double k)
    {
        var c = SrcToView(m.cx, m.cy); double a = -m.angle * Math.PI / 180, ca = Math.Cos(a), sa = Math.Sin(a);
        Point at(double u, double v) => new(c.X + u * ca - v * sa, c.Y + u * sa + v * ca);
        return new[] { at(m.rx * k, 0), at(-m.rx * k, 0), at(0, m.ry * k), at(0, -m.ry * k) };
    }

    // MARK: input
    Point? hover; string? dragging; Point dragStart; (double x, double y) panStart; CropRect? cropStart; double angleStart;
    Mask? maskStart; Spot? spotStart; bool moved;

    protected override void OnPointerMoved(PointerEventArgs e)
    {
        var p = e.GetPosition(this); hover = p;
        if (dragging != null) { Drag(p, e.KeyModifiers); moved = true; }
        else if (S.Tool is Tool.Spot or Tool.Mask) InvalidateVisual();
        UpdateCursor(p);
    }
    protected override void OnPointerExited(PointerEventArgs e) { hover = null; InvalidateVisual(); }
    protected override void OnPointerWheelChanged(PointerWheelEventArgs e)
    {
        if (S.Tool == Tool.Crop) return;
        ZoomBy(e.Delta.Y > 0 ? 1.15 : 1 / 1.15, e.GetPosition(this));
        e.Handled = true;
    }

    protected override void OnPointerPressed(PointerPressedEventArgs e)
    {
        Focus();
        var p = e.GetPosition(this); dragStart = p; moved = false;
        if (S.Rendered == null) return;
        var r = PhotoRect;
        if (S.Split && Math.Abs(p.X - Bounds.Width * S.SplitPos) < 10 && S.Tool != Tool.Crop) { dragging = "split"; e.Pointer.Capture(this); return; }
        switch (S.Tool)
        {
            case Tool.WB:
                if (r.Contains(p)) { var q = ViewToSrc(p); if (q.x >= 0 && q.x <= 1 && q.y >= 0 && q.y <= 1) S.PickWhiteBalance(q.x, q.y); }
                return;
            case Tool.Crop:
            {
                var c = CropViewRect(r); cropStart = SettingsJson.Decode<CropRect>(SettingsJson.Encode(S.Settings.crop)); angleStart = S.Settings.angle;
                var hs = CropHandles(c);
                for (int i = 0; i < hs.Length; i++) if (Dist(hs[i], p) < 12) { dragging = "crop" + i; break; }
                dragging ??= c.Contains(p) ? "cropmove" : "croprotate";
                e.Pointer.Capture(this);
                S.Interacting = dragging == "croprotate";
                return;
            }
            case Tool.Spot:
            {
                double k = SrcWidthPx;
                foreach (var sp in S.Settings.spots.AsEnumerable().Reverse())
                {
                    if (sp.id == S.SelectedSpot && Dist(SrcToView(sp.sx, sp.sy), p) < sp.r * k) { dragging = "spotsrc"; spotStart = sp; break; }
                    if (Dist(SrcToView(sp.x, sp.y), p) < sp.r * k) { dragging = "spot"; spotStart = sp; S.SelectedSpot = sp.id; break; }
                }
                if (dragging == null && r.Contains(p))
                {
                    var q = ViewToSrc(p); double rr = S.SpotSize;
                    var (W, H) = S.FrameSize;
                    double off = rr * 2.6, sx = q.x + off, sy = q.y;
                    if (sx + rr > 1) sx = q.x - off;
                    var sp = new Spot { x = q.x, y = q.y, sx = sx, sy = Math.Clamp(sy, rr * W / H, 1 - rr * W / H), r = rr, heal = S.SpotHeal };
                    S.Settings.spots.Add(sp); S.SelectedSpot = sp.id; S.Commit("Spot Removal");
                    S.Raise();
                    return;
                }
                if (dragging != null) e.Pointer.Capture(this);
                InvalidateVisual();
                return;
            }
            case Tool.Mask:
            {
                var m = S.CurrentMask; double k = SrcWidthPx;
                // pick another mask by its pin
                foreach (var o in S.Settings.masks)
                {
                    var pin = o.kind == MaskKind.Radial ? SrcToView(o.cx, o.cy) : o.kind == MaskKind.Linear ? SrcToView(o.x0, o.y0) : (Point?)null;
                    if (pin is Point pp && Dist(pp, p) < 9 && o != m) { S.SelectedMask = o.id; S.Raise(); S.ScheduleRender(); return; }
                }
                if (m == null) break;
                maskStart = SettingsJson.Decode<Mask>(SettingsJson.Encode(m));
                if (m.kind == MaskKind.Radial)
                {
                    var hs = RadialHandles(m, k);
                    for (int i = 0; i < 4; i++) if (Dist(hs[i], p) < 9) dragging = "radial" + i;
                    dragging ??= Dist(SrcToView(m.cx, m.cy), p) < 12 || InEllipse(m, p, k) ? "radialmove" : null;
                }
                else if (m.kind == MaskKind.Linear)
                {
                    if (Dist(SrcToView(m.x1, m.y1), p) < 10) dragging = "lin1";
                    else if (Dist(SrcToView(m.x0, m.y0), p) < 10) dragging = "lin0";
                    else { var q = ViewToSrc(p); m.x0 = q.x; m.y0 = q.y; m.x1 = q.x; m.y1 = q.y; dragging = "lin1"; }
                }
                else if (m.kind == MaskKind.Brush) { dragging = "brush"; Dab(m, p, e.KeyModifiers); }
                if (dragging != null) { e.Pointer.Capture(this); S.Interacting = true; }
                return;
            }
        }
        // no tool: drag pans when zoomed, click toggles zoom
        dragging = "pan"; panStart = S.Pan; e.Pointer.Capture(this);
    }

    bool InEllipse(Mask m, Point p, double k)
    {
        var c = SrcToView(m.cx, m.cy); double a = m.angle * Math.PI / 180, dx = p.X - c.X, dy = p.Y - c.Y;
        double u = (dx * Math.Cos(a) - dy * Math.Sin(a)) / Math.Max(1, m.rx * k), v = (dx * Math.Sin(a) + dy * Math.Cos(a)) / Math.Max(1, m.ry * k);
        return u * u + v * v < 1;
    }
    static double Dist(Point a, Point b) => Math.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y));

    void Dab(Mask m, Point p, KeyModifiers mods)
    {
        var q = ViewToSrc(p); var (W, H) = S.FrameSize;
        if (m.dabs.Count > 0)
        {
            var last = m.dabs[^1];
            double dd = Math.Sqrt(Math.Pow((q.x - last.x) * W, 2) + Math.Pow((q.y - last.y) * H, 2)) / W;
            if (dd < S.BrushSize * 0.25) return;
        }
        m.dabs.Add(new BrushDab { x = q.x, y = q.y, r = S.BrushSize, flow = S.BrushFlow, erase = S.BrushErase || mods.HasFlag(KeyModifiers.Alt) });
        S.Live();
    }

    void Drag(Point p, KeyModifiers mods)
    {
        var r = PhotoRect;
        double dxv = p.X - dragStart.X, dyv = p.Y - dragStart.Y;
        if (dragging == "split") { S.SplitPos = Math.Clamp(p.X / Bounds.Width, 0, 1); InvalidateVisual(); return; }
        if (dragging == "pan")
        {
            if (S.Zoom is double z)
            {
                var (ow, oh) = OutputOriginal;
                S.Pan = ClampPan((panStart.x - dxv / (ow * z / Scale), panStart.y - dyv / (oh * z / Scale)), z);
                InvalidateVisual();
            }
            return;
        }
        if (dragging!.StartsWith("crop") && cropStart != null)
        {
            var c0 = cropStart; var c = S.Settings.crop;
            double dx = dxv / r.Width, dy = dyv / r.Height;
            if (dragging == "croprotate")
            {
                var center = CropViewRect(r).Center;
                double a0 = Math.Atan2(dragStart.Y - center.Y, dragStart.X - center.X), a1 = Math.Atan2(p.Y - center.Y, p.X - center.X);
                S.Settings.angle = Math.Clamp(Math.Round((angleStart + (a1 - a0) * 180 / Math.PI) * 10) / 10, -45, 45);
                S.Live(); return;
            }
            if (dragging == "cropmove")
            {
                c.x = Math.Clamp(c0.x + dx, 0, 1 - c0.w); c.y = Math.Clamp(c0.y + dy, 0, 1 - c0.h);
                InvalidateVisual(); return;
            }
            int h = int.Parse(dragging[4..]);
            double x0 = c0.x, y0 = c0.y, x1 = c0.x + c0.w, y1 = c0.y + c0.h;
            if (h is 0 or 6 or 7) x0 = Math.Clamp(x0 + dx, 0, x1 - 0.02);
            if (h is 2 or 3 or 4) x1 = Math.Clamp(x1 + dx, x0 + 0.02, 1);
            if (h is 0 or 1 or 2) y0 = Math.Clamp(y0 + dy, 0, y1 - 0.02);
            if (h is 4 or 5 or 6) y1 = Math.Clamp(y1 + dy, y0 + 0.02, 1);
            if (S.CropRatio is double ratio)
            {
                var (W, H) = S.FrameSize;
                double w = (x1 - x0) * W, hh = (y1 - y0) * H;
                if (h is 1 or 5) w = hh * ratio; else hh = w / ratio;
                double nw = w / W, nh = hh / H;
                if (nw > 1) { nw = 1; nh = W / ratio / H; }
                if (nh > 1) { nh = 1; nw = H * ratio / W; }
                if (h is 0 or 6 or 7) x0 = x1 - nw; else if (h is 1 or 5) { double cx = (c0.x + c0.w / 2); x0 = cx - nw / 2; } x1 = x0 + nw;
                if (h is 0 or 1 or 2) y0 = y1 - nh; else if (h is 3 or 7) { double cy = c0.y + c0.h / 2; y0 = cy - nh / 2; } y1 = y0 + nh;
                if (x0 < 0) { x1 -= x0; x0 = 0; } if (x1 > 1) { x0 -= x1 - 1; x1 = 1; }
                if (y0 < 0) { y1 -= y0; y0 = 0; } if (y1 > 1) { y0 -= y1 - 1; y1 = 1; }
            }
            c.x = Math.Max(0, x0); c.y = Math.Max(0, y0); c.w = Math.Min(1 - c.x, x1 - x0); c.h = Math.Min(1 - c.y, y1 - y0);
            InvalidateVisual(); return;
        }
        if ((dragging == "spot" || dragging == "spotsrc") && spotStart != null)
        {
            var q = ViewToSrc(p);
            if (dragging == "spot") { double ox = spotStart.sx - spotStart.x, oy = spotStart.sy - spotStart.y; spotStart.x = q.x; spotStart.y = q.y; spotStart.sx = q.x + ox; spotStart.sy = q.y + oy; }
            else { spotStart.sx = q.x; spotStart.sy = q.y; }
            S.Interacting = true; S.Live(); return;
        }
        var m = S.CurrentMask; if (m == null || maskStart == null) return;
        double k = SrcWidthPx;
        if (dragging == "radialmove") { var q = ViewToSrc(p); var q0 = ViewToSrc(dragStart); m.cx = maskStart.cx + q.x - q0.x; m.cy = maskStart.cy + q.y - q0.y; }
        else if (dragging!.StartsWith("radial"))
        {
            int i = int.Parse(dragging[6..]);
            var c = SrcToView(m.cx, m.cy); double a = m.angle * Math.PI / 180, dx = p.X - c.X, dy = p.Y - c.Y;
            double u = dx * Math.Cos(a) - dy * Math.Sin(a), v = dx * Math.Sin(a) + dy * Math.Cos(a);
            if (i < 2) m.rx = Math.Max(0.01, Math.Abs(u) / k); else m.ry = Math.Max(0.01, Math.Abs(v) / k);
            if (mods.HasFlag(KeyModifiers.Shift)) { if (i < 2) m.ry = m.rx; else m.rx = m.ry; }
        }
        else if (dragging == "lin0") { var q = ViewToSrc(p); double ox = m.x1 - m.x0, oy = m.y1 - m.y0; m.x0 = q.x; m.y0 = q.y; m.x1 = q.x + ox; m.y1 = q.y + oy; }
        else if (dragging == "lin1") { var q = ViewToSrc(p); m.x1 = q.x; m.y1 = q.y; }
        else if (dragging == "brush") { Dab(m, p, mods); return; }
        S.Live();
    }

    protected override void OnPointerReleased(PointerReleasedEventArgs e)
    {
        var was = dragging; dragging = null; e.Pointer.Capture(null);
        S.Interacting = false;
        if (was == null) return;
        if (was == "pan")
        {
            if (!moved && e.InitialPressMouseButton == MouseButton.Left) ToggleZoom(e.GetPosition(this));
            else S.ScheduleRender();
            return;
        }
        if (was == "split") return;
        if (was.StartsWith("crop")) { if (was == "croprotate") S.ScheduleRender(); S.Raise(); InvalidateVisual(); return; }
        if (was.StartsWith("spot")) { if (moved) S.Commit("Move Spot"); return; }
        if (moved || was == "brush") S.Commit(was == "brush" ? "Brush" : "Edit " + (S.CurrentMask?.name ?? "Mask"));
        else S.ScheduleRender();
    }

    void UpdateCursor(Point p)
    {
        var c = S.Tool switch
        {
            Tool.WB or Tool.Spot => StandardCursorType.Cross,
            Tool.Mask => S.CurrentMask?.kind == MaskKind.Brush ? StandardCursorType.Cross : StandardCursorType.Hand,
            Tool.Crop => CropViewRect(PhotoRect).Contains(p) ? StandardCursorType.SizeAll : StandardCursorType.Hand,
            _ => S.Zoom != null ? StandardCursorType.Hand : StandardCursorType.Arrow,
        };
        Cursor = new Cursor(c);
    }
}
