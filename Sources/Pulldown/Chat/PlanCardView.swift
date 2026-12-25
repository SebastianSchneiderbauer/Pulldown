import AppKit
import PulldownCore
import SwiftUI

/// What will happen, before anything happens. Every value is a chip that can be changed here.
struct PlanCardView: View {
    let card: PlanCard
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            HStack(spacing: theme.spacing.s) {
                FiveBars(progress: card.job.map { $0.state == .finished ? 1 : $0.progress }, finished: card.job?.state == .finished)
                Text(card.name).font(theme.font(.label)).foregroundStyle(theme.colors.textSecondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Menu {
                    if card.checked?.still == nil { Button("Copy command") { copyCommand() } }
                    Button("Save as preset…") { app.offerSaving(card.plan, name: ChatModel.title(card)) }
                } label: { Image(systemName: "ellipsis").frame(width: 24, height: 20) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(theme.colors.textSecondary).accessibilityLabel("More")
            }
            VStack(alignment: .leading, spacing: theme.spacing.xs) {
                if card.plan.steps.isEmpty { Text("Convert to \(card.checked?.container.title ?? "another format")").font(theme.font(.body)).foregroundStyle(theme.colors.textPrimary) }
                ForEach(Array(card.plan.steps.enumerated()), id: \.offset) { i, step in
                    StepView(card: card, index: i, step: step).modifier(Enter(order: i))
                        .onHover { inside in if inside { app.highlightedStep = step } else if app.highlightedStep == step { app.highlightedStep = nil } }
                }
            }
            .disabled(card.job != nil)
            if let checked = card.checked, checked.still == nil, checked.hasPictureEffects { Look(card: card, plan: checked) }
            if let checked = card.checked {
                VStack(alignment: .leading, spacing: 2) {
                    Text((checked.frames == .all ? "\(checked.container.title) images" : checked.container.title) + " · " + Facts.line(checked)).contentTransition(.numericText())
                    ForEach(checked.notes, id: \.self) { Text($0).foregroundStyle(theme.colors.textTertiary) }
                }
                .font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary)
            }
            if let refusal = card.refusal { Text(refusal).font(theme.font(.caption)).foregroundStyle(theme.colors.danger).fixedSize(horizontal: false, vertical: true).transition(Motion.presence(from: .top)) }
            RunButton(title: "Run", job: card.job, fixable: true) { app.chat.run(card) }.modifier(DragResult(job: card.job))
        }
        .padding(theme.spacing.m)
        .background {
            let shape = RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous)
            shape.fill(theme.colors.controlFill).overlay(shape.strokeBorder(theme.colors.hairline))
        }
        .shake(card.refusals)
        .onDisappear { app.highlightedStep = nil }
    }

    private func copyCommand() {
        guard let p = card.checked else { return }
        let base = p.input.url.deletingPathExtension().lastPathComponent
        let out = p.input.url.deletingLastPathComponent().appendingPathComponent(base + " (edited)").appendingPathExtension(p.container.ext)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Arguments.shellCommand(p, output: out), forType: .string)
        app.show("Command copied.")
    }
}

/// A video's current picture with the effects of the plan. Images show theirs in the window itself.
private struct Look: View {
    let card: PlanCard
    let plan: CheckedPlan
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var picture: NSImage?

    private struct Key: Equatable { var plan: EditPlan; var time: Double? }
    /// Follows the playhead, but not while it runs.
    private var key: Key { Key(plan: card.plan, time: card.job != nil || app.player.isPlaying || app.current?.media != plan.input ? nil : (app.player.time * 5).rounded() / 5) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
        ZStack {
            shape.fill(theme.colors.controlFillHover)
            if let picture { Image(nsImage: picture).resizable().interpolation(.high).clipShape(shape).id(ObjectIdentifier(picture)).transition(.opacity) }
        }
        .aspectRatio(CGFloat(plan.width) / CGFloat(max(1, plan.height)), contentMode: .fit)
        .frame(maxHeight: 190).frame(maxWidth: .infinity)
        .transition(Motion.presence(from: .top))
        .task(id: key) {
            // The old picture stays until the new one is ready.
            guard key.time != nil || picture == nil, let tools = app.tools else { return }
            try? await Task.sleep(for: .milliseconds(picture == nil ? 0 : 180))
            if Task.isCancelled { return }
            guard let new = await tools.look(plan, near: key.time ?? 0, height: 400), !Task.isCancelled else { return }
            withAnimation(Motion.crossfade) { picture = OpenFile.image(new) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Preview of the effects").accessibilityAddTraits(.isImage)
    }
}

/// Steps enter one after another.
private struct Enter: ViewModifier {
    let order: Int
    @ViewState private var here = false
    func body(content: Content) -> some View {
        content.opacity(here ? 1 : 0).offset(y: here || Motion.reduce ? 0 : 8)
            .onAppear { withAnimation(Motion.base.delay(Motion.reduce ? 0 : 0.05 * Double(order + 1))) { here = true } }
    }
}

private struct StepView: View {
    let card: PlanCard
    let index: Int
    let step: Step
    @Environment(\.theme) private var theme

    var body: some View {
        FlowRow(spacing: 5) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case let .word(w): Text(w).font(theme.font(.body)).foregroundStyle(theme.colors.textPrimary).frame(minHeight: 22)
                case let .value(text, parse, make):
                    ValueChip(card: card, text: text) { typed in parse(typed).map { card.replace(index, with: make($0)) } ?? false }
                case let .colour(hex, make):
                    // The system's colour field is unreadable this small, so it only takes the click.
                    Capsule().fill(Self.colour(hex)).overlay(Capsule().strokeBorder(theme.colors.hairline)).frame(width: 34, height: 22)
                        .overlay { ColorPicker("Colour", selection: Binding(get: { Self.colour(hex) }, set: { _ = card.replace(index, with: make(Self.hex($0))) }), supportsOpacity: false).labelsHidden().opacity(0.02) }
                        .clipShape(Capsule())
                case let .choice(text, options):
                    Menu { ForEach(options, id: \.0) { o in Button(o.0) { _ = card.replace(index, with: o.1) } } } label: { Text(text) }
                        .menuStyle(.borderlessButton).fixedSize().tint(theme.colors.textPrimary).font(theme.font(.label)).padding(.horizontal, 6).frame(height: 22)
                        .background(Capsule().fill(theme.colors.controlFillHover))
                }
            }
        }
    }

    enum Part {
        case word(String)
        case value(String, (String) -> Double?, (Double) -> Step)
        case choice(String, [(String, Step)])
        case colour(String, (String) -> Step)
    }

    /// Reads `1:42`, `1:02:03.5`, `102` and `12,5`.
    static func time(_ s: String) -> Double? {
        let p = s.replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard (1...3).contains(p.count), !p.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
        return p.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    static func colour(_ s: String) -> Color {
        guard let n = EffectCatalogue.color(.text(s)).flatMap({ Int($0.dropFirst(2), radix: 16) }) else { return .black }
        return Color(.sRGB, red: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }
    static func hex(_ c: Color) -> String {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "#000000" }
        return String(format: "#%02X%02X%02X", Int((n.redComponent.clamped(0, 1) * 255).rounded()), Int((n.greenComponent.clamped(0, 1) * 255).rounded()), Int((n.blueComponent.clamped(0, 1) * 255).rounded()))
    }

    static func number(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." || $0 == "-" })
    }

    private func at(_ t: Double, _ make: @escaping (Double) -> Step) -> Part { .value(Format.time(t), Self.time, make) }
    private func num(_ v: Double, _ unit: String, _ make: @escaping (Double) -> Step) -> Part { .value(Format.number(v) + unit, Self.number, make) }

    private var parts: [Part] {
        switch step {
        case let .trim(s, e, mode):
            let speed = Part.choice(mode == .fast ? "Fast" : "Exact", [("Fast", .trim(start: s, end: e, mode: .fast)), ("Exact", .trim(start: s, end: e, mode: .exact))])
            switch (s, e) {
            case let (s?, e?): return [.word("Keep"), at(s) { .trim(start: $0, end: e, mode: mode) }, .word("to"), at(e) { .trim(start: s, end: $0, mode: mode) }, speed]
            case let (s?, nil): return [.word("Cut everything before"), at(s) { .trim(start: $0, end: nil, mode: mode) }, speed]
            case let (nil, e?): return [.word("Cut from"), at(e) { .trim(start: nil, end: $0, mode: mode) }, .word("to the end"), speed]
            default: return [.word("Keep everything")]
            }
        case let .removeRange(s, e): return [.word("Cut out"), at(s) { .removeRange(start: $0, end: e) }, .word("to"), at(e) { .removeRange(start: s, end: $0) }]
        case let .scale(w, h):
            var out: [Part] = [.word("Scale to")]
            if let w { out += [num(Double(w), "", { .scale(width: Int($0), height: h) }), .word(h == nil ? "pixels wide" : "×")] }
            if let h { out += [num(Double(h), "", { .scale(width: w, height: Int($0)) }), .word(w == nil ? "pixels high" : "")] }
            return out
        case let .crop(x, y, w, h):
            return [.word("Crop to"), num(Double(w), "", { .crop(x: x, y: y, width: Int($0), height: h) }), .word("×"), num(Double(h), "", { .crop(x: x, y: y, width: w, height: Int($0)) }),
                    .word("from"), num(Double(x), "", { .crop(x: Int($0), y: y, width: w, height: h) }), .word(","), num(Double(y), "", { .crop(x: x, y: Int($0), width: w, height: h) })]
        case let .speed(f): return [.word("Play at"), num(f, "×") { .speed(factor: $0) }, .word("speed")]
        case let .volume(f): return [.word("Set the volume to"), num(f * 100, " %") { .volume(factor: $0 / 100) }]
        case let .fade(i, o):
            var out: [Part] = [.word("Fade")]
            if let i, i > 0 { out += [.word("in over"), num(i, " s") { .fade(fadeIn: $0, fadeOut: o) }] }
            if let o, o > 0 { out += [.word("out over"), num(o, " s") { .fade(fadeIn: i, fadeOut: $0) }] }
            return out
        case let .gif(w, f): return [.word("Make a GIF,"), num(Double(w ?? 480), " px") { .gif(width: Int($0), fps: f) }, .word("wide,"), num(f ?? 12, " fps") { .gif(width: w, fps: $0) }]
        case let .encode(e):
            func with(_ change: (inout Step.Encode) -> Void) -> Step { var c = e; change(&c); return .encode(c) }
            var out: [Part] = [.word("Encode")]
            if let c = e.codec { out.append(.choice(MediaInfo.codecName(c.rawValue), [("H.264", with { $0.codec = .h264 }), ("HEVC", with { $0.codec = .hevc }), ("VP9", with { $0.codec = .vp9 }), ("ProRes", with { $0.codec = .prores })])) }
            if let k = e.audioKbps { out += [.word("sound at"), num(k, " kbit/s") { v in with { $0.audioKbps = v } }] }
            if let q = e.quality, e.targetMB == nil, e.sizeRatio == nil {
                let levels = Quality.allCases.filter { $0 != .best || card.capabilities.x264 }
                out += [.word("in"), .choice(q.title, levels.map { q in (q.title, with { $0.quality = q }) }), .word("quality")]
            }
            if let r = e.sizeRatio { out += [.word("at about"), num((r * 100).rounded(), " %") { v in with { $0.sizeRatio = v / 100 } }, .word("of the size")] }
            if let mb = e.targetMB { out += [.word("under"), num(mb, " MB") { v in with { $0.targetMB = v } }] }
            if let f = e.fps { out += [.word("with"), num(f, " fps") { v in with { $0.fps = v } }] }
            return out
        case let .frame(t): return [.word("Save the frame at"), at(t) { .frame(at: $0) }]
        case let .frames(f?): return [.word("Save"), num(f, "") { .frames(fps: $0) }, .word("frames per second")]
        case let .slideshow(s): return [.word("Show each image for"), num(s, " s") { .slideshow(seconds: $0) }]
        case let .pdf(page):
            return [.word("Make a PDF, pages"), .choice(page == .fit ? "as large as the images" : page == .a4 ? "A4" : "Letter", [("as large as the images", .pdf(page: .fit)), ("A4", .pdf(page: .a4)), ("Letter", .pdf(page: .letter))])]
        case let .effect(e):
            func with(_ change: (inout Effect) -> Void) -> Step { var c = e; change(&c); return .effect(c) }
            var out: [Part] = [.word(e.entry?.title ?? e.name)]
            for (o, text) in e.details {
                let named = e.details.count > 1 || o.unit.isEmpty
                switch (o.value, e.options[o.key]) {
                case let (.number, .number(v)?): out += (named ? [.word(o.title)] : []) + [num(v, o.unit) { v in with { $0.options[o.key] = .number(v) } }]
                case let (.choice(all), _): out.append(.choice(text, all.map { c in (c.1, with { $0.options[o.key] = .text(c.0) }) }))
                case (.color, _): out += [.word(o.title), .colour(text) { v in with { $0.options[o.key] = .text(v) } }]
                default: out.append(.word("\(o.title) \(text)"))
                }
            }
            if let s = e.start { out += [.word("from"), at(s) { v in with { $0.start = v } }] }
            if let s = e.end { out += [.word("until"), at(s) { v in with { $0.end = v } }] }
            return out
        default: return [.word(step.words(duration: 0) { card.infos[$0]?.name ?? $0 })]
        }
    }
}

/// A value that turns into a small field on click.
private struct ValueChip: View {
    let card: PlanCard
    let text: String
    let commit: (String) -> Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    @ViewState private var editing = false
    @ViewState private var draft = ""
    @ViewState private var hover = false
    @ViewState private var refusals = 0
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            if editing {
                TextField("", text: $draft).textFieldStyle(.plain).focused($focused).frame(width: max(34, CGFloat(draft.count + 1) * 7.5))
                    .onSubmit { finish() }.onExitCommand { editing = false; card.pendingEdit = nil }
                    .onChange(of: focused) { _, now in if !now, editing { finish() } }
            } else {
                Text(text).contentTransition(.numericText())
            }
        }
        .font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary).padding(.horizontal, 7).frame(height: 22)
        .background(Capsule().fill(hover && enabled ? theme.colors.controlFillPressed : theme.colors.controlFillHover).overlay(Capsule().strokeBorder(editing ? theme.colors.accent : .clear)))
        .contentShape(Capsule()).onHover { hover = $0 }
        .onTapGesture { if enabled, !editing { begin() } }
        .animation(Motion.snap, value: hover).animation(Motion.base, value: text)
        .shake(refusals)
        .accessibilityElement(children: editing ? .contain : .ignore).accessibilityLabel(text).accessibilityAddTraits(.isButton).accessibilityAction { begin() }
    }

    private func begin() {
        draft = text
        editing = true
        // Pressing Run while typing takes the typed value along.
        card.pendingEdit = { finish() }
         Task { focused = true }
    }
    private func finish() {
        editing = false
        card.pendingEdit = nil
        if draft != text, !commit(draft) { refusals += 1 }
    }
}
