import Foundation
import Observation
import PulldownCore

/// Finds bundled resources both in the packaged .app (Contents/Resources) and under `swift run`.
enum Resources {
    static func url(_ name: String, _ ext: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) { return url }
        let exe = Bundle.main.executableURL?.deletingLastPathComponent()
        for dir in [exe, Bundle.main.resourceURL].compactMap({ $0 }) {
            let candidate = dir.appendingPathComponent("Pulldown_Pulldown.bundle").appendingPathComponent("\(name).\(ext)")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return Bundle.module.url(forResource: name, withExtension: ext)
    }
}

/// Normal asks before every run. Auto runs a plan as soon as it passed the checks.
enum PlanMode: String, Codable, CaseIterable {
    case normal, auto
    var title: String { self == .normal ? "Normal" : "Auto" }
    var detail: String { self == .normal ? "Shows each edit and waits for Run" : "Runs each edit at once, as a new file" }
}

struct StoredSettings: Codable, Equatable {
    var planMode = PlanMode.normal
    var model = "sonnet"
    var effort = "medium"
    var customFFmpeg: String?
    var options = PresetOptions()
    var welcomed = false

    init() {}
    /// A missing or unknown value falls back to its default, so older files keep working.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        planMode = get(.planMode, .normal)
        model = get(.model, "sonnet")
        effort = get(.effort, "medium")
        customFFmpeg = get(.customFFmpeg, nil)
        options = get(.options, PresetOptions())
        welcomed = get(.welcomed, false)
    }
}

@MainActor @Observable
final class AppSettings {
    var stored: StoredSettings { didSet { if stored != oldValue { save() } } }

    init() {
        stored = (try? JSONDecoder().decode(StoredSettings.self, from: Data(contentsOf: AppPaths.settings))) ?? StoredSettings()
    }

    private func save() { try? JSONEncoder().encode(stored).write(to: AppPaths.settings, options: .atomic) }
}
