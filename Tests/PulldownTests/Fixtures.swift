import Foundation
import Testing
@testable import PulldownCore

/// Small real files, made once per test run with the bundled ffmpeg.
enum Fixtures {
    static let tools: Toolchain = {
        guard let t = Toolchain.bundled() else { fatalError("Run scripts/build_ffmpeg.sh first") }
        return t
    }()

    static let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pulldown-tests-\(ProcessInfo.processInfo.processIdentifier)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// A private copy, so tests that write next to a file don't meet each other.
    static func make(_ name: String, _ args: [String]) async throws -> URL {
        let dir = folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        let r = try await ChildProcess().run(tools.ffmpeg, ["-hide_banner", "-nostdin", "-y", "-loglevel", "error"] + args + [url.path])
        try #require(r.status == 0, "\(r.errors)")
        return url
    }

    static let picture = ["-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30"]
    static let sound = ["-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000"]
    static let h264 = ["-c:v", "h264_videotoolbox", "-b:v", "2M", "-allow_sw", "1", "-pix_fmt", "yuv420p", "-g", "30"]

    static func video(_ name: String = "holiday.mp4", seconds: Int = 6) async throws -> URL {
        try await make(name, picture + sound + ["-t", "\(seconds)"] + h264 + ["-c:a", "aac"])
    }
    static func silent(_ name: String = "screen.mov") async throws -> URL { try await make(name, picture + ["-t", "4"] + h264) }
    static func webm() async throws -> URL {
        // No VP9 encoder in the bundled build, so MJPEG and FLAC in MKV stand in for "AVKit can't play this".
        try await make("odd.mkv", picture + sound + ["-t", "4", "-c:v", "mjpeg", "-pix_fmt", "yuvj420p", "-c:a", "flac"])
    }
    static func audio() async throws -> URL { try await make("song.m4a", sound + ["-t", "5", "-c:a", "aac"]) }

    static func run(_ steps: [Step], container: Container? = nil, on url: URL, others: [URL] = []) async throws -> (CheckedPlan, MediaInfo) {
        var files = ["file_1": try await tools.probe(url)]
        for (i, o) in others.enumerated() { files["file_\(i + 2)"] = try await tools.probe(o) }
        let checked = try PlanCheck.check(EditPlan(input: "file_1", steps: steps, container: container), files: files)
        let out = try await Runner.run(checked, tools: tools)
        return (checked, try await tools.probe(out))
    }

    static func leftovers(beside url: URL) -> [String] {
        let all = (try? FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
        return all.filter { $0.hasSuffix(".partial") }
    }
}
