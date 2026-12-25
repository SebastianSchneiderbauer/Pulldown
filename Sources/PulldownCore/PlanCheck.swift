import Foundation

public struct TimeSpan: Codable, Equatable, Hashable, Sendable {
    public var start, end: Double
    public init(_ start: Double, _ end: Double) { self.start = start; self.end = end }
    public var length: Double { end - start }
}

/// Picture operations in the order they run.
public enum PictureOp: Equatable, Sendable {
    case scale(Int, Int)
    case crop(x: Int, y: Int, width: Int, height: Int)
    case rotate(Int)
    case flip(vertical: Bool)
}

/// A plan that passed every check, with all values filled in. Only this can become ffmpeg arguments.
public struct CheckedPlan: Sendable {
    public var plan: EditPlan
    public var input: MediaInfo
    /// What stays of the original, in original time.
    public var kept: [TimeSpan]
    public var joined: [MediaInfo]
    public var picture: [PictureOp]
    public var speed: Double
    public var volume: Double
    public var fadeIn, fadeOut: Double
    public var keepsVideo, keepsAudio: Bool
    /// Copies the streams instead of re-encoding them.
    public var copiesVideo, copiesAudio: Bool
    public var container: Container
    public var codec: VideoCodec
    public var useX264: Bool
    public var width, height: Int
    public var fps: Double?
    public var videoBitRate: Double
    public var audioBitRate: Double
    public var limitBytes: Int64?
    public var isGIF: Bool
    public var duration: Double

    /// No re-encoding at all: done in seconds, and light enough to run beside an encode.
    public var isCopy: Bool { (copiesVideo || !keepsVideo) && (copiesAudio || !keepsAudio) }

    public var estimatedBytes: Int64? {
        if isGIF { return nil }
        if isCopy && keepsVideo && keepsAudio { return Int64(Double(input.size) * duration / input.duration) }
        var bits = 0.0
        if keepsVideo {
            if useX264 { return nil }
            bits += copiesVideo ? PlanCheck.sourceVideoRate(input) : videoBitRate
        }
        if keepsAudio { bits += audioBitRate }
        let bytes = Int64(bits * duration / 8)
        return limitBytes.map { min($0, bytes) } ?? bytes
    }

    /// Things worth saying before the run, because they would otherwise surprise.
    public var notes: [String] {
        var out: [String] = []
        if keepsAudio, input.audio.count > 1, !copiesAudio || !joined.isEmpty { out.append("Keeps the first sound track only") }
        if keepsVideo, copiesVideo, keepsAudio, !copiesAudio { out.append("Only the sound is re-encoded") }
        if keepsVideo, !copiesVideo, input.video?.isHDR == true, codec == .h264 || isGIF { out.append("HDR becomes standard colour") }
        return out
    }
}

public struct Capabilities: Sendable, Equatable {
    public var x264: Bool
    public init(x264: Bool = false) { self.x264 = x264 }
}

public enum PlanCheck {
    static let copyableVideo: [Container: Set<String>] = [
        .mp4: ["h264", "hevc", "mpeg4", "av1", "vp9"], .mov: ["h264", "hevc", "mpeg4", "prores", "mjpeg"],
    ]
    static let copyableAudio: [Container: Set<String>] = [
        .mp4: ["aac", "mp3", "ac3", "eac3", "alac"], .mov: ["aac", "mp3", "ac3", "eac3", "alac", "pcm_s16le", "pcm_s24le", "pcm_f32le"],
        .m4a: ["aac", "alac"], .mp3: ["mp3"], .wav: ["pcm_s16le", "pcm_s24le"],
    ]

    static func canCopyVideo(_ codec: String, into c: Container) -> Bool { c == .mkv || copyableVideo[c]?.contains(codec) == true }
    static func canCopyAudio(_ codec: String, into c: Container) -> Bool { c == .mkv || copyableAudio[c]?.contains(codec) == true }

    static func sourceVideoRate(_ m: MediaInfo) -> Double {
        if let r = m.video?.bitRate, r > 0 { return r }
        let total = Double(m.size) * 8 / m.duration
        return max(50_000, total - m.audio.reduce(0) { $0 + ($1.bitRate ?? 128_000) })
    }

    /// Bits per second that look right for a quality level at this size and frame rate.
    static func bitRate(_ quality: Quality, codec: VideoCodec, width: Int, height: Int, fps: Double) -> Double {
        let base: Double = switch quality { case .low: 4e6; case .medium: 8e6; case .high, .best: 14e6 }
        let area = pow(Double(width * height) / 2_073_600, 0.8), rate = pow(fps.clamped(10, 120) / 30, 0.6)
        return base * area * rate * (codec == .hevc ? 0.6 : 1)
    }

    /// Checks a plan against the real files and fills in every value.
    /// Files come in by ID, so a plan can never name a path.
    public static func check(_ plan: EditPlan, files: [String: MediaInfo], capabilities: Capabilities = .init()) throws -> CheckedPlan {
        guard let input = files[plan.input] else {
            throw PlanError("There is no file \"\(plan.input)\". Open files: \(files.keys.sorted().joined(separator: ", ")).")
        }
        guard !plan.steps.isEmpty || plan.container != nil else { throw PlanError("The plan has no steps.") }
        guard plan.steps.count <= 40 else { throw PlanError("The plan has too many steps.") }

        let total = input.duration
        var kept = [TimeSpan(0, total)]
        var trims = 0, exact = false, cuts = false
        var joined: [MediaInfo] = []
        var picture: [PictureOp] = []
        var speed = 1.0, volume = 1.0, fadeIn = 0.0, fadeOut = 0.0
        var removeAudio = false, extractAudio = false
        var encode: Step.Encode?
        var gif: (width: Int, fps: Double)?
        var w = input.video?.width ?? 0, h = input.video?.height ?? 0

        func finite(_ v: Double, _ what: String) throws { guard v.isFinite else { throw PlanError("\(what) isn’t a number.") } }
        func needPicture(_ op: String) throws {
            guard input.video != nil else { throw PlanError("\(input.name) has no picture, so \"\(op)\" isn’t possible.") }
        }
        func needSound(_ op: String) throws {
            guard input.hasAudio || joined.contains(where: \.hasAudio) else { throw PlanError("\(input.name) has no sound, so \"\(op)\" isn’t possible.") }
        }
        func even(_ v: Double) -> Int { max(2, Int((v / 2).rounded()) * 2) }
        func once(_ taken: Bool, _ op: String) throws { if taken { throw PlanError("\"\(op)\" may only appear once.") } }
        let tolerance = 0.1

        for step in plan.steps {
            switch step {
            case let .trim(start, end, mode):
                try once(trims > 0, "trim"); trims += 1; cuts = true
                guard start != nil || end != nil else { throw PlanError("\"trim\" needs a start or an end.") }
                let s = start ?? 0, e = end ?? total
                try finite(s, "The start"); try finite(e, "The end")
                guard s >= 0, s < total else { throw PlanError("The start, \(Format.number(s)) s, is outside the file. It is \(Format.number(total)) s long.") }
                guard e <= total + tolerance else { throw PlanError("The end, \(Format.number(e)) s, is after the end of the file. It is \(Format.number(total)) s long.") }
                guard min(e, total) - s >= 0.04 else { throw PlanError("The end has to be after the start.") }
                if mode == .exact { exact = true }
                kept = kept.compactMap { clip($0, to: TimeSpan(s, min(e, total))) }
            case let .removeRange(start, end):
                cuts = true; exact = true
                try finite(start, "The start"); try finite(end, "The end")
                guard start >= 0, start < total, end <= total + tolerance else {
                    throw PlanError("The range \(Format.number(start))–\(Format.number(end)) s doesn’t fit the file. It is \(Format.number(total)) s long.")
                }
                guard end - start >= 0.04 else { throw PlanError("The end of a removed range has to be after its start.") }
                kept = kept.flatMap { k in [clip(k, to: TimeSpan(0, start)), clip(k, to: TimeSpan(end, total))].compactMap { $0 } }
            case let .join(ids):
                try once(!joined.isEmpty, "join")
                guard !ids.isEmpty, ids.count <= 50 else { throw PlanError("\"join\" needs between 1 and 50 files.") }
                joined = try ids.map { id in
                    guard let f = files[id] else { throw PlanError("There is no file \"\(id)\". Open files: \(files.keys.sorted().joined(separator: ", ")).") }
                    guard (f.video != nil) == (input.video != nil) else { throw PlanError("\(f.name) and \(input.name) can’t be joined, because only one of them has a picture.") }
                    return f
                }
            case let .scale(width, height):
                try needPicture("scale")
                let nw: Int, nh: Int
                switch (width, height) {
                case let (a?, b?): nw = even(Double(a)); nh = even(Double(b))
                case let (a?, nil): nw = even(Double(a)); nh = even(Double(a) * Double(h) / Double(w))
                case let (nil, b?): nh = even(Double(b)); nw = even(Double(b) * Double(w) / Double(h))
                default: throw PlanError("\"scale\" needs a width or a height.")
                }
                guard (width ?? 16) >= 16, (height ?? 16) >= 16, nw <= 8192, nh <= 8192 else { throw PlanError("The size \(nw) × \(nh) isn’t possible. Each side can be 16 to 8192 pixels.") }
                (w, h) = (nw, nh)
                picture.append(.scale(w, h))
            case let .crop(x, y, cw, ch):
                try needPicture("crop")
                guard x >= 0, y >= 0, cw >= 16, ch >= 16, x + cw <= w, y + ch <= h else {
                    throw PlanError("The crop \(cw) × \(ch) at \(x), \(y) doesn’t fit in the picture, which is \(w) × \(h).")
                }
                (w, h) = (cw / 2 * 2, ch / 2 * 2)
                picture.append(.crop(x: x, y: y, width: w, height: h))
            case let .rotate(degrees, flip):
                try needPicture("rotate")
                guard [0, 90, 180, 270].contains(degrees) else { throw PlanError("\"rotate\" takes 90, 180 or 270 degrees.") }
                guard flip == nil || flip == "horizontal" || flip == "vertical" else { throw PlanError("\"flip\" is horizontal or vertical.") }
                guard degrees != 0 || flip != nil else { throw PlanError("\"rotate\" needs degrees or a flip.") }
                if degrees != 0 { picture.append(.rotate(degrees)) }
                if degrees % 180 == 90 { swap(&w, &h) }
                if let flip { picture.append(.flip(vertical: flip == "vertical")) }
            case let .speed(f):
                try once(speed != 1, "speed"); try finite(f, "The speed")
                guard f >= 0.1, f <= 16 else { throw PlanError("The speed can be 0.1 to 16 times.") }
                speed = f
            case let .volume(f):
                try needSound("volume"); try once(volume != 1, "volume"); try finite(f, "The volume")
                guard f >= 0, f <= 8 else { throw PlanError("The volume can be 0 to 8 times.") }
                volume = f
            case .removeAudio:
                try needSound("remove_audio")
                guard input.video != nil else { throw PlanError("\(input.name) is only sound, so nothing would be left.") }
                removeAudio = true
            case .extractAudio:
                try needSound("extract_audio"); extractAudio = true
            case let .fade(i, o):
                try once(fadeIn > 0 || fadeOut > 0, "fade")
                fadeIn = i ?? 0; fadeOut = o ?? 0
                try finite(fadeIn, "The fade"); try finite(fadeOut, "The fade")
                guard fadeIn >= 0, fadeOut >= 0, fadeIn + fadeOut > 0 else { throw PlanError("\"fade\" needs a length in seconds for in, out or both.") }
            case let .encode(e):
                try once(encode != nil, "encode")
                if e.codec != nil || e.fps != nil { try needPicture("encode") }
                if let fps = e.fps { guard fps.isFinite, fps >= 1, fps <= 120 else { throw PlanError("The frame rate can be 1 to 120.") } }
                if let r = e.sizeRatio { guard r.isFinite, r >= 0.05, r <= 1 else { throw PlanError("\"size_ratio\" can be 0.05 to 1.") } }
                if let mb = e.targetMB { guard mb.isFinite, mb >= 0.1, mb <= 1_000_000 else { throw PlanError("The size limit has to be at least 0.1 MB.") } }
                if e.quality == .best, !capabilities.x264 { throw PlanError("\"best\" quality needs an ffmpeg with x264, which isn’t set up. Use low, medium or high.") }
                encode = e
            case let .gif(width, fps):
                try once(gif != nil, "gif"); try needPicture("gif")
                let gw = width ?? min(480, w), gf = fps ?? 12
                guard gw >= 16, gw <= 1920, gf.isFinite, gf >= 1, gf <= 50 else { throw PlanError("A GIF can be 16 to 1920 pixels wide with 1 to 50 frames per second.") }
                gif = (gw, gf)
            }
        }

        guard !kept.isEmpty else { throw PlanError("Nothing would be left of \(input.name).") }
        guard !(removeAudio && extractAudio) else { throw PlanError("The plan both removes the sound and keeps only the sound.") }
        guard gif == nil || !extractAudio else { throw PlanError("A GIF has no sound to extract.") }

        // Kept on exactly the timeline the person sees, then joined files, then speed.
        let duration = (kept.reduce(0) { $0 + $1.length } + joined.reduce(0) { $0 + $1.duration }) / speed
        guard fadeIn + fadeOut <= duration + 0.01 else { throw PlanError("The fades are longer than the result, which is \(Format.number(duration)) s.") }

        let keepsVideo = input.video != nil && !extractAudio
        let keepsAudio = (input.hasAudio || joined.contains { $0.hasAudio }) && !removeAudio && gif == nil

        // Container
        let container: Container
        if gif != nil {
            guard plan.container == nil || plan.container == .gif else { throw PlanError("A GIF can’t go into \(plan.container!.title).") }
            container = .gif
        } else if keepsVideo {
            let natural: Container = [.mp4, .mov, .mkv].contains(input.container) ? input.container! : .mp4
            container = plan.container ?? natural
            guard !container.isAudio else { throw PlanError("\(container.title) only holds sound. Add \"extract_audio\" to drop the picture.") }
            guard container != .gif else { throw PlanError("Use the \"gif\" operation to make a GIF.") }
        } else {
            container = plan.container ?? (input.container?.isAudio == true ? input.container! : .m4a)
            guard container.isAudio else { throw PlanError("Sound alone goes into M4A, MP3 or WAV, not \(container.title).") }
        }

        // Copy or encode
        let retimed = speed != 1 || !joined.isEmpty || kept.count > 1 || (cuts && exact)
        let copiesVideo = keepsVideo && gif == nil && picture.isEmpty && !retimed && fadeIn == 0 && fadeOut == 0 && encode == nil
        if copiesVideo, let v = input.video, !canCopyVideo(v.codec, into: container) {
            throw PlanError("\(MediaInfo.codecName(v.codec)) video can’t go into \(container.title) without re-encoding. Add \"encode\", or use MKV.")
        }
        let copiesAudio = keepsAudio && !retimed && volume == 1 && fadeIn == 0 && fadeOut == 0
            && input.audio.allSatisfy { canCopyAudio($0.codec, into: container) }
            && !(container.isAudio && input.audio.count > 1) && encode?.targetMB == nil
            && !(encode?.sizeRatio != nil && !keepsVideo)

        // Bit rates
        let codec = encode?.codec ?? .h264
        var quality = encode?.quality ?? .medium
        let useX264 = quality == .best && codec == .h264 && encode?.targetMB == nil && encode?.sizeRatio == nil
        if quality == .best && !useX264 { quality = .high }
        let fps = encode?.fps ?? gif?.fps ?? (joined.isEmpty ? nil : input.video?.fps)
        if let gif { h = even(Double(gif.width) * Double(h) / Double(w)); w = even(Double(gif.width)) }
        if keepsVideo, !copiesVideo, w % 2 != 0 || h % 2 != 0 { (w, h) = (max(2, w / 2 * 2), max(2, h / 2 * 2)) }

        let stereo = (input.audio.first?.channels ?? 2) > 1
        var audioRate = container == .wav ? 1_411_200.0 : container == .mp3 ? 256_000 : stereo ? 192_000 : 96_000
        if copiesAudio { audioRate = input.audio.reduce(0) { $0 + ($1.bitRate ?? 128_000) } }

        if let ratio = encode?.sizeRatio, !keepsVideo {
            guard container != .wav else { throw PlanError("WAV isn’t compressed, so it can’t be made smaller. Use M4A or MP3.") }
            let source = input.audio.first?.bitRate ?? Double(input.size) * 8 / input.duration
            audioRate = min(audioRate, max(24_000, source * ratio))
        }

        var videoRate = 0.0
        var limit: Int64?
        if keepsVideo, !copiesVideo, gif == nil, let v = input.video {
            let effectiveFPS = min(fps ?? v.fps, 120)
            let source = sourceVideoRate(input)
            videoRate = bitRate(quality, codec: codec, width: w, height: h, fps: effectiveFPS)
            // Never spend more than the original holds. H.264 needs more bits than the newer codecs for the same picture.
            if joined.isEmpty {
                let old = ["h264", "mpeg4", "mpeg2video", "prores", "mjpeg", "gif", "h263", "wmv3", "msmpeg4v3"].contains(v.codec)
                let need: Double = codec == .hevc ? (old ? 0.7 : 1) : (old ? 1.05 : 1.6)
                videoRate = min(videoRate, max(150_000, source * need))
            }
            if let ratio = encode?.sizeRatio {
                videoRate = max(60_000, Double(input.size) * 8 / input.duration * ratio - (keepsAudio ? audioRate : 0))
            }
        }
        if let mb = encode?.targetMB {
            limit = Int64(mb * 1_000_000)
            // A little below the limit, so container overhead fits too.
            let budget = mb * 8_000_000 * 0.96 / duration
            if keepsVideo {
                if keepsAudio { audioRate = min(audioRate, max(32_000, min(128_000, budget * 0.2))) }
                let rate = budget - (keepsAudio ? audioRate : 0)
                guard rate >= 60_000 else {
                    let least = ((60_000 + (keepsAudio ? 32_000 : 0)) / 0.96 * duration / 8_000_000 * 1.3 * 10).rounded(.up) / 10
                    throw PlanError("\(Format.number(mb)) MB is too small for \(Format.time(duration)) of video. At least \(Format.number(least)) MB is needed.")
                }
                videoRate = min(rate, max(videoRate, bitRate(.high, codec: codec, width: w, height: h, fps: input.video?.fps ?? 30)))
                // Too few bits for this many pixels looks worse than a smaller picture, unless a size was asked for.
                if !picture.contains(where: { if case .scale = $0 { true } else { false } }) {
                    let floor = bitRate(.low, codec: codec, width: w, height: h, fps: fps ?? input.video?.fps ?? 30) * 0.3
                    if videoRate < floor {
                        let shrink = max(pow(videoRate / floor, 1 / 1.6), 240 / Double(min(w, h)))
                        if shrink < 1 {
                            (w, h) = (even(Double(w) * shrink), even(Double(h) * shrink))
                            picture.append(.scale(w, h))
                        }
                    }
                }
            } else {
                guard container != .wav else { throw PlanError("WAV isn’t compressed, so it can’t be fitted to a size. Use M4A or MP3.") }
                guard budget >= 32_000 else { throw PlanError("\(Format.number(mb)) MB is too small for \(Format.time(duration)) of sound.") }
                audioRate = min(audioRate, budget)
            }
        }

        return CheckedPlan(plan: plan, input: input, kept: kept, joined: joined, picture: picture, speed: speed, volume: volume,
                           fadeIn: fadeIn, fadeOut: fadeOut, keepsVideo: keepsVideo, keepsAudio: keepsAudio,
                           copiesVideo: copiesVideo, copiesAudio: copiesAudio, container: container, codec: codec, useX264: useX264,
                           width: w, height: h, fps: fps, videoBitRate: videoRate, audioBitRate: audioRate, limitBytes: limit,
                           isGIF: gif != nil, duration: duration)
    }

    private static func clip(_ a: TimeSpan, to b: TimeSpan) -> TimeSpan? {
        let s = max(a.start, b.start), e = min(a.end, b.end)
        return e - s >= 0.01 ? TimeSpan(s, e) : nil
    }
}
