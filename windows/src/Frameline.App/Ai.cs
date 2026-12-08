

namespace Frameline.App;

/// On-device AI (faces, eyes, subject / people / sky masks). Filled in by OnnxAi when its models are installed.
public interface IAi
{
    /// A soft mask (0…1) the size of `src`, or null when nothing was found.
    Plane? MakeMask(string kind, ImageF src, List<int>? people, List<string>? parts);
    /// Number of people found (for the people picker), with their boxes in normalised top-left coordinates.
    List<RectD> FindPeople(ImageF src);
}

public static class Ai
{
    public static IAi? Instance;
}
