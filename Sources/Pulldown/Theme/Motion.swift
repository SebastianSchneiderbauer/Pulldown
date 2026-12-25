import AppKit
import SwiftUI

/// The three springs used across the whole app, read from the theme.
///
/// - `snap`: buttons, presses, toggles, small highlights (firm, no overshoot)
/// - `base`: panels, cards, menus, overlays, list moves
/// - `spatial`: camera moves, view transitions, large layout shifts (soft, slight overshoot)
///
/// With "reduce motion" on, every token becomes a short opacity-friendly ease instead.
enum MotionToken { case snap, base, spatial }

enum Motion {
    nonisolated(unsafe) static var file: ThemeFile.Motion = ThemeFile.load().motion
    @Observable fileprivate final class Preferences {
        var reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    private static let preferences = Preferences()
    #if DEBUG
    /// Lets a development build show reduced motion without changing the whole Mac: `-ReduceMotion YES`.
    static var reduce: Bool { preferences.reduced || UserDefaults.standard.bool(forKey: "ReduceMotion") }
    #else
    static var reduce: Bool { preferences.reduced }
    #endif

    static func spring(_ token: MotionToken) -> ThemeFile.Spring {
        switch token {
        case .snap: file.snap
        case .base: file.base
        case .spatial: file.spatial
        }
    }

    static func animation(_ token: MotionToken) -> Animation {
        let s = spring(token)
        if reduce { return .easeOut(duration: s.reducedFade) }
        return .spring(response: s.response, dampingFraction: s.damping)
    }

    static var snap: Animation { animation(.snap) }
    static var base: Animation { animation(.base) }
    static var spatial: Animation { animation(.spatial) }
    static var crossfade: Animation { reduce ? base : .easeInOut(duration: file.crossfade) }
    static var breathe: Animation { .easeInOut(duration: file.breathe / 2).repeatForever(autoreverses: true) }

    /// Presence: enters from where it belongs (slightly smaller, offset towards its origin)
    /// and leaves back the same way. Becomes a plain fade with reduced motion.
    static func presence(from edge: Edge? = nil, anchor: UnitPoint = .center, distance: CGFloat = 8) -> AnyTransition {
        if reduce { return .opacity }
        var t = AnyTransition.opacity.combined(with: .scale(scale: 0.96, anchor: anchor))
        if let edge {
            let d = distance
            let offset: CGSize = switch edge {
            case .top: CGSize(width: 0, height: -d)
            case .bottom: CGSize(width: 0, height: d)
            case .leading: CGSize(width: -d, height: 0)
            case .trailing: CGSize(width: d, height: 0)
            }
            t = t.combined(with: .offset(offset))
        }
        return t
    }

    /// Re-reads the system setting; called when accessibility options change.
    static func refresh() {
        preferences.reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// `withAnimation` with one of the three tokens.
@MainActor
func animate<R>(_ token: MotionToken, _ body: () throws -> R) rethrows -> R {
    try withAnimation(Motion.animation(token), body)
}
