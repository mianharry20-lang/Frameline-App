import SwiftUI
import Photos

/// Export: choose a preset, render, then save to Photos or share (WhatsApp, AirDrop, Files…).
struct ExportTab: View {
    @EnvironmentObject var app: AppState
    @State private var preset = ExportPreset.available.first { $0.name.hasPrefix("Instagram Reel") } ?? ExportPreset.available[0]
    @State private var inOut = false
    @State private var saved: Set<UUID> = []

    static var folder: URL {
        let f = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let s = app.seq {
                    Card {
                        Text(s.name).font(.headline)
                        Text(String(format: "%d×%d · %@ fps · %.1f s%@", s.width, s.height, s.rate.label, s.rate.seconds(s.duration), s.isPortrait ? " · portrait" : ""))
                            .font(.caption).foregroundStyle(FF.dim)
                    }
                    Card(title: "Preset") {
                        ForEach(ExportPreset.available) { p in
                            Button { preset = p } label: {
                                HStack(alignment: .top) {
                                    Image(systemName: preset == p ? "largecircle.fill.circle" : "circle").foregroundStyle(preset == p ? FF.tint(.deliver) : FF.dim)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(p.name).font(.system(size: 14, weight: .medium)).foregroundStyle(FF.text)
                                        Text(p.detail).font(.caption).foregroundStyle(FF.dim)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if s.inPoint != nil && s.outPoint != nil { Toggle("Only In → Out", isOn: $inOut) }
                    }
                    Button {
                        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .medium)
                            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
                        let url = Self.folder.appendingPathComponent("\(app.safeName(s.name)) \(stamp).\(preset.ext)")
                        app.export(preset, to: url, inOutOnly: inOut)
                    } label: { Label("Export", systemImage: "square.and.arrow.up.on.square") }
                    .buttonStyle(PillButtonStyle(prominent: true, color: FF.tint(.deliver)))
                    .disabled(s.clips.isEmpty)
                } else {
                    Text("Nothing to export yet.").foregroundStyle(FF.dim).padding(.top, 40)
                }
                ForEach(app.exportJobs.reversed()) { j in jobCard(j) }
            }
            .padding(12)
        }
    }

    func jobCard(_ j: AppState.ExportJob) -> some View {
        Card {
            Text(j.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            if !j.done && !j.failed {
                ProgressView(value: j.progress)
                Text(j.state).font(.caption).foregroundStyle(FF.dim)
            } else if j.failed {
                Text(j.state).font(.caption).foregroundStyle(FF.bad)
            } else {
                HStack(spacing: 8) {
                    Button { saveToPhotos(j) } label: { Label(saved.contains(j.id) ? "Saved" : "Save to Photos", systemImage: saved.contains(j.id) ? "checkmark" : "photo.badge.plus") }
                        .buttonStyle(PillButtonStyle(prominent: !saved.contains(j.id))).disabled(saved.contains(j.id))
                    ShareLink(item: j.url) { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(PillButtonStyle())
                }
            }
        }
    }

    func saveToPhotos(_ j: AppState.ExportJob) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
            guard st == .authorized || st == .limited else {
                Task { @MainActor in app.status = "Allow Filmfang to add to Photos in Settings › Privacy › Photos." }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: j.url)
            }) { ok, err in
                Task { @MainActor in
                    if ok { saved.insert(j.id); app.status = "Saved to Photos." } else { app.status = "Could not save: \(err?.localizedDescription ?? "")" }
                }
            }
        }
    }
}
