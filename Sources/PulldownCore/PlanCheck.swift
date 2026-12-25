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
    case effect(CheckedEffect)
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
    /// Set when the input is an image.
    public var still: StillPlan? = nil
    /// Set when frames of a video are saved as images.
    public var frames: FrameGrab? = nil
    public var stripsMetadata = false
    /// Effects on the sound, in order.
    public var sounds: [CheckedEffect] = []
    public var reversed = false
    /// Adds pictures between the existing ones until this many per second.
    public var smoothFPS: Double?

    public var hasPictureEffects: Bool { picture.contains { if case .effect = $0 { true } else { false } } }
    var effects: [EffectCatalogue.Entry] { plan.steps.compactMap { if case let .effect(e) = $0 { e.entry } else { nil } } }
    /// Light enough to run beside an encode.
    public var isLight: Bool { isCopy || (still != nil && still?.seconds == nil) || frames == .one }
    /// Formats without room for HDR get standard colour.
    var standardColour: Bool { codec == .h264 || codec == .vp9 || isGIF || frames != nil || hasPictureEffects || reversed || smoothFPS != nil }

    /// No re-encoding at all: done in seconds.
    public var isCopy: Bool { still == nil && (copiesVideo || !keepsVideo) && (copiesAudio || !keepsAudio) }

    public var estimatedBytes: Int64? {
        if isGIF || still != nil || frames != nil { return limitBytes }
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
        if let still {
            if input.image?.hasTransparency == true || effects.contains(where: { $0.alpha == .makes }) || joined.contains(where: { $0.image?.hasTransparency == true }) {
                if still.seconds != nil { out.append("See-through areas become black") }
                else if !container.holdsTransparency { out.append("See-through areas become white") }
            }
            if input.image?.isAnimated == true { out.append("Uses the first frame of the animation") }
            return out
        }
        if effects.contains(where: \.isSlow) { out.append("This takes much longer than usual") }
        if keepsAudio, input.audio.count > 1, !copiesAudio || !joined.isEmpty { out.append("Keeps the first sound track only") }
        if keepsVideo, copiesVideo, keepsAudio, !copiesAudio { out.append("Only the sound is re-encoded") }
        if keepsVideo, !copiesVideo, input.video?.isHDR == true, standardColour { out.append("HDR becomes standard colour") }
        return out
    }
}

/// What happens to an image. The picture operations are in `CheckedPlan.picture`.
public struct StillPlan: Sendable, Equatable {
    /// 0 to 1, for formats that have a quality.
    public var quality: Double
    /// The limit is a wish ("about half"), not a promise.
    public var softLimit = false
    public var page: PageSize?
    /// Seconds per image in a slideshow.
    public var seconds: Double?
}

public enum FrameGrab: Sendable, Equatable { case one, all }

public struct Capabilities: Sendable, Equatable {
    public var x264: Bool
    public init(x264: Bool = false) { self.x264 = x264 }
}

public enum PlanCheck {
    static let copyableVideo: [Container: Set<String>] = [
        .mp4: ["h264", "hevc", "mpeg4", "av1", "vp9"], .mov: ["h264", "hevc", "mpeg4", "prores", "mjpeg"],
        .prores: ["prores"], .webm: ["vp8", "vp9", "av1"],
    ]
    static let copyableAudio: [Container: Set<String>] = [
        .mp4: ["aac", "mp3", "ac3", "eac3", "alac"], .mov: ["aac", "mp3", "ac3", "eac3", "alac", "pcm_s16le", "pcm_s24le", "pcm_f32le"],
        .prores: ["aac", "alac", "pcm_s16le", "pcm_s24le", "pcm_f32le"], .webm: ["opus", "vorbis"],
        .m4a: ["aac"], .alac: ["alac"], .mp3: ["mp3"], .wav: ["pcm_s16le", "pcm_s24le"], .flac: ["flac"], .aiff: ["pcm_s16be", "pcm_s24be"],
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
        if codec == .prores { return 147e6 * (quality == .low ? 0.7 : quality == .medium ? 1 : 1.5) * Double(width * height) / 2_073_600 * fps.clamped(10, 120) / 30 }
        return base * area * rate * (codec == .hevc ? 0.6 : codec == .vp9 ? 0.7 : 1)
    }

    /// Checks a plan against the real files and fills in every value.
    /// Files come in by ID, so a plan can never name a path.
    public static func check(_ plan: EditPlan, files: [String: MediaInfo], capabilities: Capabilities = .init()) throws -> CheckedPlan {
        guard let input = files[plan.input] else {
            throw PlanError("There is no file \"\(plan.input)\". Open files: \(files.keys.sorted().joined(separator: ", ")).")
        }
        guard !plan.steps.isEmpty || plan.container != nil else { throw PlanError("The plan has no steps.") }
        guard plan.steps.count <= 40 else { throw PlanError("The plan has too many steps.") }

        if input.image != nil { return try checkStill(plan, input, files) }

        let total = input.duration
        var kept = [TimeSpan(0, total)]
        var trims = 0, exact = false, cuts = false
        var joined: [MediaInfo] = []
        var picture: [PictureOp] = []
        var speed = 1.0, volume = 1.0, fadeIn = 0.0, fadeOut = 0.0
        var removeAudio = false, extractAudio = false
        var encode: Step.Encode?
        var gif: (width: Int, fps: Double)?
        var frames: FrameGrab?, framesFPS: Double?
        var strips = false
        var sounds: [CheckedEffect] = [], reversed = false, smoothFPS: Double?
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
                    guard f.image == nil else { throw PlanError("\(f.name) is an image. Turn it into a video first.") }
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
                if let k = e.audioKbps {
                    try needSound("audio_kbps")
                    guard k.isFinite, k >= 32, k <= 320 else { throw PlanError("The sound can have 32 to 320 kbit/s.") }
                }
                encode = e
            case let .gif(width, fps):
                try once(gif != nil, "gif"); try needPicture("gif")
                let gw = width ?? min(480, w), gf = fps ?? 12
                guard gw >= 16, gw <= 1920, gf.isFinite, gf >= 1, gf <= 50 else { throw PlanError("A GIF can be 16 to 1920 pixels wide with 1 to 50 frames per second.") }
                gif = (gw, gf)
            case let .frame(at):
                try once(frames != nil, "frame"); try needPicture("frame"); try finite(at, "The time")
                guard at >= 0, at <= total + tolerance else { throw PlanError("\(Format.number(at)) s is outside the file. It is \(Format.number(total)) s long.") }
                frames = .one
                // The very end has no frame of its own any more.
                let start = max(0, min(at, total - 1.5 / max(1, input.video!.fps)))
                kept = [TimeSpan(start, total)]
            case let .frames(fps):
                try once(frames != nil, "frames"); try needPicture("frames")
                if let fps { guard fps.isFinite, fps >= 0.01, fps <= 120 else { throw PlanError("The frames per second can be 0.01 to 120.") } }
                frames = .all; framesFPS = fps
            case .removeMetadata: strips = true
            case let .effect(e):
                let entry = try EffectCatalogue.check(e)
                guard entry.kind != .image else { throw PlanError("\"\(entry.title)\" only works on images, because most videos can’t be see-through.") }
                if let s = e.start { guard s.isFinite, s >= 0, s < total else { throw PlanError("The effect starts outside the file, which is \(Format.number(total)) s long.") } }
                if let s = e.end { guard s.isFinite, s > (e.start ?? 0), s <= total + tolerance else { throw PlanError("The effect has to end after its start and within the \(Format.number(total)) s of the file.") } }
                if entry.name == EffectCatalogue.reverse { try once(reversed, "reverse"); reversed = true }
                else if entry.kind == .sound { try needSound(e.name); sounds.append(CheckedEffect(effect: e)) }
                else {
                    try needPicture(e.name)
                    if entry.name == EffectCatalogue.smooth {
                        try once(smoothFPS != nil, "smooth_motion")
                        if case let .number(n)? = e.options["fps"] { smoothFPS = n } else { smoothFPS = 60 }
                    } else { picture.append(.effect(CheckedEffect(effect: e))) }
                }
            case .slideshow, .pdf: throw PlanError("\"\(step.op)\" is for images, and \(input.name) isn’t one.")
            }
        }

        guard !kept.isEmpty else { throw PlanError("Nothing would be left of \(input.name).") }
        // Times in a plan count in the original. The filters run on what is kept of it.
        func windows(_ c: CheckedEffect) throws -> CheckedEffect {
            guard c.effect.start != nil || c.effect.end != nil else { return c }
            var c = c, at = 0.0, found: [TimeSpan] = []
            for k in kept {
                if let part = clip(k, to: TimeSpan(c.effect.start ?? 0, min(c.effect.end ?? total, total))) { found.append(TimeSpan(at + part.start - k.start, at + part.end - k.start)) }
                at += k.length
            }
            guard !found.isEmpty else { throw PlanError("The part for \"\(c.effect.entry?.title ?? c.effect.name)\" is cut out of the result.") }
            c.windows = found
            return c
        }
        sounds = try sounds.map(windows)
        picture = try picture.map { if case let .effect(c) = $0 { .effect(try windows(c)) } else { $0 } }
        guard !(removeAudio && extractAudio) else { throw PlanError("The plan both removes the sound and keeps only the sound.") }
        guard gif == nil || !extractAudio else { throw PlanError("A GIF has no sound to extract.") }
        if frames != nil {
            guard gif == nil, !extractAudio, joined.isEmpty, speed == 1, !reversed, smoothFPS == nil, fadeIn + fadeOut == 0, encode?.touchesPicture != true else {
                throw PlanError("Saving frames only goes together with trim, crop, scale, rotate and picture effects.")
            }
            if frames == .one { guard trims == 0, kept.count == 1 else { throw PlanError("\"frame\" already names its time, so it can’t go together with a trim.") } }
        }

        // Kept on exactly the timeline the person sees, then joined files, then speed.
        let duration = (kept.reduce(0) { $0 + $1.length } + joined.reduce(0) { $0 + $1.duration }) / speed
        guard fadeIn + fadeOut <= duration + 0.01 else { throw PlanError("The fades are longer than the result, which is \(Format.number(duration)) s.") }

        let keepsVideo = input.video != nil && !extractAudio
        let keepsAudio = (input.hasAudio || joined.contains { $0.hasAudio }) && !removeAudio && gif == nil && frames == nil
        guard sounds.isEmpty || keepsAudio else { throw PlanError("The result has no sound, so a sound effect isn’t possible.") }
        if reversed {
            // Playing backwards needs every picture in memory at once.
            let source = duration * speed
            let perSecond = keepsVideo ? Double(w * h) * 1.5 * (input.video?.fps ?? 30) : 400_000
            guard perSecond * source < 4e9 else { throw PlanError("Only about \(Format.time((4e9 / perSecond).rounded(.down))) of this file can be played backwards. Trim it, or scale it down first.") }
        }

        // Container
        let container: Container
        if let frames {
            container = plan.container ?? .jpeg
            guard Stills.canWrite(container) else { throw PlanError("Frames become images, such as JPEG or PNG, not \(container.title).") }
            guard frames == .one || [.jpeg, .png, .webp].contains(container) else { throw PlanError("Many frames can be saved as JPEG, PNG or WebP.") }
        } else if gif != nil {
            guard plan.container == nil || plan.container == .gif else { throw PlanError("A GIF can’t go into \(plan.container!.title).") }
            container = .gif
        } else if keepsVideo {
            var natural: Container = input.container.flatMap { [.mp4, .mov, .mkv, .webm, .prores].contains($0) ? $0 : nil } ?? .mp4
            switch encode?.codec {
            case .h264?, .hevc?: if natural == .webm { natural = .mp4 } else if natural == .prores { natural = .mov }
            case .vp9?: if natural != .mkv { natural = .webm }
            case .prores?: if natural != .mkv, natural != .mov { natural = .prores }
            case nil: break
            }
            // A size only fits a format that is made to be small.
            if natural == .prores, encode?.targetMB != nil || encode?.sizeRatio != nil { natural = .mov }
            container = plan.container ?? natural
            guard !container.isAudio else { throw PlanError("\(container.title) only holds sound. Add \"extract_audio\" to drop the picture.") }
            guard container != .gif else { throw PlanError("Use the \"gif\" operation to make a GIF.") }
            guard !container.isImage else { throw PlanError("Use \"frame\" or \"frames\" to turn a video into images.") }
            let fits: [VideoCodec] = switch container {
            case .webm: [.vp9]
            case .prores: [.prores]
            case .mp4: [.h264, .hevc, .vp9]
            case .mov: [.h264, .hevc, .prores]
            default: [.h264, .hevc, .vp9, .prores]
            }
            if let c = encode?.codec, !fits.contains(c) { throw PlanError("\(MediaInfo.codecName(c.rawValue)) video can’t go into \(container.title).") }
        } else {
            container = plan.container ?? (input.container?.isAudio == true ? input.container! : .m4a)
            guard container.isAudio else { throw PlanError("Sound alone goes into MP3, M4A, WAV, FLAC, AIFF or Apple Lossless, not \(container.title).") }
        }

        // Copy or encode
        let retimed = speed != 1 || !joined.isEmpty || kept.count > 1 || (cuts && exact) || reversed || smoothFPS != nil
        let copiesVideo = keepsVideo && gif == nil && frames == nil && picture.isEmpty && !retimed && fadeIn == 0 && fadeOut == 0
            && encode?.touchesPicture != true && canCopyVideo(input.video!.codec, into: container)
        let copiesAudio = keepsAudio && !retimed && sounds.isEmpty && volume == 1 && fadeIn == 0 && fadeOut == 0
            && input.audio.allSatisfy { canCopyAudio($0.codec, into: container) }
            && !(container.isAudio && input.audio.count > 1) && encode?.targetMB == nil && encode?.audioKbps == nil
            && !(encode?.sizeRatio != nil && !keepsVideo)

        // Bit rates
        let codec = encode?.codec ?? (container == .webm ? .vp9 : container == .prores ? .prores : .h264)
        var quality = encode?.quality ?? .medium
        let useX264 = quality == .best && codec == .h264 && encode?.targetMB == nil && encode?.sizeRatio == nil
        if quality == .best && !useX264 { quality = .high }
        let fps = encode?.fps ?? gif?.fps ?? framesFPS ?? (joined.isEmpty ? nil : input.video?.fps)
        if let gif { h = even(Double(gif.width) * Double(h) / Double(w)); w = even(Double(gif.width)) }
        if keepsVideo, !copiesVideo, frames == nil, w % 2 != 0 || h % 2 != 0 { (w, h) = (max(2, w / 2 * 2), max(2, h / 2 * 2)) }

        let stereo = (input.audio.first?.channels ?? 2) > 1
        var audioRate = container == .mp3 ? 256_000.0 : container == .webm ? (stereo ? 160_000 : 80_000) : stereo ? 192_000 : 96_000
        if container.isLosslessSound, let a = input.audio.first {
            audioRate = Double(a.sampleRate * a.channels * (a.isDeep ? 24 : 16)) * ([.flac, .alac].contains(container) ? 0.6 : 1)
        }
        if copiesAudio { audioRate = input.audio.reduce(0) { $0 + ($1.bitRate ?? 128_000) } }
        if let k = encode?.audioKbps {
            guard !container.isLosslessSound else { throw PlanError("\(container.title) keeps every detail, so it has no bit rate to choose.") }
            audioRate = k * 1000
        }

        if let ratio = encode?.sizeRatio, !keepsVideo {
            guard !container.isLosslessSound else { throw PlanError("\(container.title) keeps every detail, so it can’t be made smaller. Use M4A or MP3.") }
            let source = input.audio.first?.bitRate ?? Double(input.size) * 8 / input.duration
            audioRate = min(audioRate, max(24_000, source * ratio))
        }

        var videoRate = 0.0
        var limit: Int64?
        if keepsVideo, !copiesVideo, gif == nil, frames == nil, let v = input.video {
            let effectiveFPS = min(fps ?? v.fps, 120)
            let source = sourceVideoRate(input)
            videoRate = bitRate(quality, codec: codec, width: w, height: h, fps: effectiveFPS)
            // Never spend more than the original holds. H.264 needs more bits than the newer codecs for the same picture.
            if codec == .prores {
                guard encode?.sizeRatio == nil, encode?.targetMB == nil else { throw PlanError("ProRes is made for editing and always large. Use H.264 or HEVC for a small file.") }
            } else if joined.isEmpty {
                let old = ["h264", "mpeg4", "mpeg2video", "prores", "mjpeg", "gif", "h263", "wmv3", "msmpeg4v3"].contains(v.codec)
                let need: Double = codec != .h264 ? (old ? 0.7 : 1) : (old ? 1.05 : 1.6)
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
                guard !container.isLosslessSound else { throw PlanError("\(container.title) keeps every detail, so it can’t be fitted to a size. Use M4A or MP3.") }
                guard budget >= 32_000 else { throw PlanError("\(Format.number(mb)) MB is too small for \(Format.time(duration)) of sound.") }
                audioRate = min(audioRate, budget)
            }
        }

        return CheckedPlan(plan: plan, input: input, kept: kept, joined: joined, picture: picture, speed: speed, volume: volume,
                           fadeIn: fadeIn, fadeOut: fadeOut, keepsVideo: keepsVideo, keepsAudio: keepsAudio,
                           copiesVideo: copiesVideo, copiesAudio: copiesAudio, container: container, codec: codec, useX264: useX264,
                           width: w, height: h, fps: fps, videoBitRate: videoRate, audioBitRate: audioRate, limitBytes: limit,
                           isGIF: gif != nil, duration: frames == .one ? 1 / max(1, input.video!.fps) : duration,
                           frames: frames, stripsMetadata: strips, sounds: sounds, reversed: reversed, smoothFPS: smoothFPS)
    }

    // MARK: Images

    static func checkStill(_ plan: EditPlan, _ input: MediaInfo, _ files: [String: MediaInfo]) throws -> CheckedPlan {
        let image = input.image!
        var w = image.width, h = image.height
        var picture: [PictureOp] = [], joined: [MediaInfo] = []
        var encode: Step.Encode?, page: PageSize?, seconds: Double?, strips = false, transparent = image.hasTransparency
        func once(_ taken: Bool, _ op: String) throws { if taken { throw PlanError("\"\(op)\" may only appear once.") } }
        for step in plan.steps {
            switch step {
            case let .scale(width, height):
                guard width != nil || height != nil else { throw PlanError("\"scale\" needs a width or a height.") }
                let nw = width ?? Int((Double(height!) * Double(w) / Double(h)).rounded()), nh = height ?? Int((Double(width!) * Double(h) / Double(w)).rounded())
                guard nw >= 1, nh >= 1, nw <= 20_000, nh <= 20_000 else { throw PlanError("The size \(nw) × \(nh) isn’t possible. Each side can be 1 to 20000 pixels.") }
                (w, h) = (nw, nh)
                picture.append(.scale(w, h))
            case let .crop(x, y, cw, ch):
                guard x >= 0, y >= 0, cw >= 1, ch >= 1, x + cw <= w, y + ch <= h else {
                    throw PlanError("The crop \(cw) × \(ch) at \(x), \(y) doesn’t fit in the picture, which is \(w) × \(h).")
                }
                (w, h) = (cw, ch)
                picture.append(.crop(x: x, y: y, width: w, height: h))
            case let .rotate(degrees, flip):
                guard [0, 90, 180, 270].contains(degrees) else { throw PlanError("\"rotate\" takes 90, 180 or 270 degrees.") }
                guard flip == nil || flip == "horizontal" || flip == "vertical" else { throw PlanError("\"flip\" is horizontal or vertical.") }
                guard degrees != 0 || flip != nil else { throw PlanError("\"rotate\" needs degrees or a flip.") }
                if degrees != 0 { picture.append(.rotate(degrees)) }
                if degrees % 180 == 90 { swap(&w, &h) }
                if let flip { picture.append(.flip(vertical: flip == "vertical")) }
            case let .join(ids):
                try once(!joined.isEmpty, "join")
                guard !ids.isEmpty, ids.count <= 2000 else { throw PlanError("\"join\" needs at least one file.") }
                joined = try ids.map { id in
                    guard let f = files[id] else { throw PlanError("There is no file \"\(id)\". Open files: \(files.keys.sorted().joined(separator: ", ")).") }
                    guard f.image != nil else { throw PlanError("\(f.name) isn’t an image.") }
                    return f
                }
            case let .encode(e):
                try once(encode != nil, "encode")
                guard e.codec == nil, e.fps == nil, e.audioKbps == nil else { throw PlanError("For images, \"encode\" only takes quality, target_mb and size_ratio.") }
                if let r = e.sizeRatio { guard r.isFinite, r >= 0.05, r <= 1 else { throw PlanError("\"size_ratio\" can be 0.05 to 1.") } }
                if let mb = e.targetMB { guard mb.isFinite, mb >= 0.001, mb <= 10_000 else { throw PlanError("The size limit has to be at least 0.001 MB.") } }
                encode = e
            case let .pdf(p): try once(page != nil, "pdf"); page = p
            case let .slideshow(s):
                try once(seconds != nil, "slideshow")
                guard s.isFinite, s >= 0.04, s <= 600 else { throw PlanError("Each image can show for 0.04 to 600 seconds.") }
                seconds = s
            case .removeMetadata: strips = true
            case let .effect(e):
                let entry = try EffectCatalogue.check(e)
                guard entry.kind == .picture || entry.kind == .image else { throw PlanError("\"\(entry.title)\" is for \(entry.kind == .sound ? "sound" : "videos"), and \(input.name) is an image.") }
                guard e.start == nil, e.end == nil else { throw PlanError("An image has no time, so its effects have no start or end.") }
                guard max(w, h) <= 16_000 else { throw PlanError("Effects work on images up to 16000 pixels. Scale it down first.") }
                picture.append(.effect(CheckedEffect(effect: e)))
                if entry.alpha == .makes { transparent = true }
            default: throw PlanError("\(input.name) is an image, so \"\(step.op)\" isn’t possible.")
            }
        }
        guard page == nil || seconds == nil else { throw PlanError("The result is either a PDF or a video, not both.") }

        let container: Container
        if seconds != nil {
            container = plan.container ?? .mp4
            guard [.mp4, .mov, .webm].contains(container) else { throw PlanError("Images become an MP4, MOV or WebM video, not \(container.title).") }
            guard picture.isEmpty, encode == nil else { throw PlanError("\"slideshow\" can’t go together with other changes to the images.") }
            // The first image sets the shape; larger than 1920 pixels only costs time.
            let shrink = min(1, 1920 / Double(max(w, h)))
            (w, h) = (max(16, Int(Double(w) * shrink) / 2 * 2), max(16, Int(Double(h) * shrink) / 2 * 2))
        } else if page != nil {
            guard plan.container == nil || plan.container == .pdf else { throw PlanError("\"pdf\" makes a PDF, not \(plan.container!.title).") }
            container = .pdf
        } else {
            let own = image.format.flatMap { transparent && !image.hasTransparency && !$0.holdsTransparency ? nil : $0 }
            container = plan.container ?? own ?? (transparent ? .png : .jpeg)
            guard Stills.canWrite(container) else { throw PlanError("An image can’t become \(container.title). Use \(Stills.formats.map(\.title).joined(separator: ", ")).") }
        }
        guard joined.isEmpty || seconds != nil || container == .pdf else { throw PlanError("Images are joined into a PDF or with \"slideshow\" into a video.") }
        guard joined.isEmpty || picture.isEmpty else { throw PlanError("Change the images first and join them afterwards.") }

        var limit: Int64?
        if let mb = encode?.targetMB { limit = Int64(mb * 1_000_000) } else if let r = encode?.sizeRatio { limit = max(1000, Int64(Double(input.size) * r)) }
        if limit != nil, !container.isLossyImage { throw PlanError("\(container.title) has no quality to lower, so its size can’t be chosen. Use JPEG, HEIC, WebP or AVIF.") }
        let quality: Double = switch encode?.quality { case .low?: 0.5; case .medium?: 0.75; case .best?: 1; default: 0.9 }
        guard !plan.steps.isEmpty || container != image.format else { throw PlanError("\(input.name) already is \(container.title).") }
        let still = StillPlan(quality: quality, softLimit: encode?.targetMB == nil, page: container == .pdf ? page ?? .fit : nil, seconds: seconds)
        return CheckedPlan(plan: plan, input: input, kept: [], joined: joined, picture: picture, speed: 1, volume: 1, fadeIn: 0, fadeOut: 0,
                           keepsVideo: seconds != nil, keepsAudio: false, copiesVideo: false, copiesAudio: false, container: container,
                           codec: container == .webm ? .vp9 : .h264, useX264: false, width: w, height: h, fps: seconds == nil ? nil : 30,
                           videoBitRate: bitRate(.medium, codec: .h264, width: w, height: h, fps: 30), audioBitRate: 0, limitBytes: limit, isGIF: false,
                           duration: (seconds ?? 0) * Double(joined.count + 1), still: still, stripsMetadata: strips)
    }

    private static func clip(_ a: TimeSpan, to b: TimeSpan) -> TimeSpan? {
        let s = max(a.start, b.start), e = min(a.end, b.end)
        return e - s >= 0.01 ? TimeSpan(s, e) : nil
    }
}
