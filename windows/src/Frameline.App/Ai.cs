
namespace Frameline.App;

/// On-device AI (faces, eyes, subject / people / sky masks). Filled in by OnnxAi when its models are installed.
public interface IAi
{
    /// A soft mask (0…1) the size of `src`, or null when nothing was found.
    Plane? MakeMask(string kind, ImageF src, List<int>? people, List<string>? parts);
    /// Number of people found (for the people picker), with their boxes in normalised top-left coordinates.
    List<RectD> FindPeople(ImageF src);
}

/// The ONNX models shipped in the Models folder next to the program.
public sealed class OnnxAi : IAi
{
    public readonly Frameline.Vision.VisionAi V;
    public OnnxAi(Frameline.Vision.VisionAi v) { V = v; }
    public Plane? MakeMask(string kind, ImageF src, List<int>? people, List<string>? parts) => V.MakeMask(kind, src, people, parts);
    public List<RectD> FindPeople(ImageF src) => V.FindPeople(src);
}

public static class Ai
{
    public static IAi? Instance;

    /// Turns on the AI when its models are installed (masks and face / closed-eye culling).
    public static void Start()
    {
        try
        {
            var v = Frameline.Vision.VisionAi.TryLoad();
            if (v == null) return;
            Instance = new OnnxAi(v);
            Culler.FaceFinder = v.FindFaces;
            // Balance Tone / Auto Tone use the faces to judge brightness on people
            Frameline.Engine.Engine.Shared.FaceDetector = img => v.FindFaces(img).Select(f => f.Box).ToList();
        }
        catch { Instance = null; Culler.FaceFinder = null; Frameline.Engine.Engine.Shared.FaceDetector = null; }
    }
}
