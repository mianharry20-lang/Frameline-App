import SwiftUI

extension AppState {
    /// Opens Survey with the selected photos (or the AI Cull group of the active photo when only one is selected).
    func startSurvey(_ ids: [UUID]? = nil) {
        var list = ids ?? visible.map(\.id).filter { selection.contains($0) }
        if list.count < 2, ids == nil, let g = active?.cull?.group, g > 0 { startGroupSurvey(g); return }
        if list.count < 2 { list = Array(visible.prefix(6).map(\.id)) }
        guard !list.isEmpty else { flash("Select two or more photos to compare"); return }
        if module != .library { setModule(.library) }
        surveyGroup = nil
        surveyIDs = list
        if activeID == nil || !list.contains(activeID!) { setActive(list[0], keepSelection: true) }
    }

    /// AI Cull groups in capture order.
    var cullGroups: [Int] {
        guard let lib = library else { return [] }
        var seen = Set<Int>(), out: [Int] = []
        for p in lib.photos.sorted(by: { $0.captured < $1.captured }) {
            if let g = p.cull?.group, g > 0, seen.insert(g).inserted { out.append(g) }
        }
        return out
    }

    func startGroupSurvey(_ group: Int? = nil) {
        guard let lib = library else { return }
        let groups = cullGroups
        guard let g = group ?? groups.first else { flash("No similar groups yet: run AI Cull first"); return }
        let ids = lib.photos.filter { $0.cull?.group == g }
            .sorted { ($0.cull?.score ?? 0) > ($1.cull?.score ?? 0) }.map(\.id)
        guard !ids.isEmpty else { return }
        if module != .library { setModule(.library) }
        surveyGroup = g
        surveyIDs = ids
        setActive(ids[0], keepSelection: true)
        selection = Set(ids)
    }

    func surveyStepGroup(_ d: Int) {
        let groups = cullGroups
        guard !groups.isEmpty else { return }
        let i = surveyGroup.flatMap { groups.firstIndex(of: $0) } ?? -1
        let n = max(0, min(groups.count - 1, i + d))
        startGroupSurvey(groups[n])
    }

    func surveyRemove(_ id: UUID) {
        guard var ids = surveyIDs, let i = ids.firstIndex(of: id) else { return }
        ids.remove(at: i)
        selection.remove(id)
        if ids.isEmpty { endSurvey(); return }
        surveyIDs = ids
        if activeID == id { setActive(ids[min(i, ids.count - 1)], keepSelection: true) }
    }

    /// Picks `id` and rejects every other photo in the survey.
    func surveyKeepOnly(_ id: UUID) {
        guard let lib = library, let ids = surveyIDs else { return }
        for x in ids { lib.update(x) { $0.flag = x == id ? 1 : -1 } }
        lib.scheduleSave()
        flash("Kept 1, rejected \(ids.count - 1)")
    }

    func endSurvey() {
        surveyIDs = nil
        surveyGroup = nil
    }
}
