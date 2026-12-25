import AVFoundation
import PulldownCore
import SwiftUI

struct Workspace: View {
    let file: OpenFile
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: theme.spacing.m) {
            PlayerArea(file: file).frame(maxWidth: .infinity, maxHeight: .infinity)
            if app.files.count > 1 { FileStrip().transition(Motion.presence(from: .bottom)) }
            Filmstrip(file: file)
            PresetRow(file: file)
        }
        .padding(.horizontal, theme.spacing.l).padding(.bottom, theme.spacing.l)
        .padding(.top, theme.layout.topBar)
    }
}

/// The video. A still picture of the same frame stays on top until the real one is ready.
struct PlayerArea: View {
    let file: OpenFile
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        let ratio = file.media.video.map { CGFloat($0.width) / CGFloat($0.height) } ?? 16 / 9
        GeometryReader { geo in
            let origin = geo.frame(in: .global)
            ZStack {
                if file.media.video == nil {
                    Image(systemName: "waveform").font(.system(size: 64, weight: .thin)).foregroundStyle(theme.colors.textTertiary)
                } else {
                    PlayerSurface(model: app.player).opacity(app.player.isReady ? 1 : 0.001)
                    if !app.player.isReady, let poster = file.poster {
                        Image(nsImage: poster).resizable().transition(.opacity)
                    }
                }
            }
            .aspectRatio(ratio, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { app.player.toggle() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(file.id)
            // The picture lands where the file was dropped and grows from there.
            .transition(landing(in: origin))
            .overlay(alignment: .bottom) { preparing }
        }
        .animation(Motion.crossfade, value: app.player.isReady)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(file.media.name).accessibilityAddTraits(.isButton)
        .accessibilityAction { app.player.toggle() }
    }

    private func landing(in frame: CGRect) -> AnyTransition {
        guard !Motion.reduce else { return .opacity }
        guard let p = app.dropPoint, frame.width > 0 else { return .asymmetric(insertion: Motion.presence(), removal: .opacity) }
        let offset = CGSize(width: p.x - frame.midX, height: p.y - frame.midY)
        return .asymmetric(insertion: .scale(scale: 0.2).combined(with: .offset(offset)), removal: .opacity)
    }

    @ViewBuilder private var preparing: some View {
        if let text = file.previewProblem ?? (file.playable == nil ? "Preparing the preview" + (file.preparing > 0.01 ? " · \(Int(file.preparing * 100)) %" : "") : nil) {
            Text(text).font(theme.font(.caption)).monospacedDigit().foregroundStyle(theme.colors.textSecondary)
                .padding(.horizontal, 10).padding(.vertical, 5).surface(theme, radius: theme.radii.chip).padding(.bottom, theme.spacing.m)
                // Most files are ready at once; then this never shows.
                .modifier(Delayed()).transition(.opacity)
        }
    }
}

private struct Delayed: ViewModifier {
    @ViewState private var visible = false
    func body(content: Content) -> some View {
        content.opacity(visible ? 1 : 0).task { try? await Task.sleep(for: .milliseconds(500)); animate(.base) { visible = true } }
    }
}

private struct PlayerSurface: NSViewRepresentable {
    let model: PlayerModel

    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()
        var ready: NSKeyValueObservation?
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(playerLayer)
            playerLayer.videoGravity = .resizeAspect
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            // SwiftUI's spring already moves the frame; Core Animation must not animate it again.
            CATransaction.begin(); CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = model.player
        view.ready = view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak model] layer, _ in
            let ready = layer.isReadyForDisplay
            Task { @MainActor in if ready { model?.isReady = true } }
        }
        return view
    }
    func updateNSView(_ view: LayerView, context: Context) {}
}

/// Several open files: the row of small pictures above the filmstrip.
struct FileStrip: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Namespace private var ring

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: theme.spacing.s) {
                ForEach(app.files) { file in
                    Button { app.select(file) } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.colors.controlFill)
                            if let poster = file.poster { Image(nsImage: poster).resizable().aspectRatio(contentMode: .fill) }
                            else { Image(systemName: "waveform").foregroundStyle(theme.colors.textTertiary) }
                        }
                        .frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(3)
                        .background {
                            if app.currentID == file.id {
                                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.colors.accent, lineWidth: 2)
                                    .matchedGeometryEffect(id: "ring", in: ring, properties: Motion.reduce ? [] : .frame)
                            }
                        }
                    }
                    .buttonStyle(PressScaleStyle()).help(file.media.name).accessibilityLabel(file.media.name)
                    .contextMenu { Button("Close file") { app.close(file) } }
                    .transition(Motion.presence())
                }
            }
        }
        .scrollIndicators(.never)
    }
}

/// The filmstrip with the trim handles, the playhead and the shot changes. What will go is dimmed.
struct Filmstrip: View {
    let file: OpenFile
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var dragging: Handle?
    enum Handle { case start, end, playhead }

    var body: some View {
        let total = file.media.duration
        let kept = app.kept
        let first = kept.first?.start ?? 0, last = kept.last?.end ?? total
        VStack(spacing: 6) {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let x = { (t: Double) in CGFloat(t / total) * w }
                ZStack(alignment: .topLeading) {
                    pictures.frame(width: w, height: h)
                    // Dimmed parts are plain rectangles, scaled and moved. Their edges spring to new times.
                    ForEach(Array(gaps(kept, total).enumerated()), id: \.offset) { _, gap in
                        Rectangle().fill(theme.colors.canvas.opacity(0.78))
                            .scaleEffect(x: max(0, gap.length / total), anchor: .leading).offset(x: x(gap.start))
                    }
                    if let span = stepSpan(total) {
                        Rectangle().fill(theme.colors.accent.opacity(0.35)).scaleEffect(x: span.length / total, anchor: .leading).offset(x: x(span.start)).transition(.opacity)
                    }
                    ForEach(file.scenes ?? [], id: \.self) { s in
                        Capsule().fill(theme.colors.knob.opacity(0.85)).frame(width: 2, height: 10).offset(x: x(s) - 1, y: h - 12)
                            .transition(Motion.presence(from: .bottom)).allowsHitTesting(false)
                    }
                    Capsule().fill(theme.colors.knob).shadow(color: theme.colors.ink.opacity(0.6), radius: 2)
                        .frame(width: 3, height: h).offset(x: x(app.player.time.clamped(0, total)) - 1.5).allowsHitTesting(false)
                }
                .frame(width: w, height: h)
                .clipShape(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous))
                .overlay(alignment: .leading) {
                    handle(.start).offset(x: x(first) - 5)
                    handle(.end).offset(x: x(last) - 5)
                }
                .contentShape(Rectangle().inset(by: -6))
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if dragging == nil {
                            let a = abs(g.startLocation.x - x(first)), b = abs(g.startLocation.x - x(last))
                            dragging = min(a, b) > 12 ? .playhead : a < b ? .start : .end
                            app.player.pause()
                        }
                        let t = snapped(Double(g.location.x / w) * total, tolerance: 6 / Double(w) * total)
                        switch dragging {
                        case .start: app.setTrim(start: t); app.player.seek(app.kept.first?.start ?? t)
                        case .end: app.setTrim(end: t); app.player.seek(app.kept.last?.end ?? t)
                        default: app.player.seek(t.clamped(0, total))
                        }
                    }
                    .onEnded { _ in dragging = nil })
                .onTapGesture(count: 2) { app.resetTrim() }
                .animation(dragging == nil ? Motion.base : nil, value: kept)
                .animation(Motion.snap, value: app.highlightedStep)
            }
            .frame(height: theme.layout.filmstrip)
            // The handles show the range too, so its numbers go first when space runs out.
            ViewThatFits(in: .horizontal) { times(range: true); times(range: false) }
            .frame(height: 26)
        }
        .accessibilityElement(children: .contain)
    }

    private func times(range: Bool) -> some View {
        let total = file.media.duration, kept = app.kept
        let first = kept.first?.start ?? 0, last = kept.last?.end ?? total
        return HStack(spacing: theme.spacing.s) {
            IconButton(symbol: app.player.isPlaying ? "pause.fill" : "play.fill", help: "Play or pause (Space)") { app.player.toggle() }
                .contentTransition(.symbolEffect(.replace))
            Text("\(Format.time(app.player.time, precise: true)) / \(Format.time(total))").font(theme.font(.mono)).foregroundStyle(theme.colors.textSecondary).fixedSize()
            Spacer(minLength: 0)
            if let searching = file.searchingScenes {
                Text("Finding scenes · \(Int(searching * 100)) %").font(theme.font(.caption)).monospacedDigit().foregroundStyle(theme.colors.textSecondary).transition(.opacity)
            } else if let scenes = file.scenes {
                Text(scenes.isEmpty ? "One shot" : "\(scenes.count + 1) scenes").font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary).transition(.opacity)
            } else if file.media.video != nil {
                Button("Find scenes") { if let t = app.tools { file.findScenes(t) } }.buttonStyle(PButtonStyle(kind: .quiet, compact: true))
                    .help("Marks where one shot changes to the next. Handles and playhead then stick to the marks.").transition(.opacity)
            }
            if range {
                Text(kept.count > 1 ? "\(kept.count) parts" : "\(Format.time(first)) – \(Format.time(last))").font(theme.font(.mono)).fixedSize()
                    .foregroundStyle(kept.count == 1 && first == 0 && last >= total - 0.01 ? theme.colors.textTertiary : theme.colors.textPrimary).contentTransition(.numericText())
            }
        }
    }

    private var pictures: some View {
        HStack(spacing: 0) {
            if file.media.video == nil {
                HStack(alignment: .center, spacing: 1) {
                    ForEach(Array(file.waveform.enumerated()), id: \.offset) { _, v in
                        Capsule().fill(theme.colors.textTertiary).frame(maxWidth: .infinity).frame(height: max(2, CGFloat(v) * 50))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(Array(file.frames.enumerated()), id: \.offset) { _, image in
                ZStack {
                    Rectangle().fill(theme.colors.controlFill)
                    if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).transition(.opacity) }
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipped()
            }
        }
        .background(theme.colors.controlFill)
    }

    private func handle(_ which: Handle) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(theme.colors.accent)
            .overlay(Capsule().fill(theme.colors.onAccent.opacity(0.6)).frame(width: 2, height: 16))
            .frame(width: 10, height: theme.layout.filmstrip + 6)
            .scaleEffect(dragging == which && !Motion.reduce ? 1.08 : 1).animation(Motion.snap, value: dragging)
            .pointerStyle(.frameResize(position: which == .start ? .leading : .trailing))
            .accessibilityElement().accessibilityLabel(which == .start ? "Start of the trim" : "End of the trim")
            .accessibilityValue(Format.time((which == .start ? app.kept.first?.start : app.kept.last?.end) ?? 0))
            .accessibilityAdjustableAction { d in
                let step = d == .increment ? 1.0 : -1.0
                if which == .start { app.setTrim(start: (app.kept.first?.start ?? 0) + step) } else { app.setTrim(end: (app.kept.last?.end ?? 0) + step) }
            }
    }

    private func gaps(_ kept: [TimeSpan], _ total: Double) -> [TimeSpan] {
        var out: [TimeSpan] = [], at = 0.0
        for k in kept { out.append(TimeSpan(at, k.start)); at = k.end }
        return out + [TimeSpan(at, total)]
    }

    private func snapped(_ t: Double, tolerance: Double) -> Double {
        (file.scenes ?? []).min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) < tolerance ? $0 : nil } ?? t
    }

    private func stepSpan(_ total: Double) -> TimeSpan? {
        switch app.highlightedStep {
        case let .trim(s, e, _)?: TimeSpan(s ?? 0, min(e ?? total, total))
        case let .removeRange(s, e)?: TimeSpan(s, min(e, total))
        case let .fade(i, o)?: (i ?? 0) > 0 ? TimeSpan(app.kept.first?.start ?? 0, min((app.kept.first?.start ?? 0) + (i ?? 0), total)) : TimeSpan(max(0, (app.kept.last?.end ?? total) - (o ?? 0)), app.kept.last?.end ?? total)
        case nil: nil
        default: TimeSpan(0, total)
        }
    }
}

/// The fitting presets, the chips of the chosen one, and Run.
struct PresetRow: View {
    let file: OpenFile
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Namespace private var glide

    /// With both panels open there is room for fewer presets, and the bottom row takes two lines.
    @ViewState private var width: CGFloat = 800
    private var few: Int { width < 380 ? 2 : width < 560 ? 3 : 4 }

    var body: some View {
        let order = Presets.suggested(file.media)
        let shown = visible(order)
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            VStack(alignment: .leading, spacing: theme.spacing.xs) {
                HStack(spacing: theme.spacing.xs) {
                    ForEach(shown, id: \.self) { tile($0).transition(Motion.presence()) }
                    Button { animate(.base) { app.showsAllPresets.toggle() } } label: {
                        HStack(spacing: 4) { Text(app.showsAllPresets ? "Fewer" : "More"); Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(app.showsAllPresets ? 180 : 0)) }
                    }
                    .buttonStyle(PButtonStyle(kind: .quiet))
                    Spacer(minLength: 0)
                }
                if app.showsAllPresets {
                    let rest = (order.map(PresetChoice.builtIn) + app.savedPresets.map { .saved($0.id) }).filter { !shown.contains($0) }
                    FlowRow(spacing: theme.spacing.xs) { ForEach(rest, id: \.self) { tile($0) } }
                        .transition(Motion.presence(from: .top, anchor: .top))
                }
            }
            if width < 700 { settings }
            HStack(spacing: theme.spacing.s) {
                if width >= 700 { settings }
                Spacer(minLength: 0)
                if app.files.count > 1 {
                    SegmentedControl(items: [(true, "All \(app.files.count) files"), (false, "This file")], selection: Binding(get: { app.allFiles }, set: { app.allFiles = $0 }), compact: true)
                }
                if app.presetJob?.isActive == false { IconButton(symbol: "arrow.uturn.backward", help: "Set up another edit") { app.dismissPresetJob() }.transition(.opacity) }
                RunButton(title: app.runsOnAll ? "Run on \(app.files.count) files" : "Run", job: app.presetJob, primary: app.shownPlan == nil) { app.run() }
                    .frame(minWidth: 130, maxWidth: 190).modifier(DragResult(job: app.presetJob))
                    .shake(app.refusals)
            }
            .frame(minHeight: 30)
        }
        .animation(Motion.base, value: app.choice)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var settings: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: theme.spacing.s) { chips; facts.fixedSize() }
            VStack(alignment: .leading, spacing: theme.spacing.s) { HStack(spacing: theme.spacing.s) { chips }; facts }
        }
        .id(app.choice).transition(.opacity)
    }

    /// Always contains the chosen preset, so the highlight never leaves the screen.
    private func visible(_ order: [PresetKind]) -> [PresetChoice] {
        var list = order.prefix(few).map(PresetChoice.builtIn)
        if !list.contains(app.choice), !app.showsAllPresets { list[few - 1] = app.choice }
        return list
    }

    private func tile(_ choice: PresetChoice) -> some View {
        let on = app.choice == choice, blocked = app.problem(choice, file)
        let kind: PresetKind? = if case let .builtIn(k) = choice { k } else { nil }
        let saved = app.savedPresets.first { choice == .saved($0.id) }
        return Button { app.choose(choice) } label: {
            Label(kind?.shortTitle ?? saved?.name ?? "", systemImage: kind?.symbol ?? "star")
                .labelStyle(.titleAndIcon).font(theme.font(.label)).lineLimit(1).fixedSize()
                .foregroundStyle(on ? theme.colors.textPrimary : theme.colors.textSecondary)
                .padding(.horizontal, theme.spacing.m).frame(height: 32)
                .background {
                    ZStack {
                        RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).fill(theme.colors.controlFill)
                        if on {
                            RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).fill(theme.colors.accent.opacity(0.16))
                                .overlay(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).strokeBorder(theme.colors.accent.opacity(0.7)))
                                .matchedGeometryEffect(id: "choice", in: glide, properties: Motion.reduce ? [] : .frame)
                        }
                    }
                }
                .opacity(blocked == nil ? 1 : 0.4).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .help(blocked ?? kind.map { "\($0.title). \($0.detail)" } ?? "Your preset")
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu {
            if let saved { Button("Delete preset") { animate(.base) { app.savedPresets.removeAll { $0.id == saved.id }; app.savePresets(); if on { app.choose(.builtIn(Presets.suggested(file.media)[0])) } } } }
        }
    }

    // MARK: Chips

    private func option<V>(_ path: WritableKeyPath<PresetOptions, V>) -> Binding<V> {
        Binding(get: { app.settings.stored.options[keyPath: path] }, set: { v in animate(.base) { app.settings.stored.options[keyPath: path] = v; app.dismissPresetJob() } })
    }

    @ViewBuilder private var chips: some View {
        if case let .builtIn(kind) = app.choice {
            switch kind {
            case .playAnywhere:
                ChipMenu(label: "Quality", options: Quality.allCases.filter { $0 != .best || app.capabilities.x264 }.map { ($0, $0.title, $0 == .best ? "x264, slow and small" : nil) }, selection: option(\.quality), trigger: "Quality")
            case .smaller:
                ChipMenu(label: "Quality", options: [(.high, "High", "About 70 % of the size"), (.medium, "Medium", "About 45 % of the size"), (.low, "Low", "About 25 % of the size")], selection: option(\.smallerQuality), trigger: "Quality")
                if let h = file.media.video?.height {
                    ChipMenu(label: "Resolution", options: [(0, "Original", nil)] + [2160, 1440, 1080, 720, 480].filter { $0 < h }.map { ($0, "\($0)p", nil) },
                             selection: Binding(get: { let v = option(\.height).wrappedValue; return v < h ? v : 0 }, set: { option(\.height).wrappedValue = $0 }), trigger: "Resolution")
                }
            case .sizeLimit: NumberChip(label: "Under", unit: "MB", value: option(\.limitMB), range: 0.1...1_000_000)
            case .container: ChipMenu(label: nil, options: [.mp4, .mov, .mkv].map { ($0, $0.title, nil) }, selection: option(\.container), trigger: "Container")
            case .audioOnly: ChipMenu(label: nil, options: [(.m4a, "M4A", "Small, plays on every Apple device"), (.mp3, "MP3", "Plays everywhere"), (.wav, "WAV", "Uncompressed and large")], selection: option(\.audio), trigger: "Format")
            case .gif:
                ChipMenu(label: "Width", options: [240, 320, 480, 640, 960].map { ($0, "\($0) px", nil) }, selection: option(\.gifWidth), trigger: "Width")
                ChipMenu(label: "Frames", options: [(8.0, "8 fps", nil), (12, "12 fps", nil), (15, "15 fps", nil), (24, "24 fps", nil)], selection: option(\.gifFPS), trigger: "Frames")
            case .trim: ChipMenu(label: nil, options: [(.fast, "Fast", "Copies the video, starts on a keyframe"), (.exact, "Exact", "Re-encodes, cuts on the chosen frame")], selection: option(\.trimMode), trigger: "Trim")
            case .removeAudio: EmptyView()
            }
        }
    }

    @ViewBuilder private var facts: some View {
        switch app.checkedPlan(file) {
        case let .success(p):
            VStack(alignment: .leading, spacing: 1) {
                Text(Facts.line(p)).contentTransition(.numericText())
                if let note = keyframeNote(p) ?? p.notes.first { Text(note).foregroundStyle(theme.colors.textTertiary) }
            }
            .font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary).lineLimit(1)
        case let .failure(e):
            Text(app.choice == .builtIn(.trim) && !file.isTrimmed ? "Drag the orange handles to choose a part." : e.reason)
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary).lineLimit(2)
        }
    }

    private func keyframeNote(_ p: CheckedPlan) -> String? {
        guard p.isCopy, p.keepsVideo, let start = p.kept.first?.start, start > 0, let k = file.keyframe, start - k > 0.05 else { return nil }
        return "Fast can start at \(Format.time(k)), the keyframe before"
    }
}

enum Facts {
    static func line(_ p: CheckedPlan) -> String {
        var parts = [Format.time(p.duration), p.isCopy ? "No re-encoding" : "Re-encodes"]
        if let b = p.estimatedBytes { parts.append((p.limitBytes != nil ? "under " : "about ") + Format.bytes(p.limitBytes ?? b)) }
        return parts.joined(separator: " · ")
    }
}

/// A chip with a number that is edited in place.
struct NumberChip: View {
    let label: String
    let unit: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    @Environment(\.theme) private var theme
    @ViewState private var text = ""
    @ViewState private var refusals = 0
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: theme.spacing.xs) {
            Text(label).foregroundStyle(theme.colors.textSecondary)
            TextField("", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing).frame(width: 44).focused($focused)
                .onSubmit { focused = false }.foregroundStyle(theme.colors.textPrimary).accessibilityLabel("\(label) \(unit)")
            Text(unit).foregroundStyle(theme.colors.textSecondary)
        }
        .font(theme.font(.label)).padding(.horizontal, 10).frame(height: 26)
        .background(Capsule().fill(theme.colors.controlFill).overlay(Capsule().strokeBorder(focused ? theme.colors.accent : .clear)))
        .shake(refusals)
        .onAppear { text = Format.number(value) }
        .onChange(of: focused) { _, now in
            guard !now else { return }
            if let v = Double(text.replacingOccurrences(of: ",", with: ".")), range.contains(v) { value = v } else { refusals += 1 }
            text = Format.number(value)
        }
    }
}

/// Lays its children out in lines.
struct FlowRow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(subviews, proposal.width ?? .infinity).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, p) in zip(subviews, place(subviews, bounds.width).points) { view.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: min(bounds.width, view.sizeThatFits(.unspecified).width), height: nil)) }
    }
    private func place(_ views: Subviews, _ width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in views {
            var s = v.sizeThatFits(.unspecified)
            if s.width > width { s = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + s.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + line))
    }
}
