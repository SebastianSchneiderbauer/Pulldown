import Foundation

/// Where Pulldown keeps its data: `~/Library/Application Support/Pulldown`.
/// `PULLDOWN_HOME` moves it, so tests never touch a real installation.
public enum AppPaths {
    public static let root: URL = {
        let url: URL
        if let home = ProcessInfo.processInfo.environment["PULLDOWN_HOME"] {
            url = URL(fileURLWithPath: home, isDirectory: true)
        } else {
            url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Pulldown", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    public static func dir(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public static var settings: URL { root.appendingPathComponent("settings.json") }
    public static var presets: URL { root.appendingPathComponent("presets.json") }
    /// Partial files of running jobs, so a crash can be cleaned up at the next start.
    public static var partials: URL { root.appendingPathComponent("partials.json") }
    /// The empty folder Claude Code runs in.
    public static var claude: URL { dir("Claude") }

    /// Preview copies. Safe to delete at any time.
    public static var previews: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pulldown/Previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

public enum Format {
    public static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    /// `1:42`, `1:02:03`, or `0:01.5` when there is a fraction worth showing.
    public static func time(_ seconds: Double, precise: Bool = false) -> String {
        let tenths = Int((max(0, seconds) * 10).rounded())
        let whole = tenths / 10, frac = tenths % 10
        let h = whole / 3600, m = whole / 60 % 60, s = whole % 60
        var text = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
        if precise || frac != 0 { text += ".\(frac)" }
        return text
    }

    public static func remaining(_ s: Double) -> String {
        if s < 5 { return "a few seconds left" }
        if s < 60 { return "\(Int((s / 5).rounded(.up)) * 5) s left" }
        return "\(Int((s / 60).rounded(.up))) min left"
    }

    public static func size(_ w: Int, _ h: Int) -> String { "\(w) × \(h)" }

    /// Up to `places` decimals, without trailing zeros and always with a point (for ffmpeg).
    public static func number(_ v: Double, places: Int = 3) -> String {
        var s = String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }
}

extension Comparable {
    public func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}
