import SwiftUI
import AppKit

/// The app's name as installed (Bildfang, or Blickfang for the culling app).
var appDisplayName: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Bildfang"
}

/// Shown when no library is open (first start, or after Close Library), like the start screen of Photoshop or
/// Final Cut Pro: make a new library, open one, or pick one from the recent list.
struct LibraryHome: View {
    @EnvironmentObject var state: AppState
    let drive = LibraryLocations.googleDrive

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 54, height: 54)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appDisplayName).font(.system(size: 26, weight: .bold))
                        Text("Choose a library to work on").font(.system(size: 13)).foregroundStyle(Theme.dim)
                    }
                }
                .padding(.bottom, 6)
                big("New Library…", "plus.rectangle.on.folder", "An empty library for a client or an event") { state.newLibraryPanel() }
                big("Open Library…", "folder", "A library folder you made before") { state.openLibraryPanel() }
                if let drive {
                    big("Library in Google Drive", "externaldrive.badge.icloud", drive.path) { state.openLibrary(drive) }
                }
                big("Library in Pictures", "photo.on.rectangle", LibraryLocations.pictures.path) { state.openLibrary(LibraryLocations.pictures) }
            }
            .frame(width: 330)
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent libraries").font(.system(size: 13, weight: .semibold))
                if state.recentLibraries.isEmpty {
                    Text("Libraries you open appear here.").font(.system(size: 12)).foregroundStyle(Theme.dim)
                }
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(state.recentLibraries, id: \.self) { path in
                            let exists = FileManager.default.fileExists(atPath: path)
                            Button { state.openLibrary(URL(fileURLWithPath: path, isDirectory: true)) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "books.vertical.fill").font(.system(size: 18)).foregroundStyle(exists ? Theme.accent : Theme.dim)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text((path as NSString).lastPathComponent).font(.system(size: 13, weight: .semibold))
                                        Text(exists ? path : "Not found (drive not connected?): \(path)").font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(Theme.dim)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill))
                            }
                            .buttonStyle(.plain).disabled(!exists)
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                                Button("Remove from List") { state.forgetLibrary(path) }
                            }
                        }
                    }
                }
            }
            .frame(width: 440)
        }
        .padding(34)
        .glassCard(cornerRadius: 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func big(_ title: String, _ icon: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 20)).frame(width: 30).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(Theme.dim).lineLimit(2)
                }
                Spacer()
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill))
        }.buttonStyle(.plain)
    }
}

/// The Libraries list at the top of the left panel: switch library, open another, make a new one or close it.
struct LibrariesPanel: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        Panel("Libraries") {
            ForEach(state.recentLibraries.prefix(8), id: \.self) { path in
                let current = state.library?.root.standardizedFileURL.path == URL(fileURLWithPath: path).standardizedFileURL.path
                HStack(spacing: 6) {
                    Image(systemName: current ? "books.vertical.fill" : "books.vertical").font(.system(size: 11))
                        .foregroundStyle(current ? Theme.accent : Theme.dim)
                    Text((path as NSString).lastPathComponent).font(.system(size: 11.5, weight: current ? .semibold : .regular)).lineLimit(1)
                    Spacer()
                    if current { Text("open").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Theme.accent) }
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .onTapGesture { if !current { state.openLibrary(URL(fileURLWithPath: path, isDirectory: true)) } }
                .contextMenu {
                    if current { Button("Close Library") { state.closeLibrary() } }
                    else { Button("Open") { state.openLibrary(URL(fileURLWithPath: path, isDirectory: true)) } }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                    if !current { Button("Remove from List") { state.forgetLibrary(path) } }
                }
                .help(path)
            }
            HStack(spacing: 6) {
                SmallButton("New…") { state.newLibraryPanel() }
                SmallButton("Open…") { state.openLibraryPanel() }
                SmallButton("Close") { state.closeLibrary() }
            }
            .padding(.top, 4)
        }
    }
}
