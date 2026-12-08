import Foundation

/// Client proofing: a web page the client opens on any phone or computer (no internet, no account).
/// They heart the photos they like and send back a code: [BILDFANG-PICKS|gallery id|name|1-3,7,12].
/// The gallery is remembered as a collection whose id is the gallery id, so numbers map back to photos.
/// Same page and code as the Windows app.
enum Proofing {
    static let collectionPrefix = "Client Gallery · "

    static func template() -> String? {
        guard let u = Bundle.main.url(forResource: "proofing", withExtension: "html") else { return nil }
        return try? String(contentsOf: u, encoding: .utf8)
    }

    /// The page with its data filled in. srcs[i] ("photos/001.jpg" or a data: URI) is photo number i + 1.
    static func page(template t: String, id: String, title: String, by: String, srcs: [String]) -> String? {
        let data: [String: Any] = ["id": id, "title": title, "by": by,
                                   "photos": srcs.enumerated().map { ["n": $0.offset + 1, "src": $0.element] as [String: Any] }]
        guard let d = try? JSONSerialization.data(withJSONObject: data, options: [.withoutEscapingSlashes]), var json = String(data: d, encoding: .utf8),
              let a = t.range(of: "/*DATA*/"), let b = t.range(of: "/*END*/", range: a.upperBound..<t.endIndex) else { return nil }
        json = json.replacingOccurrences(of: "</", with: "<\\/")
        return String(t[..<a.upperBound]) + json + String(t[b.lowerBound...])
    }

    struct Picks { var galleryID: String; var who: String; var numbers: [Int] }

    static func parse(_ text: String) -> [Picks] {
        guard let re = try? NSRegularExpression(pattern: #"\[BILDFANG-PICKS\|([A-Za-z0-9_-]+)\|([^|\]]*)\|([0-9,\-\s]*)\]"#) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            var nums = Set<Int>()
            for part in ns.substring(with: m.range(at: 3)).split(separator: ",") {
                let ab = part.trimmingCharacters(in: .whitespaces).split(separator: "-")
                if ab.count == 2, let a = Int(ab[0]), let b = Int(ab[1]), a <= b, b - a < 100_000 { for k in a...b { nums.insert(k) } }
                else if ab.count == 1, let one = Int(ab[0]) { nums.insert(one) }
            }
            let who = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            return Picks(galleryID: ns.substring(with: m.range(at: 1)), who: who.isEmpty ? "client" : who, numbers: nums.filter { $0 > 0 }.sorted())
        }
    }

    static func ranges(_ numbers: [Int]) -> String {
        let s = Array(Set(numbers)).sorted(); var out: [String] = []; var i = 0
        while i < s.count {
            var j = i; while j + 1 < s.count && s[j + 1] == s[j] + 1 { j += 1 }
            out.append(j > i + 1 ? "\(s[i])-\(s[j])" : j == i + 1 ? "\(s[i]),\(s[j])" : "\(s[i])")
            i = j + 1
        }
        return out.joined(separator: ",")
    }

    @MainActor static func remember(_ lib: Library, title: String, ids: [UUID]) -> PhotoCollection {
        let c = PhotoCollection(name: collectionPrefix + title, photoIDs: ids)
        lib.collections.append(c); lib.scheduleSave()
        return c
    }

    struct Applied { var gallery: String; var who: String; var found: Int; var missing: Int; var collection: UUID? }

    /// Marks the picked photos as Picks and gathers them in a collection “Picks · name · gallery”.
    @MainActor static func apply(_ lib: Library, text: String) -> [Applied] {
        var res: [Applied] = []
        for pk in parse(text) {
            guard let gid = UUID(uuidString: pk.galleryID), let g = lib.collections.first(where: { $0.id == gid }) else {
                res.append(Applied(gallery: "", who: pk.who, found: 0, missing: pk.numbers.count, collection: nil)); continue
            }
            let title = g.name.hasPrefix(collectionPrefix) ? String(g.name.dropFirst(collectionPrefix.count)) : g.name
            var ids: [UUID] = []; var missing = 0
            for n in pk.numbers {
                guard n <= g.photoIDs.count, lib.photo(g.photoIDs[n - 1]) != nil else { missing += 1; continue }
                let id = g.photoIDs[n - 1]
                lib.update(id) { $0.flag = 1 }; ids.append(id)
            }
            let name = "Picks · \(pk.who) · \(title)"
            if let i = lib.collections.firstIndex(where: { $0.name == name }) { lib.collections[i].photoIDs = ids }
            else { lib.collections.append(PhotoCollection(name: name, photoIDs: ids)) }
            res.append(Applied(gallery: title, who: pk.who, found: ids.count, missing: missing, collection: lib.collections.first { $0.name == name }?.id))
        }
        lib.scheduleSave()
        return res
    }
}
