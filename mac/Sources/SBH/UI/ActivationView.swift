import SwiftUI
import AppKit

/// Shown instead of the app until a product key and a license key made for this Mac are entered.
/// Made for beginners: two numbered steps, a Buy button that carries the Computer ID to the order page,
/// and one button that takes both keys out of the email the customer copied.
struct ActivationView: View {
    @EnvironmentObject var state: AppState
    /// Opened from the trial bar: closing it goes back to Editwise instead of quitting.
    var duringTrial = false
    @Environment(\.dismiss) private var dismiss
    @State private var buyCopied = false
    @State private var product = LicenseStore.load().product ?? ""
    @State private var license = ""
    @State private var message = ""
    @State private var failed = false
    @State private var attempts = 0
    @State private var copied = false
    @State private var manual = false
    private let computerID = License.computerID(License.thisMachine())

    var body: some View {
        ZStack {
            CrystalBackdrop()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Activate \(appDisplayName)").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.strong)
                        Text("Two steps, about a minute").font(.system(size: 11.5)).foregroundStyle(Theme.dim)
                    }
                }
                .padding(.bottom, 4)
                if let t = state.trial {
                    Text(Trial.message(t)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.strong)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill((t.phase == .ended ? Color(red: 1, green: 0.54, blue: 0.5) : Theme.accent).opacity(0.16)))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder((t.phase == .ended ? Color(red: 1, green: 0.54, blue: 0.5) : Theme.accent).opacity(0.45), lineWidth: 0.8))
                        .padding(.top, 4)
                }

                // step 1: Computer ID and buying
                step("1", "Get your licence")
                Text("Your Computer ID").font(.system(size: 11)).foregroundStyle(Theme.dim)
                HStack {
                    Text(computerID).font(.system(size: 16, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.accent)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.glassEdge, lineWidth: 0.8))
                    Button(copied ? "Copied ✓" : "Copy") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(computerID, forType: .string); copied = true
                    }
                }
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        prominent(buyCopied ? "Computer ID copied ✓" : "Buy now") {
                            if let buy = License.buyLink(computerID) { NSWorkspace.shared.open(buy); return }
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(computerID, forType: .string); buyCopied = true
                        }
                        hint(License.buyLink(computerID) != nil
                             ? "Buy now opens the order page with your Computer ID already filled in. Pay there, and your keys come by email."
                             : "Press Buy now: your Computer ID is copied. Paste it into the order form on the Editwise website, or send it to Haris on WhatsApp. Your keys come by email.")
                    }
                    Spacer(minLength: 0)
                    // on a phone: scan the code and the order page opens there with this Mac's ID filled in
                    if let link = License.buyLink(computerID), let qr = Trial.qrCode(link.absoluteString) {
                        VStack(spacing: 4) {
                            Image(nsImage: qr).interpolation(.none).resizable().frame(width: 104, height: 104)
                                .padding(4).background(RoundedRectangle(cornerRadius: 8).fill(.white))
                            Text("Or scan with\nyour phone").font(.system(size: 11)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                        }
                    }
                }
                .padding(.top, 6)

                // step 2: keys from the email
                step("2", "Paste the keys from your email")
                hint("Open the email from Haris, select all of it (⌘A), copy it (⌘C), then press:")
                prominent("Paste keys from email") { pasteFromEmail() }.padding(.top, 2)

                DisclosureGroup("Or type the keys yourself", isExpanded: $manual) {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel("Product Key")
                        TextField("BILD-XXXXX-XXXXX-XXXXX-XXXXX", text: $product).textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced))
                        SectionLabel("License Key").padding(.top, 4)
                        TextEditor(text: $license)
                            .font(.system(size: 12.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .frame(height: 78)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.glassEdge, lineWidth: 0.8))
                        prominent("Activate") { Task { await activate() } }.keyboardShortcut(.defaultAction).padding(.top, 6)
                    }
                    .padding(.top, 6)
                }
                .font(.system(size: 13))
                .padding(.top, 12)

                if !message.isEmpty {
                    Text(message).font(.system(size: 12.5)).foregroundStyle(failed ? Color(red: 1, green: 0.54, blue: 0.5) : .green)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                }
                Button(duringTrial ? "Back to \(appDisplayName)" : "Quit") { if duringTrial { dismiss() } else { NSApp.terminate(nil) } }.padding(.top, 10)
                Text("The keys are checked on this Mac only: \(appDisplayName) sends nothing over the internet, and never your photos.")
                    .font(.system(size: 11)).foregroundStyle(Theme.faint).padding(.top, 8)
            }
            .padding(28)
            .frame(width: 540)
            .glassCard(cornerRadius: 16)
        }
        .onAppear { if state.licenseState != .missing { message = License.message(state.licenseState); failed = true } }
        // a whole email pasted into either box is split into the two keys
        .onChange(of: product) { _, v in split(v) }
        .onChange(of: license) { _, v in split(v) }
    }

    private func step(_ n: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Text(n).font(.system(size: 12.5, weight: .bold)).foregroundStyle(Color(red: 0.04, green: 0.07, blue: 0.13))
                .frame(width: 24, height: 24).background(Circle().fill(Theme.accentGradient))
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.strong)
        }
        .padding(.top, 14).padding(.bottom, 2)
    }
    private func hint(_ t: String) -> some View {
        Text(t).font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
    }
    private func prominent(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 22).padding(.vertical, 7)
                .background(Capsule().fill(Theme.accentGradient)).foregroundStyle(.white)
        }.buttonStyle(.plain)
    }

    /// true when the key is the one made for this Mac
    private static func mine(_ p: String, _ l: String) -> Bool {
        License.check(product: p, license: l, machine: License.thisMachine(), platform: License.platformMac).0 == .valid
    }

    private func split(_ text: String) {
        guard text.count >= 60 else { return }
        let k = License.extractKeys(text, accept: Self.mine)
        guard let p = k.product, let l = k.license else { return }
        if product != p { product = p }
        if license != l { license = l }
    }

    private func pasteFromEmail() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let k = License.extractKeys(text, accept: Self.mine)
        if k.product == nil && k.license == nil {
            failed = true
            message = "No keys were found in what you copied. Open the email from Haris, press ⌘A and then ⌘C, and try again."
            return
        }
        if let p = k.product { product = p }
        if let l = k.license { license = l }
        if product.trimmingCharacters(in: .whitespaces).isEmpty || license.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failed = true; manual = true
            message = k.product == nil
                ? "The licence key was found, but not the product key. Copy the whole email, or type the product key below."
                : "The product key was found, but not the licence key. Copy the whole email, or paste the licence key below."
            return
        }
        Task { await activate() }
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
