import AppKit
import PulldownCore
import SwiftUI

struct Composer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var height: CGFloat = 20
    @ViewState private var focused = false

    var body: some View {
        @Bindable var chat = app.chat
        let canSend = !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // With something typed the button sends, also while Claude answers: the message then waits.
        let stops = chat.isWorking && !canSend
        VStack(alignment: .leading, spacing: theme.spacing.s) {
            if chat.isOffline { Text("You’re offline. Your message is kept here.").font(theme.font(.caption)).foregroundStyle(theme.colors.warning).transition(Motion.presence(from: .bottom)) }
            VStack(alignment: .leading, spacing: theme.spacing.s) {
                if let file = app.current {
                    HStack(spacing: 6) {
                        if let poster = file.poster { Image(nsImage: poster).resizable().aspectRatio(contentMode: .fill).frame(width: 24, height: 16).clipShape(RoundedRectangle(cornerRadius: 3)) }
                        else { Image(systemName: "waveform").font(.system(size: 10)) }
                        Text(file.media.name).font(theme.font(.caption)).lineLimit(1).truncationMode(.middle)
                    }
                    .foregroundStyle(theme.colors.textSecondary).padding(.horizontal, 6).frame(height: 22).background(RoundedRectangle(cornerRadius: 6).fill(theme.colors.controlFill))
                    .id(file.id).transition(Motion.presence(from: .bottom)).help("The chat is about this file. Drop another one here to change it.")
                }
                ComposerText(text: $chat.draft, height: $height, focused: $focused, focusRequests: chat.focusRequests, theme: theme,
                             time: timeReference, submit: { chat.submit() })
                    .frame(height: height)
                    .overlay(alignment: .topLeading) {
                        if chat.draft.isEmpty { Text("Ask for an edit").font(theme.font(.body)).foregroundStyle(theme.colors.textTertiary).allowsHitTesting(false) }
                    }
                HStack(spacing: theme.spacing.xs) {
                    PickerChip()
                    ModeChip()
                    Spacer(minLength: 0)
                    Button { stops ? chat.stop() : chat.submit() } label: {
                        Image(systemName: stops ? "stop.fill" : "arrow.up").contentTransition(.symbolEffect(.replace))
                            .font(.system(size: 12, weight: .bold)).frame(width: 28, height: 28)
                            .foregroundStyle(canSend || chat.isWorking ? theme.colors.onAccent : theme.colors.textTertiary)
                            .background(Circle().fill(canSend || chat.isWorking ? theme.colors.accent : theme.colors.controlFill))
                    }
                    .buttonStyle(PressScaleStyle()).animation(Motion.snap, value: canSend).animation(Motion.snap, value: chat.isWorking)
                    .help(stops ? "Stop (Esc)" : "Send (Return)").accessibilityLabel(stops ? "Stop" : "Send")
                }
            }
            .padding(theme.spacing.m)
            .background {
                let shape = RoundedRectangle(cornerRadius: theme.radii.panel, style: .continuous)
                shape.fill(theme.colors.controlFill).overlay(shape.strokeBorder(focused ? theme.colors.accent.opacity(0.6) : theme.colors.hairline))
            }
            .animation(Motion.base, value: height).animation(Motion.snap, value: focused)
        }
        .overlay(alignment: .bottomLeading) { if chat.pickerOpen { ModelPicker().offset(y: -46).transition(Motion.presence(from: .bottom, anchor: UnitPoint(x: 0.2, y: 1))) } }
    }

    /// What `@` inserts: the selection if there is one, otherwise the playhead.
    private func timeReference() -> String {
        guard let file = app.current else { return "@" }
        return file.isTrimmed ? "\(Format.time(file.trim.start))–\(Format.time(file.trim.end))" : Format.time(app.player.time)
    }
}

private struct ModeChip: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        ChipMenu(label: nil, options: PlanMode.allCases.map { ($0, $0.title, $0.detail) },
                 selection: Binding(get: { app.settings.stored.planMode }, set: { m in animate(.snap) { app.settings.stored.planMode = m } }), trigger: "Edit plans")
            .help("Normal waits for Run. Auto runs each edit at once. Originals are never changed.")
    }
}

private struct PickerChip: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @ViewState private var hover = false
    var body: some View {
        Button { app.chat.togglePicker() } label: {
            Text(app.chat.choiceTitle).contentTransition(.opacity).font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 26)
                .background(Capsule().fill(app.chat.pickerOpen ? theme.colors.controlFillPressed : hover ? theme.colors.controlFillHover : theme.colors.controlFill))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle()).onHover { hover = $0 }.animation(Motion.snap, value: hover).animation(Motion.snap, value: app.chat.choiceTitle)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { app.chat.pickerChipFrame = $0 }
        .help("Model and effort (⇧⌘M). A change applies to the next message.")
    }
}

/// Models above, effort below. Up and Down change the model, Left and Right the effort.
private struct ModelPicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme
    @Namespace private var glide

    var body: some View {
        let chat = app.chat
        let efforts = chat.model.efforts, at = efforts.firstIndex(of: chat.effort) ?? 0
        VStack(alignment: .leading, spacing: theme.spacing.m) {
            VStack(spacing: 2) {
                ForEach(chat.models) { m in
                    let off = chat.unavailable.contains(m.id)
                    Button { chat.choose(model: m) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) { Text(m.name).font(theme.font(.label)); Text(m.version).font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary) }
                                Text(off ? "Not part of your plan" : m.detail).font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(theme.colors.textPrimary).padding(.horizontal, 10).frame(height: 40)
                        .background {
                            if m.id == chat.model.id {
                                RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).fill(theme.colors.controlFillPressed)
                                    .matchedGeometryEffect(id: "model", in: glide, properties: Motion.reduce ? [] : .frame)
                            }
                        }
                        .opacity(off ? 0.45 : 1).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(m.id == chat.model.id ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("Effort").foregroundStyle(theme.colors.textSecondary); Spacer(); Text(ChatModel.efforts[chat.effort] ?? "").foregroundStyle(theme.colors.textPrimary).contentTransition(.opacity).id(chat.effort) }.font(theme.font(.label))
                GeometryReader { geo in
                    let w = geo.size.width - 16, gap = efforts.count > 1 ? w / CGFloat(efforts.count - 1) : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.colors.controlFillPressed).frame(height: 4).padding(.horizontal, 6)
                        ForEach(Array(efforts.enumerated()), id: \.element) { i, _ in Circle().fill(theme.colors.textTertiary).frame(width: 4, height: 4).offset(x: 6 + CGFloat(i) * gap).transition(.scale.combined(with: .opacity)) }
                        Circle().fill(theme.colors.knob).shadow(color: theme.colors.ink.opacity(0.3), radius: 2, y: 1).frame(width: 16, height: 16).offset(x: CGFloat(at) * gap)
                    }
                    .frame(height: 18).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                        guard gap > 0 else { return }
                        chat.choose(effort: efforts[Int(((g.location.x - 8) / gap).rounded()).clamped(0, efforts.count - 1)])
                    })
                }
                .frame(height: 18)
                .accessibilityElement().accessibilityLabel("Effort").accessibilityValue(ChatModel.efforts[chat.effort] ?? "")
                .accessibilityAdjustableAction { chat.stepEffort($0 == .increment ? 1 : -1) }
            }
            .padding(.horizontal, 10).padding(.bottom, 6)
        }
        .padding(6).frame(width: 268)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { chat.pickerFrame = $0 }
        .background {
            let shape = RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous)
            shape.fill(theme.colors.window).overlay(shape.fill(theme.colors.surfaceRaised)).overlay(shape.strokeBorder(theme.colors.hairline))
                .shadow(color: theme.colors.shadow, radius: theme.shadows.popover.radius, y: theme.shadows.popover.y)
        }
        .animation(Motion.snap, value: chat.model.id).animation(Motion.snap, value: chat.effort)
    }
}

extension ChatModel {
    func togglePicker() {
        if !app.chatOpen { app.toggleChat() }
        animate(.base) { pickerOpen.toggle() }
    }
    func choose(model: ClaudeModel) {
        guard !unavailable.contains(model.id) else { app.refuse("\(model.name) isn’t part of your Claude plan."); return }
        animate(.snap) { app.settings.stored.model = model.id }
    }
    func choose(effort: String) { if effort != self.effort { animate(.snap) { app.settings.stored.effort = effort } } }
    func stepEffort(_ by: Int) {
        guard let i = model.efforts.firstIndex(of: effort), model.efforts.indices.contains(i + by) else { return }
        choose(effort: model.efforts[i + by])
    }
    func pickerKey(_ code: UInt16, _ mods: NSEvent.ModifierFlags) -> Bool {
        guard mods.isEmpty else { return false }
        switch code {
        case 125, 126:
            let list = models.filter { !unavailable.contains($0.id) }
            guard let i = list.firstIndex(where: { $0.id == model.id }), !list.isEmpty else { return true }
            choose(model: list[(i + (code == 125 ? 1 : -1) + list.count) % list.count])
        case 123: stepEffort(-1)
        case 124: stepEffort(1)
        case 53, 36, 76: animate(.base) { pickerOpen = false }
        default: animate(.base) { pickerOpen = false }; return false
        }
        return true
    }
}

/// The growing text field: up to six lines, Return sends, Shift+Return adds a line, `@` inserts a time chip.
private struct ComposerText: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    @Binding var focused: Bool
    let focusRequests: Int
    let theme: Theme
    let time: () -> String
    let submit: () -> Void

    static let chip = NSAttributedString.Key("pulldown.time")

    final class Field: NSTextView {
        var onFocus: ((Bool) -> Void)?
        override func becomeFirstResponder() -> Bool { onFocus?(true); return super.becomeFirstResponder() }
        override func resignFirstResponder() -> Bool { onFocus?(false); return super.resignFirstResponder() }
        // Files dropped on the text belong to the chat, not into the sentence.
        override var acceptableDragTypes: [NSPasteboard.PasteboardType] { [.string] }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerText
        var requests = 0
        init(_ p: ComposerText) { parent = p }

        var plain: [NSAttributedString.Key: Any] { [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(parent.theme.colors.textPrimary)] }

        func textDidChange(_ n: Notification) {
            guard let v = n.object as? NSTextView else { return }
            v.typingAttributes = plain
            parent.text = v.string
            measure(v)
        }

        func measure(_ v: NSTextView) {
            guard let lm = v.layoutManager, let tc = v.textContainer else { return }
            lm.ensureLayout(for: tc)
            let line = lm.defaultLineHeight(for: NSFont.systemFont(ofSize: 13))
            let h = min(max(line, lm.usedRect(for: tc).height), line * 6).rounded(.up)
            if abs(h - parent.height) > 0.5 { DispatchQueue.main.async { self.parent.height = h } }
        }

        func textView(_ v: NSTextView, doCommandBy s: Selector) -> Bool {
            if s == #selector(NSResponder.insertNewline(_:)) {
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { v.insertNewlineIgnoringFieldEditor(nil) } else { parent.submit() }
                return true
            }
            // A time chip goes as a whole.
            if s == #selector(NSResponder.deleteBackward(_:)), v.selectedRange().length == 0, v.selectedRange().location > 0, let st = v.textStorage {
                var r = NSRange()
                if st.attribute(ComposerText.chip, at: v.selectedRange().location - 1, longestEffectiveRange: &r, in: NSRange(location: 0, length: st.length)) != nil {
                    v.insertText("", replacementRange: r)
                    return true
                }
            }
            return false
        }

        func textView(_ v: NSTextView, shouldChangeTextIn range: NSRange, replacementString s: String?) -> Bool {
            guard s == "@" else { return true }
            let before = range.location == 0 ? " " : (v.string as NSString).substring(with: NSRange(location: range.location - 1, length: 1))
            // Inside a word it is an ordinary character, as in an address.
            guard before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
            let value = parent.time()
            guard value != "@" else { return true }
            var look = plain
            look[ComposerText.chip] = UUID().uuidString
            look[.backgroundColor] = NSColor(parent.theme.colors.accent).withAlphaComponent(0.24)
            let insert = NSMutableAttributedString(string: value, attributes: look)
            insert.append(NSAttributedString(string: " ", attributes: plain))
            v.textStorage?.replaceCharacters(in: range, with: insert)
            v.setSelectedRange(NSRange(location: range.location + insert.length, length: 0))
            v.didChangeText()
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let v = Field(usingTextLayoutManager: false)
        v.delegate = context.coordinator
        v.drawsBackground = false
        v.isRichText = false
        v.allowsUndo = true
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        v.isVerticallyResizable = true
        v.autoresizingMask = [.width]
        v.typingAttributes = context.coordinator.plain
        v.setAccessibilityLabel("Ask for an edit")
        let focused = $focused
        v.onFocus = { now in DispatchQueue.main.async { focused.wrappedValue = now } }
        let s = NSScrollView()
        s.documentView = v
        s.drawsBackground = false
        s.hasVerticalScroller = false
        return s
    }

    func updateNSView(_ s: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard let v = s.documentView as? Field else { return }
        v.insertionPointColor = NSColor(theme.colors.accent)
        v.typingAttributes = c.plain
        if v.string != text {
            v.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: c.plain))
            c.measure(v)
        }
        if c.requests != focusRequests {
            c.requests = focusRequests
            DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        }
    }
}
