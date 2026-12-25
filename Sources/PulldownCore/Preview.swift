import CryptoKit
import Foundation
import ImageIO

/// AVKit can't play every file ffmpeg reads. For those, a small preview copy is made.
extension Toolchain {
    static let playableVideo: Set<String> = ["h264", "hevc", "prores", "mjpeg"]
    static let playableAudio: Set<String> = ["aac", "mp3", "alac", "ac3", "eac3", "pcm_s16le", "pcm_s24le", "pcm_f32le"]

    public static func playsDirectly(_ m: MediaInfo) -> Bool {
        let container = ["mp4", "mov", "mp3", "wav", "aiff"].contains { m.formats.contains($0) }
        let video = m.video.map { playableVideo.contains($0.codec) && !["yuv444p", "yuv422p"].contains($0.pixelFormat) } ?? true
        return container && video && m.audio.allSatisfy { playableAudio.contains($0.codec) }
    }

    /// Returns a file AVKit can play: the original, or a cached preview copy.
    public func playable(_ m: MediaInfo, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        if Toolchain.playsDirectly(m) { return m.url }
        let modified = (try? m.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = SHA256.hash(data: Data("\(m.url.path)|\(m.size)|\(modified)".utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let ready = AppPaths.previews.appendingPathComponent(key + ".mov")
        if FileManager.default.fileExists(atPath: ready.path) { return ready }
        Toolchain.trimPreviews()

        let partial = AppPaths.previews.appendingPathComponent(key + "-\(UUID().uuidString.prefix(6)).part")
        defer { try? FileManager.default.removeItem(at: partial) }
        var args = Arguments.base + Arguments.safe + ["-i", "file:" + m.url.path]
        if let v = m.video {
            args += ["-map", "0:\(v.index)"]
            if Toolchain.playableVideo.contains(v.codec), v.codec != "mjpeg", ["yuv420p", "yuvj420p", "yuv420p10le"].contains(v.pixelFormat) {
                args += ["-c:v", "copy"]
                if v.codec == "hevc" { args += ["-tag:v", "hvc1"] }
            } else {
                let h = min(720, v.height / 2 * 2), w = max(2, h * v.width / v.height / 2 * 2)
                args += ["-vf", "scale=\(w):\(h),setsar=1,format=yuv420p", "-c:v", "h264_videotoolbox", "-b:v", "4M", "-allow_sw", "1", "-g", "30"]
            }
        }
        if let a = m.audio.first {
            args += ["-map", "0:\(a.index)"] + (Toolchain.playableAudio.contains(a.codec) ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "160k", "-ac", "2"])
        }
        args += ["-movflags", "+faststart", "-progress", "pipe:1", "-nostats", "-f", "mov", "file:" + partial.path]
        let length = m.duration
        let r = try await ChildProcess().run(ffmpeg, args) { line in
            if let t = Progress.time(line) { progress((t / length).clamped(0, 1)) }
        }
        try Task.checkCancellation()
        guard r.status == 0 else { throw ProbeError("A preview of \(m.name) couldn’t be made. Presets still work.") }
        try FileManager.default.moveItem(at: partial, to: ready)
        return ready
    }

    /// One picture of a video as it will look, at the time closest to `time` that the edit changes.
    public func look(_ p: CheckedPlan, near time: Double, height limit: Int) async -> CGImage? {
        guard p.hasPictureEffects, p.input.video != nil, let first = p.kept.first else { return nil }
        var spans = p.kept
        let parts = p.picture.compactMap { op -> TimeSpan? in
            guard case let .effect(c) = op, c.windows != nil else { return nil }
            return TimeSpan(c.effect.start ?? 0, c.effect.end ?? p.input.duration)
        }
        let everywhere = p.picture.contains { if case let .effect(c) = $0 { c.windows == nil } else { false } }
        if !everywhere { spans = spans.flatMap { k in parts.map { TimeSpan(max(k.start, $0.start), min(k.end, $0.end)) } }.filter { $0.length > 0 } }
        let t = spans.contains { $0.start <= time && time < $0.end } ? time : (spans.first ?? first).start + (spans.first ?? first).length / 2

        var one = p
        one.frames = .one
        one.isGIF = false
        one.container = .png
        one.kept = [TimeSpan(max(0, min(t, p.input.duration - 0.1)), p.input.duration)]
        one.joined = []; one.sounds = []
        one.keepsAudio = false; one.copiesVideo = false
        one.reversed = false; one.smoothFPS = nil
        one.speed = 1; one.fadeIn = 0; one.fadeOut = 0
        one.picture = p.picture.compactMap { op in
            guard case var .effect(c) = op, c.windows != nil else { return op }
            guard (c.effect.start ?? 0) <= t, t < (c.effect.end ?? .infinity) else { return nil }
            c.windows = nil
            return .effect(c)
        }
        let k = min(1, Double(limit) / Double(p.height))
        one.width = max(2, Int(Double(p.width) * k)); one.height = max(2, Int(Double(p.height) * k))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pulldown-look-\(UUID().uuidString.prefix(8)).png")
        defer { try? FileManager.default.removeItem(at: file) }
        guard let r = try? await ChildProcess().run(ffmpeg, Arguments.build(one, output: file)), r.status == 0, let data = try? Data(contentsOf: file),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    /// Keeps the newest previews and drops the rest, so the cache stays below about 4 GB.
    static func trimPreviews(limit: Int = 4_000_000_000) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentAccessDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: AppPaths.previews, includingPropertiesForKeys: Array(keys))) ?? []
        let sorted = files.compactMap { url in (try? url.resourceValues(forKeys: keys)).map { (url, $0.fileSize ?? 0, $0.contentAccessDate ?? .distantPast) } }
            .sorted { $0.2 > $1.2 }
        var total = 0
        for (url, size, _) in sorted {
            total += size
            if total > limit { try? FileManager.default.removeItem(at: url) }
        }
    }
}

enum Progress {
    /// Seconds from one line of `-progress` output.
    static func time(_ line: String) -> Double? {
        guard line.hasPrefix("out_time_us=") else { return nil }
        return Double(line.dropFirst("out_time_us=".count)).map { $0 / 1_000_000 }
    }
}
