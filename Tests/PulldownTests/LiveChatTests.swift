import Foundation
import Testing
@testable import PulldownCore

/// The milestone 3 check: typical requests, real Claude Code, real plan. It uses the person's own
/// Claude plan, so it only runs when asked: PULLDOWN_LIVE=1 swift test --filter LiveChatTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PULLDOWN_LIVE"] != nil)) struct LiveChatTests {
    struct Request: Sendable { var text: String; var good: @Sendable ([CheckedPlan], String) -> Bool }

    static func last(_ p: [CheckedPlan]) -> CheckedPlan? { p.last }
    static func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.6 } ?? false }

    static let requests: [Request] = [
        .init(text: "Cut the last 10 seconds") { p, _ in near(last(p)?.duration, 102) },
        .init(text: "Schneide die ersten 5 Sekunden weg") { p, _ in near(last(p)?.duration, 107) && near(last(p)?.kept.first?.start, 5) },
        .init(text: "make it smaller") { p, _ in last(p)?.codec == .hevc && last(p)?.keepsVideo == true },
        .init(text: "Mach das Video kleiner als 25 MB für Discord") { p, _ in (last(p)?.limitBytes).map { $0 <= 25_000_000 } ?? false },
        .init(text: "nur den Ton als MP3 bitte") { p, _ in last(p)?.container == .mp3 },
        .init(text: "remove the sound") { p, _ in last(p)?.keepsAudio == false && last(p)?.keepsVideo == true },
        .init(text: "turn the part from 0:30 to 0:35 into a gif") { p, _ in last(p)?.isGIF == true && near(last(p)?.duration, 5) },
        .init(text: "Schneide den Teil zwischen 20 und 40 Sekunden raus") { p, _ in near(last(p)?.duration, 92) },
        .init(text: "make it twice as fast") { p, _ in near(last(p)?.duration, 56) },
        .init(text: "dreh das Video um 90 Grad nach rechts") { p, _ in last(p)?.picture == [.rotate(90)] },
        .init(text: "scale it to 720p") { p, _ in last(p)?.height == 720 },
        .init(text: "convert to mkv without losing quality") { p, _ in last(p)?.container == .mkv && last(p)?.isCopy == true },
        .init(text: "Mach es hochkant für TikTok") { p, t in last(p).map { $0.height > $0.width } ?? t.contains("[[") },
        .init(text: "fade in for 1 second and fade out for 2 seconds") { p, _ in last(p)?.fadeIn == 1 && last(p)?.fadeOut == 2 },
        .init(text: "häng outro.mov hinten dran") { p, _ in last(p)?.joined.count == 1 },
        .init(text: "halb so laut") { p, _ in last(p)?.volume == 0.5 },
        .init(text: "remove the first scene") { p, _ in near(last(p)?.duration, 112 - 18.4) },
        .init(text: "cut when the dog appears") { p, t in p.isEmpty && !t.isEmpty },
        .init(text: "mach es besser") { p, t in p.isEmpty && t.contains("[[") },
        .init(text: "add background music from Spotify") { p, t in p.isEmpty && !t.isEmpty },
    ]

    static let details = """
    [Open files]
    file_1: "holiday.mp4" (current), 112 s, MP4, H.264 1920 × 1080, 30 fps, sound AAC stereo, 50 MB. Shot changes at: 18.4, 47.2, 80.9
    file_2: "outro.mov", 5 s, MOV, H.264 1920 × 1080, 30 fps, no sound, 4 MB
    Playhead: 12.0. Selection: none.
    """

    @Test(.timeLimit(.minutes(3))) func typicalRequests() async throws {
        let claude = ClaudeCode(executable: try #require(ClaudeCode.locate()), helper: Helper.url)
        var outro = PlanTests.media
        outro.url = URL(fileURLWithPath: "/tmp/a/outro.mov"); outro.duration = 5; outro.audio = []
        let files = ["file_1": PlanTests.media, "file_2": outro]
        final class Plans: @unchecked Sendable {
            private let lock = NSLock(); private var all: [String: [CheckedPlan]] = [:]
            func add(_ t: String, _ p: CheckedPlan) { lock.withLock { all[t, default: []].append(p) } }
            func get(_ t: String) -> [CheckedPlan] { lock.withLock { all[t] ?? [] } }
        }
        let plans = Plans()
        let listener = try EditTool.Listener { p in
            do { plans.add(p.token, try PlanCheck.check(EditPlan.decode(p.plan), files: files)); return .init(accepted: true, message: "The plan is shown.") }
            catch { return .init(accepted: false, message: error.localizedDescription) }
        }
        try await withThrowingTaskGroup(of: String.self) { group in
            var queue = Self.requests[...]
            func next() {
                guard let r = queue.popFirst() else { return }
                group.addTask {
                    let token = UUID().uuidString, c = Collector(), start = Date.now
                    try await claude.send(Self.details + "\n\n[Message]\n" + r.text, model: "sonnet", effort: "medium", session: nil, socket: listener.path,
                                          token: token, capabilities: .init()) { c.add($0) }
                    let p = plans.get(token), good = r.good(p, c.text)
                    #expect(good, "\(r.text) → \(p.last?.plan.steps ?? []) \(c.text) \(String(describing: c.failure))")
                    return "\(good ? "OK  " : "BAD ") \(String(format: "%4.1f s", Date.now.timeIntervalSince(start)))  \(r.text) → \(p.last.map { "\($0.plan.steps.map { $0.words(duration: 112) }) \($0.container.rawValue)" } ?? "no plan") | \(c.text.replacingOccurrences(of: "\n", with: " / "))"
                }
            }
            for _ in 0..<5 { next() }
            while let line = try await group.next() { print("LIVE " + line); next() }
        }
    }
}
