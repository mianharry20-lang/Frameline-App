import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Studio Branding: the photographer's name, tagline and logo for the app's own screen.
struct BrandingSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = Branding.name
    @State private var tagline = Branding.tagline
    @State private var logo: NSImage? = Branding.logo()
    @State private var newLogo: URL?
    @State private var removeLogo = false
    @State private var splash = Branding.splashOn

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Make Editwise yours").font(.system(size: 20, weight: .bold))
            Text("Your studio name and logo appear at the top of the window and on the welcome screen. They are only shown on your screen, never added to photos or exports.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.well)
                        if let l = logo, !removeLogo { Image(nsImage: l).resizable().interpolation(.high).aspectRatio(contentMode: .fit).padding(8) }
                        else { Image(systemName: "photo.badge.plus").font(.system(size: 28)).foregroundStyle(.secondary) }
                    }
                    .frame(width: 110, height: 110)
                    Button("Choose Logo…") { pickLogo() }.controlSize(.small)
                    if (logo != nil && !removeLogo) { Button("Remove") { removeLogo = true; newLogo = nil }.controlSize(.small) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Studio name").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    TextField("e.g. SBH – Shot by Haris", text: $name).textFieldStyle(.roundedBorder).frame(width: 300)
                    Text("Tagline (optional)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    TextField("e.g. Wedding & Portrait Photography", text: $tagline).textFieldStyle(.roundedBorder).frame(width: 300)
                    Toggle("Show the welcome screen when Editwise starts", isOn: $splash).font(.system(size: 12))
                }
            }
            HStack {
                Spacer()
                Button(Branding.asked ? "Cancel" : "Skip") { Branding.asked = true; dismiss() }
                Button("Save") { save(); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 520)
    }

    private func pickLogo() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .image]
        p.message = "Choose your logo (a PNG with a transparent background looks best)"
        if p.runModal() == .OK, let u = p.url, let img = NSImage(contentsOf: u) { newLogo = u; logo = img; removeLogo = false }
    }

    private func save() {
        Branding.name = name
        Branding.tagline = tagline
        Branding.splashOn = splash
        if removeLogo { Branding.removeLogo() } else if let u = newLogo, !Branding.setLogo(from: u) { state.flash("That picture could not be used as a logo") }
        Branding.asked = true
        state.brandChanged()
    }
}

/// The start screen: a motivational line while the library loads, then "Welcome" with the studio's logo,
/// which fades out into the app.
struct SplashView: View {
    @EnvironmentObject var state: AppState
    let quote: String
    @State private var phase = 0          // 0 line · 1 welcome · 2 fading out
    @State private var lineIn = false
    @State private var logoIn = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.06, blue: 0.13), Color(red: 0.11, green: 0.07, blue: 0.20)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if phase == 0 {
                VStack(spacing: 18) {
                    Text("“\(quote)”").font(.system(size: 30, weight: .semibold, design: .serif)).multilineTextAlignment(.center)
                        .foregroundStyle(.white).frame(maxWidth: 760)
                    ProgressView().controlSize(.small).tint(.white).opacity(0.7)
                }
                .padding(40)
                .opacity(lineIn ? 1 : 0).offset(y: lineIn ? 0 : 16)
                .transition(.opacity)
            } else {
                VStack(spacing: 18) {
                    Group {
                        if let l = Branding.logo() { Image(nsImage: l).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
                        else { Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high) }
                    }
                    .frame(width: 150, height: 150)
                    .scaleEffect(logoIn ? 1 : 0.7).opacity(logoIn ? 1 : 0)
                    Text(Branding.name.isEmpty ? "Welcome to \(appDisplayName)" : "Welcome, \(Branding.name)")
                        .font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
                    if !Branding.tagline.isEmpty { Text(Branding.tagline).font(.system(size: 15)).foregroundStyle(.white.opacity(0.7)) }
                }
                .opacity(logoIn ? 1 : 0)
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .task { await run() }
    }

    private func run() async {
        withAnimation(.easeOut(duration: 0.6)) { lineIn = true }
        // the line stays at least 2.6 s, and until the library has opened (at most 8 s)
        let start = Date()
        try? await Task.sleep(nanoseconds: 2_600_000_000)
        while state.library == nil && !state.needsLibraryChoice && Date().timeIntervalSince(start) < 8 {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        withAnimation(.easeInOut(duration: 0.4)) { phase = 1 }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.15)) { logoIn = true }
        try? await Task.sleep(nanoseconds: 1_700_000_000)
        withAnimation(.easeIn(duration: 0.7)) { logoIn = false }
        try? await Task.sleep(nanoseconds: 450_000_000)
        state.splashDone()
    }
}
