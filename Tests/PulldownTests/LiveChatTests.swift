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

    static let imageRequests: [Request] = [
        .init(text: "make it a png") { p, _ in last(p)?.container == .png && last(p)?.picture.isEmpty == true },
        .init(text: "Mach das Bild höchstens 2000 Pixel breit") { p, _ in last(p)?.width == 2000 && last(p)?.height == 1500 },
        .init(text: "crop it to a square") { p, _ in last(p)?.width == 3024 && last(p)?.height == 3024 },
        .init(text: "dreh es nach links") { p, _ in last(p)?.picture == [.rotate(270)] },
        .init(text: "remove the location") { p, _ in last(p)?.stripsMetadata == true },
        .init(text: "smaller than 500 KB please") { p, _ in last(p)?.limitBytes == 500_000 },
        .init(text: "put all images into one PDF, A4") { p, _ in last(p)?.still?.page == .a4 && last(p)?.joined.count == 1 },
        .init(text: "Mach aus beiden Bildern ein Video, jedes 5 Sekunden") { p, _ in last(p)?.duration == 10 && last(p)?.joined.count == 1 },
        .init(text: "webp, at most 1000 pixels wide") { p, _ in last(p)?.container == .webp && last(p)?.width == 1000 },
        .init(text: "remove the person in the background") { p, t in p.isEmpty && !t.isEmpty },
    ]
    static let mixedRequests: [Request] = [
        .init(text: "save the picture at 12 seconds as a png") { p, _ in last(p)?.frames == .one && last(p)?.container == .png },
        .init(text: "speichere jede Sekunde ein Bild") { p, _ in last(p)?.frames == .all && last(p)?.fps == 1 },
        .init(text: "convert to webm") { p, _ in last(p)?.container == .webm },
        .init(text: "nur den Ton, verlustfrei als FLAC") { p, _ in last(p)?.container == .flac },
    ]

    static func has(_ p: [CheckedPlan], _ any: String...) -> Bool {
        last(p)?.plan.steps.contains { if case let .effect(e) = $0 { any.contains(e.name) } else { false } } == true
    }
    static let effectRequests: [Request] = [
        .init(text: "color shift it") { p, _ in has(p, "hue", "huesaturation", "colour_fringe") },
        .init(text: "verschieb die Farben ins Blaue") { p, _ in has(p, "hue", "colorbalance", "colortemperature", "colorize", "huesaturation") },
        .init(text: "make it look like an old film") { p, _ in has(p, "grain", "curves", "sepia") && has(p, "vignette", "curves", "monochrome") },
        .init(text: "brighter and more contrast") { p, _ in has(p, "adjust", "curves", "exposure") },
        .init(text: "black and white, but only from 0:10 to 0:20") { p, _ in
            last(p)?.picture.contains { if case let .effect(c) = $0 { c.windows == [TimeSpan(10, 20)] } else { false } } == true },
        .init(text: "spiel es rückwärts ab, nur die ersten 10 Sekunden") { p, _ in last(p)?.reversed == true && last(p)?.duration == 10 },
        .init(text: "smooth slow motion, half speed") { p, _ in last(p)?.speed == 0.5 && last(p)?.smoothFPS != nil },
        .init(text: "make my voice deeper and remove the background noise") { p, _ in has(p, "pitch") && has(p, "denoise_sound") && last(p)?.copiesVideo == true },
        .init(text: "blur everything, really strongly") { p, _ in has(p, "blur") },
        .init(text: "make it look like a cyberpunk night") { p, _ in last(p)?.hasPictureEffects == true },
        .init(text: "write my name into the video") { p, t in p.isEmpty && !t.isEmpty },
    ]
    static let imageEffectRequests: [Request] = [
        .init(text: "shift the colors by 90 degrees") { p, _ in has(p, "hue", "huesaturation") },
        .init(text: "mach den grünen Hintergrund durchsichtig") { p, _ in has(p, "colorkey") && last(p)?.container.holdsTransparency == true },
        .init(text: "warmer, a bit sharper, and as webp") { p, _ in has(p, "colortemperature", "colorbalance") && has(p, "sharpen", "clarity") && last(p)?.container == .webp },
        .init(text: "make it a pixel art thing") { p, _ in has(p, "pixelize") },
    ]
    @Test(.timeLimit(.minutes(2))) func effects() async throws { try await ask(Self.effectRequests, about: Self.details, Self.videos) }
    @Test(.timeLimit(.minutes(2))) func imageEffects() async throws {
        try await ask(Self.imageEffectRequests, about: Self.imageDetails, ["file_1": Self.image("IMG_2041.jpg", .jpeg, 4032, 3024, 3_100_000), "file_2": Self.image("logo.png", .png, 800, 600, 90_000)])
    }

    static let imageDetails = """
    [Open files]
    file_1: "IMG_2041.jpg" (current), JPEG image, 4032 × 3024, contains its location, 3.1 MB.
    file_2: "logo.png", PNG image, 800 × 600, has see-through areas, 90 KB.
    """

    static func image(_ name: String, _ c: Container, _ w: Int, _ h: Int, _ size: Int64) -> MediaInfo {
        MediaInfo(url: URL(fileURLWithPath: "/tmp/a/" + name), formats: [], duration: 0, size: size, video: nil, audio: [], textSubtitles: [],
                  image: .init(format: c, formatName: c.title, width: w, height: h, hasTransparency: c == .png, isLossless: c == .png))
    }

    @Test(.timeLimit(.minutes(2))) func imageRequests() async throws {
        try await ask(Self.imageRequests, about: Self.imageDetails, ["file_1": Self.image("IMG_2041.jpg", .jpeg, 4032, 3024, 3_100_000), "file_2": Self.image("logo.png", .png, 800, 600, 90_000)])
    }

    @Test(.timeLimit(.minutes(2))) func newVideoRequests() async throws { try await ask(Self.mixedRequests, about: Self.details, Self.videos) }

    @Test(.timeLimit(.minutes(3))) func typicalRequests() async throws { try await ask(Self.requests, about: Self.details, Self.videos) }

    static var videos: [String: MediaInfo] {
        var outro = PlanTests.media
        outro.url = URL(fileURLWithPath: "/tmp/a/outro.mov"); outro.duration = 5; outro.audio = []
        return ["file_1": PlanTests.media, "file_2": outro]
    }

    func ask(_ requests: [Request], about details: String, _ files: [String: MediaInfo]) async throws {
        let claude = ClaudeCode(executable: try #require(ClaudeCode.locate()), helper: Helper.url)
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
            var queue = requests[...]
            func next() {
                guard let r = queue.popFirst() else { return }
                group.addTask {
                    let token = UUID().uuidString, c = Collector(), start = Date.now
                    try await claude.send(details + "\n\n[Message]\n" + r.text, model: "sonnet", effort: "medium", session: nil, socket: listener.path,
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
