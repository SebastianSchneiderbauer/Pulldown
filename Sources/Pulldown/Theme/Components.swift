import SwiftUI

// MARK: - Buttons

enum ButtonKind { case primary, secondary, quiet, destructive }

/// Every button in the app. Presses respond immediately (snap spring), hover lifts the fill.
struct PButtonStyle: ButtonStyle {
    var kind: ButtonKind = .secondary
    var compact = false
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        PButtonBody(configuration: configuration, kind: kind, compact: compact, fullWidth: fullWidth)
    }
}

private struct PButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: ButtonKind
    let compact: Bool
    let fullWidth: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hover = false

    var body: some View {
        configuration.label
            .font(theme.font(.label))
            .lineLimit(1)
            .padding(.horizontal, compact ? theme.spacing.s : theme.spacing.m)
            .frame(height: compact ? 24 : 30)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .foregroundStyle(foreground)
            .background(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous).fill(fill))
            .contentShape(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous))
            .scaleEffect(configuration.isPressed && !Motion.reduce ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.45)
            .animation(Motion.snap, value: configuration.isPressed)
            .animation(Motion.snap, value: hover)
            .onHover { hover = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: theme.colors.onAccent
        case .destructive: theme.colors.danger
        case .secondary: theme.colors.textPrimary
        case .quiet: hover ? theme.colors.textPrimary : theme.colors.textSecondary
        }
    }

    private var fill: Color {
        let c = theme.colors
        switch kind {
        case .primary:
            return configuration.isPressed ? c.accent.opacity(0.8) : hover ? c.accent.opacity(0.92) : c.accent
        case .secondary, .destructive:
            return configuration.isPressed ? c.controlFillPressed : hover ? c.controlFillHover : c.controlFill
        case .quiet:
            return configuration.isPressed ? c.controlFillPressed : hover ? c.controlFill : .clear
        }
    }
}

/// A square icon button for the top bar and cards.
struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    var action: () -> Void
    @Environment(\.theme) private var theme
    @ViewState private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(active ? theme.colors.accent : hover ? theme.colors.textPrimary : theme.colors.textSecondary)
                .background(RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
                    .fill(active ? theme.colors.accent.opacity(0.14) : hover ? theme.colors.controlFillHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(Motion.snap, value: hover)
        .animation(Motion.snap, value: active)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !Motion.reduce ? 0.94 : 1)
            .opacity(configuration.isPressed && Motion.reduce ? 0.7 : 1)
            .animation(Motion.snap, value: configuration.isPressed)
    }
}

// MARK: - Segmented control with a gliding highlight

struct SegmentedControl<Value: Hashable>: View {
    let items: [(value: Value, title: String)]
    @Binding var selection: Value
    var pulse: Value? = nil
    var compact = false
    var dimmed: (Value) -> Bool = { _ in false }
    @Environment(\.theme) private var theme
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let selected = item.value == selection
                Button {
                    animate(.base) { selection = item.value }
                } label: {
                    Text(item.title)
                        .font(theme.font(.label)).fixedSize()
                        .foregroundStyle(selected ? theme.colors.textPrimary : dimmed(item.value) ? theme.colors.textTertiary : theme.colors.textSecondary)
                        .padding(.horizontal, compact ? 8 : 11)
                        .frame(height: compact ? 22 : 26)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: theme.radii.control - 1, style: .continuous)
                                    .fill(theme.colors.selection)
                                    .shadow(color: theme.colors.shadow.opacity(theme.isDark ? 0.4 : 0.12), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "highlight", in: ns, properties: Motion.reduce ? [] : .frame)
                            }
                        }
                        .contentShape(Rectangle())
                        .modifier(Hop(trigger: pulse == item.value))
                }
                .buttonStyle(PressScaleStyle())
                .animation(Motion.snap, value: selected)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: theme.radii.control + 1, style: .continuous).fill(theme.colors.controlFill))
    }
}

// MARK: - Chip with an anchored menu

/// A quiet chip showing a default; clicking opens a small menu that grows out of the chip
/// and shrinks back into it.
struct ChipMenu<Value: Hashable>: View {
    let label: String?
    let options: [(value: Value, title: String, detail: String?)]
    @Binding var selection: Value
    let trigger: AnchoredMenu.Trigger
    /// Optional per-option font, e.g. to show each font in its own face.
    var optionFont: ((Value) -> Font?)? = nil
    @Environment(\.theme) private var theme
    @Environment(AppModel.self) private var app
    @ViewState private var hover = false

    var body: some View {
        let open = app.menu.trigger == trigger
        Button {
            app.menu.toggle(trigger, items: options.map { option in
                AnchoredMenu.Item(title: option.title, detail: option.detail, font: optionFont?(option.value)) { selection = option.value }
            }, selected: options.firstIndex { $0.value == selection } ?? 0)
        } label: {
            HStack(spacing: theme.spacing.xs) {
                if let label {
                    Text(label).foregroundStyle(theme.colors.textSecondary)
                }
                Text(options.first { $0.value == selection }?.title ?? "")
                    .foregroundStyle(theme.colors.textPrimary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(theme.colors.textTertiary)

            }
            .font(theme.font(.label))
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(open ? theme.colors.controlFillPressed : hover ? theme.colors.controlFillHover : theme.colors.controlFill))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(Motion.snap, value: hover)
        .menuAnchor(trigger)
        .accessibilityLabel(label ?? trigger)
        .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
    }
}

// MARK: - Switch

struct PToggle: View {
    let title: String
    @Binding var isOn: Bool
    var detail: String? = nil
    var enabled = true
    @Environment(\.theme) private var theme

    var body: some View {
        Button { animate(.snap) { isOn.toggle() } } label: {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(theme.font(.label)).foregroundStyle(theme.colors.textPrimary)
                    if let detail {
                        Text(detail).font(theme.font(.caption)).foregroundStyle(theme.colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Capsule()
                    .fill(isOn ? theme.colors.accent : theme.colors.controlFillPressed)
                    .frame(width: 30, height: 18)
                    .overlay {
                        ForEach(Motion.reduce ? [false, true] : [false], id: \.self) { right in
                            Circle().fill(theme.colors.knob).padding(theme.spacing.xxs)
                                .shadow(color: theme.colors.ink.opacity(0.25), radius: 1, y: 0.5)
                                .offset(x: (Motion.reduce ? right : isOn) ? 6 : -6)
                                .opacity(!Motion.reduce || right == isOn ? 1 : 0)
                        }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.75)
        .animation(Motion.snap, value: isOn)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

// MARK: - Surfaces

extension View {
    /// A floating surface (cards, toasts, popovers): translucent fill, hairline, soft shadow.
    func surface(_ theme: Theme, radius: CGFloat? = nil, raised: Bool = true) -> some View {
        let r = radius ?? theme.radii.card
        let s = theme.shadows.card
        return background {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).fill(raised ? theme.colors.surfaceRaised : theme.colors.surface))
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(theme.colors.hairline))
                .shadow(color: theme.colors.shadow.opacity(raised ? 1 : 0.5), radius: s.radius, y: s.y)
        }
    }
}

struct SectionTitle: View {
    let text: String
    @Environment(\.theme) private var theme
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(theme.font(.headline))
            .foregroundStyle(theme.colors.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct KeyCap: View {
    let key: String
    @Environment(\.theme) private var theme
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key)
            .font(theme.font(.mono))
            .foregroundStyle(theme.colors.textTertiary)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(theme.colors.hairline))
    }
}

// MARK: - Feedback effects

/// A refused action: a small horizontal shake.
struct Shake: GeometryEffect {
    var amount: CGFloat = 5
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: amount * sin(animatableData * .pi * 4), y: 0))
    }
}

extension View {
    func shake(_ trigger: Int) -> some View {
        modifier(Shake(animatableData: CGFloat(trigger))).animation(Motion.reduce ? nil : Motion.snap, value: trigger)
    }
}

/// Completion: one small hop, then rest.
struct Hop: ViewModifier {
    let trigger: Bool
    @ViewState private var lifted = false
    func body(content: Content) -> some View {
        content
            .offset(y: lifted ? -3 : 0)
            .onChange(of: trigger) { _, now in
                guard now, !Motion.reduce else { return }
                withAnimation(Motion.snap) { lifted = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + Motion.file.snap.response) {
                    withAnimation(Motion.base) { lifted = false }
                }
            }
    }
}

/// "Needs attention": a slow breathe, never a blink.
struct Breathe: ViewModifier {
    let active: Bool
    @ViewState private var phase = false
    func body(content: Content) -> some View {
        content
            .opacity(active && phase ? 0.45 : 1)
            .onAppear { start() }
            .onChange(of: active) { _, _ in start() }
    }
    private func start() {
        guard active else { phase = false; return }
        withAnimation(Motion.breathe) { phase = true }
    }
}

// MARK: - Build compatibility

/// `@State` is a compiler macro in recent SDKs, and its plugin ships only with full Xcode.
/// `State` is still a property wrapper underneath, so this alias lets Pulldown build with just the
/// command line tools (and on CI) with identical behaviour.
typealias ViewState = SwiftUI.State
