import PulldownCore
import SwiftUI
import UniformTypeIdentifiers

/// The video in the middle, its filmstrip and the presets below. The queue opens on the left and
/// the chat on the right, and the video makes room for both.
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var drop: CGPoint?

    var body: some View {
        ZStack(alignment: .top) {
            theme.colors.canvas.ignoresSafeArea()
            HStack(spacing: 0) {
                if app.queueOpen { QueuePanel().frame(width: theme.layout.queueWidth).transition(edge(.leading)) }
                ZStack {
                    if let file = app.current { Workspace(file: file).transition(.opacity) }
                    else { StartScreen(drop: drop).transition(Motion.presence()) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) { NoticeView().padding(.top, theme.layout.topBar + theme.spacing.m) }
                .overlay { if app.current != nil, drop != nil { DropHint() .transition(Motion.presence()) } }
                if app.chatOpen { ChatPanel().frame(width: theme.layout.chatWidth).transition(edge(.trailing)) }
            }
            .ignoresSafeArea()
            TopBar()
        }
        .accessibilityHidden(!app.settings.stored.welcomed || app.savingPreset != nil)
        .onDrop(of: [.fileURL], delegate: FileDrop(app: app, location: $drop))
        .menuLayer(app.menu)
        .overlay { if let preset = app.savingPreset { SavePresetCard(preset: preset).transition(Motion.presence()) } }
        .overlay { if !app.settings.stored.welcomed { WelcomeView().transition(.opacity) } }
        .animation(Motion.base, value: drop != nil)
        .animation(Motion.base, value: app.settings.stored.welcomed)
        .onChange(of: app.current?.playable) { app.playableChanged() }
        .onChange(of: app.kept) { app.updateKept() }
    }

    private func edge(_ e: Edge) -> AnyTransition { Motion.reduce ? .opacity : .move(edge: e).combined(with: .opacity) }
}

struct FileDrop: DropDelegate {
    let app: AppModel
    @Binding var location: CGPoint?
    var adding = false
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }
    func dropEntered(info: DropInfo) { location = info.location }
    func dropUpdated(info: DropInfo) -> DropProposal? { location = info.location; return DropProposal(operation: .copy) }
    func dropExited(info: DropInfo) { location = nil }

    func performDrop(info: DropInfo) -> Bool {
        let point = info.location
        location = nil
        let providers = info.itemProviders(for: [.fileURL])
        Task { @MainActor in
            var urls: [URL] = []
            for p in providers {
                let url: URL? = await withCheckedContinuation { c in _ = p.loadObject(ofClass: URL.self) { url, _ in c.resume(returning: url) } }
                if let url { urls.append(url) }
            }
            app.open(urls, at: point, adding: adding)
        }
        return true
    }
}

private struct DropHint: View {
    @Environment(\.theme) private var theme
    var body: some View {
        RoundedRectangle(cornerRadius: theme.radii.dropZone, style: .continuous)
            .strokeBorder(theme.colors.accent, lineWidth: 2)
            .background(RoundedRectangle(cornerRadius: theme.radii.dropZone, style: .continuous).fill(theme.colors.scrim))
            .overlay(Text("Drop to open").font(theme.font(.title)).foregroundStyle(theme.colors.knob))
            .padding(theme.spacing.m).padding(.top, theme.layout.topBar - theme.spacing.m)
            .allowsHitTesting(false)
    }
}

/// One sentence and one button. The area rises towards a file held over it.
struct StartScreen: View {
    let drop: CGPoint?
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            let lean = drop.map { CGSize(width: ($0.x - geo.size.width / 2) * 0.05, height: ($0.y - geo.size.height / 2) * 0.05 - 6) } ?? .zero
            VStack(spacing: theme.spacing.l) {
                FiveBars(size: 44).modifier(Breathe(active: app.isOpening))
                Text(drop == nil ? "Drop images, sounds or videos to convert or edit them." : "Drop to open")
                    .font(theme.font(.title)).foregroundStyle(theme.colors.textPrimary).contentTransition(.opacity)
                    .multilineTextAlignment(.center)
                Button("Open…") { app.openPanel() }.buttonStyle(PButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
                    .disabled(!app.settings.stored.welcomed)
            }
            .padding(theme.spacing.xxl).frame(maxWidth: 560, minHeight: 280)
            .background {
                let shape = RoundedRectangle(cornerRadius: theme.radii.dropZone, style: .continuous)
                shape.fill(drop == nil ? theme.colors.controlFill.opacity(0.5) : theme.colors.accent.opacity(0.08))
                    .overlay(shape.strokeBorder(drop == nil ? theme.colors.hairline : theme.colors.accent, style: StrokeStyle(lineWidth: drop == nil ? 1.5 : 2, dash: drop == nil ? [6, 6] : [])))
            }
            .scaleEffect(drop != nil && !Motion.reduce ? 1.02 : 1)
            .offset(Motion.reduce ? .zero : lean)
            .animation(Motion.base, value: drop)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, theme.spacing.xl)
    }
}

struct NoticeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    var body: some View {
        ZStack {
            if let notice = app.notice {
                Text(notice.text).font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, theme.spacing.l).padding(.vertical, theme.spacing.s)
                    .surface(theme, radius: theme.radii.chip).padding(.horizontal, theme.spacing.xl)
                    .id(notice.id)
                    .transition(Motion.presence(from: .top))
                    .onTapGesture { animate(.base) { app.notice = nil } }
            }
        }
        .shake(app.refusals)
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: theme.spacing.s) {
            if !app.queue.jobs.isEmpty {
                let running = app.queue.jobs.first { $0.state == .running }
                Button { app.toggleQueue() } label: {
                    HStack(spacing: 6) {
                        FiveBars(progress: running?.progress ?? 1, finished: running == nil, size: 16)
                        if app.queue.active.count > 1 { Text("\(app.queue.active.count)").font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary).contentTransition(.numericText()) }
                    }
                    .padding(.horizontal, 6).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).fill(app.queueOpen ? theme.colors.controlFillPressed : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle()).help("Queue (⌘J)").accessibilityLabel("Queue")
                .transition(Motion.presence(anchor: .leading))
                // The title belongs to the video, so it starts where the queue ends.
                if app.queueOpen { Color.clear.frame(width: max(0, theme.layout.queueWidth + theme.spacing.m - theme.layout.trafficLightLeading - 50), height: 1) }
            }
            if let file = app.current {
                HStack(alignment: .firstTextBaseline, spacing: theme.spacing.s) {
                    Text(file.media.name).font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary).lineLimit(1).truncationMode(.middle)
                    Text(file.media.summary).font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary).lineLimit(1).layoutPriority(1)
                }
                .help(details(file.media))
                .id(file.id).transition(Motion.presence(from: .leading))
            }
            Spacer(minLength: theme.spacing.m)
            IconButton(symbol: "bubble.left.and.text.bubble.right", help: "Ask for an edit (⌘K)", active: app.chatOpen) { app.toggleChat() }
        }
        .padding(.leading, theme.layout.trafficLightLeading).padding(.trailing, theme.spacing.m)
        .frame(height: theme.layout.topBar)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
        .ignoresSafeArea()
        .animation(Motion.base, value: app.queue.jobs.isEmpty)
        .animation(Motion.base, value: app.queue.active.count)
    }

    private func details(_ m: MediaInfo) -> String {
        if let i = m.image { return i.formatName + (i.hasLocation ? " · contains the place it was taken" : "") }
        return [m.video.map { "\(MediaInfo.codecName($0.codec)), \(Format.number($0.fps, places: 2)) fps\($0.isHDR ? ", HDR" : "")" },
         m.audio.first.map { MediaInfo.codecName($0.codec) }].compactMap { $0 }.joined(separator: " · ")
    }
}
