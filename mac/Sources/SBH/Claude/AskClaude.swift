import SwiftUI
import AppKit

/// "Edit with Claude" right in the Develop panel: type what you want, and Frameline opens a new
/// Claude chat with that request about the photo that is open. Claude then edits it here through
/// the Frameline connector, using the person's own Claude plan.
struct AskClaudeButton: View {
    @EnvironmentObject var state: AppState
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold))
                Text("Claude").font(.system(size: 11.5, weight: .semibold))
            }
            .padding(.horizontal, 9).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accentGradient))
            .foregroundStyle(Theme.onAccent)
        }
        .buttonStyle(.plain)
        .help("Edit this photo with Claude")
        .popover(isPresented: $open, arrowEdge: .top) { AskClaudePopover(close: { open = false }).environmentObject(state) }
    }
}

struct AskClaudePopover: View {
    @EnvironmentObject var state: AppState
    let close: () -> Void
    @State private var text = ""
    static let screenshotIdea = "Make a preset from a screenshot I'll paste"
    static let ideas = [
        "Make it warmer and a little brighter",
        "Natural, clean portrait look with soft skin",
        "Moody, cinematic colours",
        "Fix the exposure and white balance",
        "Bright and airy wedding style",
        "Black and white with strong contrast",
        Self.screenshotIdea,
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.accentGradient)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Edit with Claude").font(.system(size: 14, weight: .semibold))
                    Text(state.active.map { "Photo: \($0.name)" } ?? "No photo open").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
                }
            }
            if !state.claudeConnected {
                Label("Frameline is not connected to the Claude app yet.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange)
                SmallButton("Connect to Claude…", prominent: true) { close(); state.showClaudeConnect = true }
            }
            Text("What should Claude do?").font(.system(size: 11.5, weight: .medium))
            TextEditor(text: $text)
                .font(.system(size: 12.5))
                .frame(height: 70)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.well))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.7))
            Text("Ideas").font(.system(size: 10.5)).foregroundStyle(Theme.dim)
            FlowIdeas(ideas: Self.ideas) { text = $0 }
            Text("Claude opens with your request; its edits appear here live and can be undone (⌘Z).")
                .font(.system(size: 10.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button("Send to Claude") { send() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.active == nil)
            }
        }
        .padding(16)
        .frame(width: 380)
    }

    func send() {
        let ask = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = state.active?.name ?? "the open photo"
        let n = max(1, state.selection.count)
        let prompt: String
        if ask == Self.screenshotIdea || ask.lowercased().contains("screenshot") {
            prompt = "I'm pasting a screenshot of a preset / edit below. In Frameline: read every slider value in it carefully (or, if it only shows an edited photo, match that look), "
                + "make it a Frameline preset with save_preset and apply it to my \(n) selected photo\(n == 1 ? "" : "s"), fitted to each photo. "
                + "Then view one photo and compare it with the screenshot, fine-tune if needed, and tell me which values you used and anything you couldn't read. \(ask == Self.screenshotIdea ? "" : ask)"
        } else {
            prompt = "In Frameline, look at the photo that is open right now (\(name)) and edit it: \(ask). View it before and after, keep it natural unless I asked otherwise, and tell me what you changed."
        }
        ClaudeApp.open(with: prompt) { msg in state.flash(msg) }
        close()
    }
}

/// Suggestion chips that wrap onto new lines.
struct FlowIdeas: View {
    let ideas: [String]
    let pick: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(stride(from: 0, to: ideas.count, by: 2)), id: \.self) { i in
                HStack(spacing: 5) {
                    ForEach(ideas[i..<min(i + 2, ideas.count)], id: \.self) { idea in
                        Button { pick(idea) } label: {
                            Text(idea).font(.system(size: 10.5)).lineLimit(1)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.fill))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Opens the Claude desktop app with a new chat holding the request (also copied, as a fallback).
enum ClaudeApp {
    static let bundleID = "com.anthropic.claudefordesktop"

    @MainActor static func open(with prompt: String, report: @escaping @MainActor (String) -> Void) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(prompt, forType: .string)
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        let q = prompt.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        if let url = URL(string: "claude://claude.ai/new?q=\(q)"), NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
            report("Claude opened with your request (it is also copied: ⌘V if the chat is empty)")
            return
        }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
            report("Claude opened. Your request is copied: start a new chat and press ⌘V")
            return
        }
        report("The Claude app was not found. Install it from claude.ai/download, then connect Frameline")
    }
}
