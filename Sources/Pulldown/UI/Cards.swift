import AppKit
import PulldownCore
import SwiftUI

/// Name the preset, and decide about values that belong to one file.
struct SavePresetCard: View {
    let preset: SavedPreset
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var name = ""
    @ViewState private var keepsTied = false
    @FocusState private var focused: Bool

    var body: some View {
        let tied = preset.steps.filter(SavedPreset.isTied)
        ZStack {
            theme.colors.scrim.onTapGesture { close() }
            VStack(alignment: .leading, spacing: theme.spacing.m) {
                SectionTitle("Save as preset")
                TextField("Name", text: $name).textFieldStyle(.roundedBorder).focused($focused).onSubmit(save)
                if !tied.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("These values belong to this file:").font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary)
                        ForEach(Array(tied.enumerated()), id: \.offset) { _, s in Text(s.words(duration: 0)).font(theme.font(.caption)).foregroundStyle(theme.colors.warning) }
                    }
                    PToggle(title: "Keep them in the preset", isOn: $keepsTied, detail: "Joined files are never kept.")
                }
                HStack { Spacer(); Button("Cancel") { close() }.buttonStyle(PButtonStyle(kind: .quiet)); Button("Save", action: save).buttonStyle(PButtonStyle(kind: .primary)).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || result.isEmptyPlan) }
                if result.isEmptyPlan { Text("Without them, nothing is left to save.").font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary) }
            }
            .padding(theme.spacing.l).frame(width: 340).surface(theme)
        }
        .ignoresSafeArea()
        .onAppear { name = preset.name; focused = true }
    }

    private var result: SavedPreset {
        SavedPreset(name: name.trimmingCharacters(in: .whitespaces), steps: preset.steps.filter { s in
            if case .join = s { return false }
            return keepsTied || !SavedPreset.isTied(s)
        }, container: preset.container)
    }
    private func close() { animate(.base) { app.savingPreset = nil } }
    private func save() {
        guard !result.name.isEmpty, !result.isEmptyPlan else { return }
        app.savedPresets.append(result)
        app.savePresets()
        close()
        app.show("Saved. You’ll find it under More.")
    }
}

private extension SavedPreset { var isEmptyPlan: Bool { steps.isEmpty && container == nil } }

struct WelcomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(spacing: theme.spacing.xl) {
            FiveBars(size: 72)
            Text("Welcome to Pulldown").font(theme.font(.title)).foregroundStyle(theme.colors.textPrimary)
            VStack(alignment: .leading, spacing: theme.spacing.l) {
                row("square.and.arrow.down", "Drop a file", "Image, sound or video. Every edit writes a new file, and the original is never changed.")
                row("slider.horizontal.3", "Choose a preset or trim", "This works offline and without an account.")
                row("bubble.left.and.text.bubble.right", "Or say what you want", "The chat uses the Claude Code on this Mac and your own Claude plan. Claude gets your message, the file name and technical details, never the video.")
            }
            .frame(width: 400)
            Button("Get started") { animate(.base) { app.settings.stored.welcomed = true } }.buttonStyle(PButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(theme.colors.canvas).ignoresSafeArea()
    }
    private func row(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: theme.spacing.m) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(theme.colors.textSecondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(theme.font(.headline)).foregroundStyle(theme.colors.textPrimary)
                Text(text).font(theme.font(.body)).foregroundStyle(theme.colors.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var advanced = false
    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.l) {
            SectionTitle("Edit plans in the chat")
            HStack(alignment: .firstTextBaseline, spacing: theme.spacing.m) {
                SegmentedControl(items: PlanMode.allCases.map { ($0, $0.title) }, selection: Binding(get: { app.settings.stored.planMode }, set: { app.settings.stored.planMode = $0 }))
                Text(app.settings.stored.planMode.detail).font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary)
            }
            Button { animate(.base) { advanced.toggle() } } label: { Label("Advanced", systemImage: "chevron.right").labelStyle(.titleAndIcon) }.buttonStyle(PButtonStyle(kind: .quiet, compact: true))
            if advanced {
                VStack(alignment: .leading, spacing: theme.spacing.s) {
                    Text("Your own ffmpeg").font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary)
                    Text("For example one from Homebrew. If it includes x264, “Best compression” appears as a quality level.").font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text(app.settings.stored.customFFmpeg ?? "Using the one that ships with Pulldown").font(theme.font(.mono)).foregroundStyle(theme.colors.textSecondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if app.settings.stored.customFFmpeg != nil { Button("Use built-in") { set(nil) }.buttonStyle(PButtonStyle(kind: .quiet, compact: true)) }
                        Button("Choose…") { choose() }.buttonStyle(PButtonStyle(compact: true))
                    }
                    if let p = app.toolsProblem { Text(p).font(theme.font(.caption)).foregroundStyle(theme.colors.danger).fixedSize(horizontal: false, vertical: true) }
                    else if app.capabilities.x264 { Text("x264 found.").font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary) }
                }
                .transition(Motion.presence(from: .top))
            }
        }
        .padding(theme.spacing.xl).frame(width: 480, alignment: .leading).background(theme.colors.window)
    }
    private func choose() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
        p.message = "Choose an ffmpeg program. ffprobe has to be in the same folder."
        if p.runModal() == .OK, let u = p.url { set(u.path) }
    }
    private func set(_ path: String?) { app.settings.stored.customFFmpeg = path; Task { await app.applyCustomFFmpeg() } }
}

struct AboutView: View {
    @Environment(\.theme) private var theme
    var body: some View {
        VStack(spacing: theme.spacing.m) {
            FiveBars(size: 56).padding(.top, 36)
            Text("Pulldown").font(theme.font(.title)).foregroundStyle(theme.colors.textPrimary)
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "in development")").font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary)
            ScrollView {
                VStack(alignment: .leading, spacing: theme.spacing.m) {
                    Text("Pulldown is released under the MIT licence.\n\nThis software uses code of FFmpeg (https://ffmpeg.org) licensed under the LGPLv2.1, LAME (https://lame.sourceforge.io) licensed under the LGPL, and libwebp, libvpx and Opus under BSD licences. All of it runs as a separate, unmodified program that you can replace with your own in Settings.\n\nThe chat runs the Claude Code installed on this Mac. Pulldown is not made or endorsed by Anthropic.")
                    ForEach(Self.documents, id: \.0) { title, text in DisclosureGroup(title) { Text(text).font(.system(size: 10, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading) } }
                }
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary).textSelection(.enabled).padding(.horizontal, theme.spacing.xl)
            }
            Button("Source of FFmpeg and its libraries as used here") { NSWorkspace.shared.open(URL(string: "https://github.com/SebastianSchneiderbauer/Pulldown/releases")!) }.buttonStyle(PButtonStyle(compact: true)).padding(.bottom, theme.spacing.l)
        }
        .frame(width: 420).frame(maxHeight: .infinity).background(theme.colors.window).ignoresSafeArea()
    }
    static let documents: [(String, String)] = {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("licences") else { return [] }
        return [("Build settings", "build-settings.txt"), ("FFmpeg licence", "FFmpeg-LGPL-2.1.txt"), ("LAME licence", "LAME-LGPL.txt"), ("libwebp licence", "libwebp-BSD.txt"), ("libvpx licence", "libvpx-BSD.txt"), ("Opus licence", "Opus-BSD.txt")]
            .compactMap { t, f in (try? String(contentsOf: folder.appendingPathComponent(f), encoding: .utf8)).map { (t, $0) } }
    }()
}
