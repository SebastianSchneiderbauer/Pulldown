import AppKit
import PulldownCore
import SwiftUI

// MARK: - Theme file

/// The decoded `theme.json`. Every colour, font, spacing value, radius and motion timing
/// in the app comes from here. A user can drop their own `theme.json` into
/// `~/Library/Application Support/Pulldown/` to restyle the whole app.
struct ThemeFile: Codable {
    struct Palette: Codable {
        var window, canvas, surface, surfaceRaised, scrim, hairline: String
        var textPrimary, textSecondary, textTertiary: String
        var controlFill, controlFillHover, controlFillPressed, selection, onAccent: String
        var danger, success, warning: String
        var checkerLight, checkerDark, shadow: String
        var knob, ink: String?
    }
    struct Accent: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        var dark: String
        var light: String
    }
    struct FontToken: Codable {
        var size: CGFloat
        var weight: String
    }
    struct Typography: Codable {
        var design: String
        var title, headline, body, label, caption, mono: FontToken
    }
    struct Spacing: Codable { var xxs, xs, s, m, l, xl, xxl: CGFloat }
    struct Radii: Codable { var control, chip, card, panel, dropZone: CGFloat }
    struct Shadow: Codable { var radius: CGFloat; var y: CGFloat }
    struct Shadows: Codable { var popover, card: Shadow }
    struct Layout: Codable { var topBar, chatWidth, queueWidth, menuWidth, trafficLightLeading, filmstrip: CGFloat }
    struct Spring: Codable { var response: Double; var damping: Double; var reducedFade: Double }
    struct Motion: Codable {
        var snap, base, spatial: Spring
        var crossfade: Double
        var breathe: Double
    }

    var name: String
    var palettes: [String: Palette]
    var accents: [Accent]
    var defaultAccent: String
    var typography: Typography
    var spacing: Spacing
    var radii: Radii
    var shadows: Shadows
    var layout: Layout
    var motion: Motion

    static func load() -> ThemeFile {
        let decoder = JSONDecoder()
        if let override = try? Data(contentsOf: AppPaths.root.appendingPathComponent("theme.json")),
           let theme = try? decoder.decode(ThemeFile.self, from: override) {
            return theme
        }
        guard let url = Resources.url("theme", "json"),
              let data = try? Data(contentsOf: url),
              let theme = try? decoder.decode(ThemeFile.self, from: data) else {
            fatalError("theme.json is missing or invalid")
        }
        return theme
    }
}

// MARK: - Resolved theme

/// The theme resolved for one colour scheme and accent, handed to views through the environment.
struct Theme {
    struct Colors {
        var window, canvas, surface, surfaceRaised, scrim, hairline: Color
        var textPrimary, textSecondary, textTertiary: Color
        var controlFill, controlFillHover, controlFillPressed, selection, onAccent: Color
        var danger, success, warning: Color
        var checkerLight, checkerDark, shadow: Color
        var knob, ink, accent: Color
    }

    let file: ThemeFile
    let isDark: Bool
    let colors: Colors

    var spacing: ThemeFile.Spacing { file.spacing }
    var radii: ThemeFile.Radii { file.radii }
    var layout: ThemeFile.Layout { file.layout }
    var shadows: ThemeFile.Shadows { file.shadows }
    var motion: ThemeFile.Motion { file.motion }

    init(file: ThemeFile, dark: Bool, accentID: String = "orange") {
        self.file = file
        self.isDark = dark
        let p = file.palettes[dark ? "dark" : "light"] ?? file.palettes.values.first!
        let accent = file.accents.first { $0.id == accentID } ?? file.accents.first { $0.id == file.defaultAccent } ?? file.accents[0]
        colors = Colors(
            window: Color(hex: p.window), canvas: Color(hex: p.canvas), surface: Color(hex: p.surface),
            surfaceRaised: Color(hex: p.surfaceRaised), scrim: Color(hex: p.scrim), hairline: Color(hex: p.hairline),
            textPrimary: Color(hex: p.textPrimary), textSecondary: Color(hex: p.textSecondary),
            textTertiary: Color(hex: p.textTertiary), controlFill: Color(hex: p.controlFill),
            controlFillHover: Color(hex: p.controlFillHover), controlFillPressed: Color(hex: p.controlFillPressed),
            selection: Color(hex: p.selection), onAccent: Color(hex: p.onAccent), danger: Color(hex: p.danger),
            success: Color(hex: p.success), warning: Color(hex: p.warning), checkerLight: Color(hex: p.checkerLight),
            checkerDark: Color(hex: p.checkerDark), shadow: Color(hex: p.shadow),
            knob: Color(hex: p.knob ?? p.onAccent), ink: Color(hex: p.ink ?? p.shadow),
            accent: Color(hex: dark ? accent.dark : accent.light)
        )
    }

    // MARK: Typography

    enum TextStyle { case title, headline, body, label, caption, mono }

    func font(_ style: TextStyle) -> Font {
        let t = file.typography
        let token: ThemeFile.FontToken
        switch style {
        case .title: token = t.title
        case .headline: token = t.headline
        case .body: token = t.body
        case .label: token = t.label
        case .caption: token = t.caption
        case .mono: token = t.mono
        }
        let design: Font.Design = style == .mono ? .monospaced : Theme.design(t.design)
        return .system(size: token.size, weight: Theme.weight(token.weight), design: design)
            .monospacedDigit()
    }

    private static func weight(_ name: String) -> Font.Weight {
        switch name {
        case "light": .light
        case "medium": .medium
        case "semibold": .semibold
        case "bold": .bold
        default: .regular
        }
    }

    private static func design(_ name: String) -> Font.Design {
        switch name {
        case "rounded": .rounded
        case "serif": .serif
        case "monospaced": .monospaced
        default: .default
        }
    }
}

// MARK: - Environment

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme(file: ThemeFile.load(), dark: true)
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

// MARK: - Hex colours

extension Color {
    /// Parses `#RRGGBB` or `#RRGGBBAA`.
    init(hex: String) {
        let (r, g, b, a) = Color.components(hex: hex)
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    static func components(hex: String) -> (Double, Double, Double, Double) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        if s.count == 8 {
            return (Double((v >> 24) & 0xFF) / 255, Double((v >> 16) & 0xFF) / 255,
                    Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
        }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255, 1)
    }
}
