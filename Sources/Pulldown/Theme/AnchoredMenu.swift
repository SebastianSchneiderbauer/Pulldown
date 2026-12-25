import AppKit
import SwiftUI

/// Only the trigger lives inside the scroll view. The window resolves its anchor
/// and draws the menu above the video and the side panels.
@MainActor @Observable
final class AnchoredMenu {
    typealias Trigger = String
    struct Item {
        let title: String
        let detail: String?
        var font: Font? = nil
        let choose: () -> Void

        init(title: String, detail: String?, font: Font? = nil, choose: @escaping () -> Void) {
            self.title = title
            self.detail = detail
            self.font = font
            self.choose = choose
        }
    }

    private(set) var trigger: Trigger?
    private(set) var items: [Item] = []
    private(set) var selected = 0
    private(set) var highlight = 0

    func toggle(_ source: Trigger, items: [Item], selected: Int) {
        guard trigger != source, items.indices.contains(selected) else { close(); return }
        animate(.base) {
            self.items = items
            self.selected = selected
            highlight = selected
            trigger = source
        }
    }

    func close() {
        guard trigger != nil else { return }
        animate(.base) {
            trigger = nil
            items = []
        }
    }

    func focus(_ index: Int) {
        guard items.indices.contains(index) else { return }
        animate(.snap) { highlight = index }
    }

    func choose(_ index: Int) {
        guard items.indices.contains(index) else { return }
        let action = items[index].choose
        close()
        action()
    }

    /// The app's local key monitor runs before the window's shortcuts and default buttons.
    func handle(_ event: NSEvent) -> Bool {
        guard trigger != nil, event.type == .keyDown else { return false }
        switch event.keyCode {
        case 53: close()
        case 125, 126: focus((highlight + (event.keyCode == 125 ? 1 : -1) + items.count) % items.count)
        case 36, 76: choose(highlight)
        default:
            if event.modifierFlags.contains(.command) || event.keyCode == 48 { close(); return false }
        }
        return true
    }
}

private struct MenuAnchors: PreferenceKey {
    static let defaultValue: [AnchoredMenu.Trigger: Anchor<CGRect>] = [:]
    static func reduce(value: inout [AnchoredMenu.Trigger: Anchor<CGRect>], nextValue: () -> [AnchoredMenu.Trigger: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func menuAnchor(_ trigger: AnchoredMenu.Trigger) -> some View {
        anchorPreference(key: MenuAnchors.self, value: .bounds) { [trigger: $0] }
    }

    func menuLayer(_ menu: AnchoredMenu) -> some View {
        overlayPreferenceValue(MenuAnchors.self) { anchors in
            GeometryReader { geo in
                if let source = menu.trigger, let anchor = anchors[source] {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { menu.close() }
                        .transition(.identity)
                    MenuSurface(menu: menu, items: menu.items, source: source, trigger: geo[anchor], size: geo.size)
                        .zIndex(1)
                }
            }
            .ignoresSafeArea()
        }
    }
}

private struct MenuSurface: View {
    let menu: AnchoredMenu
    let items: [AnchoredMenu.Item]
    let source: AnchoredMenu.Trigger
    let trigger: CGRect
    let size: CGSize
    @Environment(\.theme) private var theme
    @Namespace private var highlight

    var body: some View {
        let spacing = theme.spacing
        let width = theme.layout.menuWidth
        let left = (trigger.midX - width / 2).clamped(spacing.s, size.width - width - spacing.s)
        let shadow = theme.shadows.popover
        let detailed = items.contains { $0.detail != nil }
        let rowHeight = theme.file.typography.body.size + (detailed ? theme.file.typography.caption.size + spacing.xxs : 0) + spacing.l
        let height = rowHeight * CGFloat(items.count) + spacing.xs * 2
        // Chips near the bottom of the window open their menu upwards.
        let up = trigger.maxY + spacing.xs + height > size.height - spacing.s
        let anchor = UnitPoint(x: (trigger.midX - left) / width, y: up ? 1 : 0)
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: spacing.s) {
                    Image(systemName: "checkmark")
                        .font(theme.font(.label))
                        .foregroundStyle(theme.colors.accent)
                        .opacity(index == menu.selected ? 1 : 0)
                    VStack(alignment: .leading, spacing: spacing.xxs) {
                        Text(item.title).font(item.font ?? theme.font(.body)).foregroundStyle(theme.colors.textPrimary)
                        if let detail = item.detail {
                            Text(detail).font(theme.font(.caption)).foregroundStyle(theme.colors.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, spacing.s)
                .frame(height: rowHeight)
                .background {
                    if menu.highlight == index {
                        RoundedRectangle(cornerRadius: theme.radii.control, style: .continuous)
                            .fill(theme.colors.controlFillPressed)
                            .matchedGeometryEffect(id: "row", in: highlight, properties: Motion.reduce ? [] : .position)
                    }
                }
                .contentShape(Rectangle())
                .onHover { if $0 { menu.focus(index) } }
                .onTapGesture { menu.choose(index) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
        .background(MenuAccessibility(menu: menu, title: source)
            .allowsHitTesting(false))
        .padding(spacing.xs)
        .frame(width: width)
        .background {
            let shape = RoundedRectangle(cornerRadius: theme.radii.card, style: .continuous)
            shape.fill(theme.colors.window)
                .overlay(shape.fill(theme.colors.surfaceRaised))
                .shadow(color: theme.colors.shadow, radius: shadow.radius, y: shadow.y)
        }
        .transition(Motion.presence(from: up ? .bottom : .top, anchor: anchor, distance: spacing.xs))
        .offset(x: left, y: up ? trigger.minY - spacing.xs - height : trigger.maxY + spacing.xs)
    }
}

/// SwiftUI buttons don't expose AXMenu/AXMenuItem. Supply the actual roles,
/// checkmarks and press actions without putting an AppKit popover on screen.
private struct MenuAccessibility: NSViewRepresentable {
    let menu: AnchoredMenu
    let title: String

    final class Item: NSAccessibilityElement {
        var choose: (() -> Void)?
        override func accessibilityPerformPress() -> Bool { choose?(); return true }
    }

    final class MenuView: NSView {
        override func layout() {
            super.layout()
            guard let children = accessibilityChildren() as? [Item], !children.isEmpty else { return }
            let height = bounds.height / CGFloat(children.count)
            for (index, child) in children.enumerated() {
                child.setAccessibilityFrameInParentSpace(CGRect(x: 0, y: bounds.height - CGFloat(index + 1) * height,
                                                               width: bounds.width, height: height))
            }
        }
    }

    func makeNSView(context: Context) -> NSView {
        let view = MenuView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.menu)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        view.setAccessibilityLabel(title)
        let children = menu.items.enumerated().map { index, option in
            let item = Item()
            item.setAccessibilityParent(view)
            item.setAccessibilityRole(.menuItem)
            item.setAccessibilityEnabled(true)
            item.setAccessibilityLabel([option.title, option.detail].compactMap { $0 }.joined(separator: ", "))
            item.setAccessibilityValue(index == menu.selected ? "Checked" : nil)
            item.setAccessibilitySelected(index == menu.highlight)
            item.choose = { [weak menu] in menu?.choose(index) }
            return item
        }
        view.setAccessibilityChildren(children)
        view.needsLayout = true
        if children.indices.contains(menu.highlight) {
            NSAccessibility.post(element: children[menu.highlight], notification: .focusedUIElementChanged)
        }
    }
}
