import SwiftUI
import AppKit

/// Shown instead of the app until a product key and a license key made for this Mac are entered.
struct ActivationView: View {
    @EnvironmentObject var state: AppState
    @State private var product = LicenseStore.load().product ?? ""
    @State private var license = ""
    @State private var message = ""
    @State private var failed = false
    @State private var attempts = 0
    @State private var copied = false
    private let computerID = License.computerID(License.thisMachine())

    var body: some View {
        ZStack {
            CrystalBackdrop()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Activate Frameline").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.strong)
                        Text("by Haris").font(.system(size: 11)).foregroundStyle(Theme.dim)
                    }
                }
                .padding(.bottom, 10)

                SectionLabel("Your Computer ID")
                HStack {
                    Text(computerID).font(.system(size: 16, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.accent)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.glassEdge, lineWidth: 0.8))
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(computerID, forType: .string); copied = true
                    }
                }
                Text("Send this Computer ID to Haris to get your license key. Your license works only on this Mac.")
                    .font(.system(size: 12)).foregroundStyle(Theme.dim).padding(.bottom, 6)

                SectionLabel("Product Key")
                TextField("FRML-XXXXX-XXXXX-XXXXX-XXXXX", text: $product).textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced))
                SectionLabel("License Key").padding(.top, 6)
                TextEditor(text: $license)
                    .font(.system(size: 12.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 92)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.glassEdge, lineWidth: 0.8))

                HStack(spacing: 8) {
                    Button { Task { await activate() } } label: {
                        Text("Activate").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 22).padding(.vertical, 7)
                            .background(Capsule().fill(Theme.accentGradient)).foregroundStyle(.white)
                    }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
                    Button("Quit") { NSApp.terminate(nil) }
                }
                .padding(.top, 12)
                if !message.isEmpty {
                    Text(message).font(.system(size: 12.5)).foregroundStyle(failed ? Color(red: 1, green: 0.54, blue: 0.5) : .green).padding(.top, 6)
                }
                Text("The keys are checked on this Mac only: Frameline sends nothing over the internet, and never your photos.")
                    .font(.system(size: 11)).foregroundStyle(Theme.faint).padding(.top, 12)
            }
            .padding(28)
            .frame(width: 540)
            .glassCard(cornerRadius: 16)
        }
        .onAppear { if state.licenseState != .missing { message = License.message(state.licenseState); failed = true } }
    }

    private func activate() async {
        // a short, growing pause after wrong tries makes guessing keys pointless
        if attempts > 2 { try? await Task.sleep(nanoseconds: UInt64(min(10, attempts)) * 400_000_000) }
        let (s, info) = LicenseStore.activate(product: product, license: license)
        guard s == .valid else { attempts += 1; failed = true; message = License.message(s); return }
        failed = false
        message = "Activated" + (info?.expires.map { " until " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
        state.activated()
    }
}
