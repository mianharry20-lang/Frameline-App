using Frameline.Model;

namespace Frameline.Engine;

/// Groups faces into people across the library (on-device identity prints), keeping the names and
/// corrections the user made. Same rules as the Mac app.
public static class FaceGroups
{
    /// Two prints of the same person score at least this (cosine of unit vectors).
    public const double Same = 0.40;

    public static string Encode(float[] v)
    {
        float mx = v.Length == 0 ? 1 : Math.Max(1e-6f, v.Max(Math.Abs));
        return Convert.ToBase64String(v.Select(x => (byte)(sbyte)Math.Clamp((int)Math.Round(x / mx * 127), -127, 127)).ToArray());
    }
    public static float[] Decode(string s)
    {
        try
        {
            var b = Convert.FromBase64String(s);
            var v = b.Select(x => (float)(sbyte)x).ToArray();
            double n = Math.Sqrt(v.Sum(x => (double)x * x));
            return n > 0 ? v.Select(x => (float)(x / n)).ToArray() : v;
        }
        catch { return Array.Empty<float>(); }
    }
    public static double Cos(float[] a, float[] b)
    {
        if (a.Length != b.Length || a.Length == 0) return 0;
        double s = 0; for (int i = 0; i < a.Length; i++) s += a[i] * b[i];
        return s;
    }

    /// Gives every ungrouped face a person: the nearest named person when close enough, otherwise new people
    /// made from faces that look alike. Returns how many new people were made.
    public static int Group(Library lib)
    {
        var faces = lib.Photos.Where(p => p.faces != null).SelectMany(p => p.faces!).Where(f => f.print != "").ToList();
        var prints = faces.ToDictionary(f => f, f => Decode(f.print));
        // centroids of the people that exist
        var centres = new Dictionary<string, float[]>();
        foreach (var g in faces.Where(f => f.person != "" && f.person != "-").GroupBy(f => f.person))
            centres[g.Key] = Mean(g.Select(f => prints[f]));
        var loose = faces.Where(f => f.person == "").ToList();
        foreach (var f in loose)
        {
            var best = centres.Select(c => (c.Key, cos: Cos(prints[f], c.Value))).OrderByDescending(x => x.cos).FirstOrDefault();
            if (best.Key != null && best.cos >= Same) f.person = best.Key;
        }
        // the rest: greedy clusters
        var rest = loose.Where(f => f.person == "").ToList();
        var clusters = new List<(List<FaceRef> faces, float[] centre)>();
        foreach (var f in rest)
        {
            int bi = -1; double bc = Same;
            for (int i = 0; i < clusters.Count; i++) { double c = Cos(prints[f], clusters[i].centre); if (c >= bc) { bc = c; bi = i; } }
            if (bi < 0) clusters.Add((new List<FaceRef> { f }, prints[f]));
            else { clusters[bi].faces.Add(f); clusters[bi] = (clusters[bi].faces, Mean(clusters[bi].faces.Select(q => prints[q]))); }
        }
        int made = 0;
        int next = lib.People.Count + 1;
        foreach (var c in clusters.OrderByDescending(c => c.faces.Count))
        {
            var p = new PersonName { name = $"Person {next++}" };
            lib.People.Add(p); made++;
            foreach (var f in c.faces) f.person = p.id;
        }
        return made;
    }

    static float[] Mean(IEnumerable<float[]> vs)
    {
        float[]? s = null; int n = 0;
        foreach (var v in vs) { if (v.Length == 0) continue; s ??= new float[v.Length]; for (int i = 0; i < v.Length; i++) s[i] += v[i]; n++; }
        if (s == null) return Array.Empty<float>();
        double len = Math.Sqrt(s.Sum(x => (double)x * x));
        return s.Select(x => (float)(x / Math.Max(1e-9, len))).ToArray();
    }

    /// Photos that show this person.
    public static IEnumerable<Photo> PhotosOf(Library lib, string personId) => lib.Photos.Where(p => p.faces?.Any(f => f.person == personId) == true);

    public static void Merge(Library lib, string from, string into)
    {
        if (from == into) return;
        foreach (var p in lib.Photos) if (p.faces != null) foreach (var f in p.faces) if (f.person == from) f.person = into;
        lib.People.RemoveAll(x => x.id == from);
    }

    /// Takes a person's face out of one photo ("not this person"); it is not grouped again.
    public static void Remove(Photo p, string personId)
    {
        if (p.faces == null) return;
        foreach (var f in p.faces) if (f.person == personId) f.person = "-";
    }
}
