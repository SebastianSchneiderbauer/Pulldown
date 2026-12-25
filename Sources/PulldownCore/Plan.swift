import Foundation

public enum CutMode: String, Codable, Sendable { case fast, exact }
/// What a file can become. ProRes and Apple Lossless are formats of their own here, although
/// they live in .mov and .m4a files, because that is how people ask for them.
public enum Container: String, Codable, CaseIterable, Sendable {
    case mp4, mov, webm, mkv, prores, gif
    case mp3, m4a, wav, flac, aiff, alac
    case jpeg, png, heic, webp, avif, tiff, pdf, bmp, ico

    public var isAudio: Bool { Self.sounds.contains(self) }
    public var isImage: Bool { Self.images.contains(self) }
    /// Keeps every sample, so there is no bit rate to choose.
    public var isLosslessSound: Bool { [.wav, .flac, .aiff, .alac].contains(self) }
    /// Image formats with a quality to choose.
    public var isLossyImage: Bool { [.jpeg, .heic, .webp, .avif].contains(self) }
    public var holdsTransparency: Bool { ![.jpeg, .bmp].contains(self) }

    public var title: String {
        switch self {
        case .webm: "WebM"
        case .prores: "ProRes"
        case .alac: "Apple Lossless"
        case .webp: "WebP"
        default: rawValue.uppercased()
        }
    }
    public var ext: String {
        switch self {
        case .prores: "mov"
        case .alac: "m4a"
        case .jpeg: "jpg"
        case .aiff: "aif"
        default: rawValue
        }
    }

    public static let videos: [Container] = [.mp4, .mov, .webm, .mkv, .prores, .gif]
    public static let sounds: [Container] = [.mp3, .m4a, .wav, .flac, .aiff, .alac]
    public static let images: [Container] = [.jpeg, .png, .heic, .webp, .avif, .tiff, .pdf, .bmp, .ico]
}
public enum VideoCodec: String, Codable, Sendable { case h264, hevc, vp9, prores }
public enum PageSize: String, Codable, CaseIterable, Sendable { case fit, a4, letter }
public enum Quality: String, Codable, CaseIterable, Sendable {
    case low, medium, high, best
    public var title: String { self == .best ? "Best compression" : rawValue.capitalized }
}

/// One operation. This list is everything Pulldown can do to a file.
public enum Step: Equatable, Sendable {
    /// Times always count from the start of the original file, whatever other steps there are.
    case trim(start: Double?, end: Double?, mode: CutMode)
    case removeRange(start: Double, end: Double)
    case join(files: [String])
    case scale(width: Int?, height: Int?)
    case crop(x: Int, y: Int, width: Int, height: Int)
    case rotate(degrees: Int, flip: String?)
    case speed(factor: Double)
    case volume(factor: Double)
    case removeAudio
    case extractAudio
    case fade(fadeIn: Double?, fadeOut: Double?)
    case encode(Encode)
    case gif(width: Int?, fps: Double?)
    /// One frame of a video as an image.
    case frame(at: Double)
    /// Many frames as images in a folder. Without `fps`, every frame.
    case frames(fps: Double?)
    /// Images shown one after another as a video.
    case slideshow(seconds: Double)
    case pdf(page: PageSize)
    /// Takes out location, camera and author details.
    case removeMetadata
    /// Changes how the file looks or sounds, with an effect from the catalogue.
    case effect(Effect)

    public struct Encode: Equatable, Sendable {
        public var codec: VideoCodec?
        public var quality: Quality?
        public var fps: Double?
        /// The finished file must stay under this many megabytes (1 MB = 1,000,000 bytes).
        public var targetMB: Double?
        /// Target size as a share of the original's, such as 0.5 for half.
        public var sizeRatio: Double?
        /// Bit rate of the sound in kbit/s.
        public var audioKbps: Double?
        public init(codec: VideoCodec? = nil, quality: Quality? = nil, fps: Double? = nil, targetMB: Double? = nil, sizeRatio: Double? = nil, audioKbps: Double? = nil) {
            self.codec = codec; self.quality = quality; self.fps = fps; self.targetMB = targetMB; self.sizeRatio = sizeRatio; self.audioKbps = audioKbps
        }
        /// Whether the picture has to be encoded for this.
        var touchesPicture: Bool { codec != nil || quality != nil || fps != nil || targetMB != nil || sizeRatio != nil }
    }

    public var op: String {
        switch self {
        case .trim: "trim"
        case .removeRange: "remove_range"
        case .join: "join"
        case .scale: "scale"
        case .crop: "crop"
        case .rotate: "rotate"
        case .speed: "speed"
        case .volume: "volume"
        case .removeAudio: "remove_audio"
        case .extractAudio: "extract_audio"
        case .fade: "fade"
        case .encode: "encode"
        case .gif: "gif"
        case .frame: "frame"
        case .frames: "frames"
        case .slideshow: "slideshow"
        case .pdf: "pdf"
        case .removeMetadata: "remove_metadata"
        case .effect: "effect"
        }
    }
}

public struct EditPlan: Codable, Equatable, Sendable {
    public struct Output: Codable, Equatable, Sendable {
        public var container: Container?
        public init(container: Container? = nil) { self.container = container }
    }
    public var input: String
    public var steps: [Step]
    public var output: Output?

    public init(input: String, steps: [Step], container: Container? = nil) {
        self.input = input
        self.steps = steps
        self.output = container.map { Output(container: $0) }
    }

    public var container: Container? { output?.container }

    enum CodingKeys: String, CodingKey { case input, steps, output }
}

/// A plan that can't run, with a reason that reads well to both a person and Claude.
public struct PlanError: Error, LocalizedError, Equatable {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
    public var errorDescription: String? { reason }
}

// MARK: - Strict JSON

private struct AnyKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension Step: Codable {
    static let fields: [String: Set<String>] = [
        "trim": ["start", "end", "mode"], "remove_range": ["start", "end"], "join": ["files"],
        "scale": ["width", "height"], "crop": ["x", "y", "width", "height"], "rotate": ["degrees", "flip"],
        "speed": ["factor"], "volume": ["factor"], "remove_audio": [], "extract_audio": [],
        "fade": ["in", "out"], "encode": ["codec", "quality", "fps", "target_mb", "size_ratio", "audio_kbps"], "gif": ["width", "fps"],
        "frame": ["at"], "frames": ["fps"], "slideshow": ["seconds"], "pdf": ["page"], "remove_metadata": [],
        "effect": ["name", "options", "start", "end"],
    ]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        guard let op = try c.decodeIfPresent(String.self, forKey: AnyKey("op")) else {
            throw PlanError("Every step needs an \"op\".")
        }
        guard let allowed = Step.fields[op] else {
            throw PlanError("Unknown operation \"\(op)\". Allowed: \(Step.fields.keys.sorted().joined(separator: ", ")).")
        }
        for key in c.allKeys where key.stringValue != "op" && !allowed.contains(key.stringValue) {
            throw PlanError("\"\(op)\" has no field \"\(key.stringValue)\". Allowed: \(allowed.sorted().joined(separator: ", ")).")
        }
        func optional<T: Decodable>(_ key: String, _ type: T.Type = T.self) throws -> T? {
            do { return try c.decodeIfPresent(T.self, forKey: AnyKey(key)) }
            catch { throw PlanError("\"\(key)\" in \"\(op)\" has a value that isn't allowed.") }
        }
        func need<T: Decodable>(_ key: String, _ type: T.Type = T.self) throws -> T {
            guard let v: T = try optional(key) else { throw PlanError("\"\(op)\" needs \"\(key)\".") }
            return v
        }
        /// Claude sometimes writes whole pixels as 1080.0.
        func int(_ key: String) throws -> Int? {
            guard let d: Double = try optional(key) else { return nil }
            guard d.isFinite, abs(d) < 1_000_000 else { throw PlanError("\"\(key)\" in \"\(op)\" is out of range.") }
            return Int(d.rounded())
        }
        func needInt(_ key: String) throws -> Int {
            guard let v = try int(key) else { throw PlanError("\"\(op)\" needs \"\(key)\".") }
            return v
        }
        switch op {
        case "trim": self = .trim(start: try optional("start"), end: try optional("end"), mode: try optional("mode") ?? .exact)
        case "remove_range": self = .removeRange(start: try need("start"), end: try need("end"))
        case "join": self = .join(files: try need("files"))
        case "scale": self = .scale(width: try int("width"), height: try int("height"))
        case "crop": self = .crop(x: try int("x") ?? 0, y: try int("y") ?? 0, width: try needInt("width"), height: try needInt("height"))
        case "rotate": self = .rotate(degrees: try int("degrees") ?? 0, flip: try optional("flip"))
        case "speed": self = .speed(factor: try need("factor"))
        case "volume": self = .volume(factor: try need("factor"))
        case "remove_audio": self = .removeAudio
        case "extract_audio": self = .extractAudio
        case "fade": self = .fade(fadeIn: try optional("in"), fadeOut: try optional("out"))
        case "encode": self = .encode(Encode(codec: try optional("codec"), quality: try optional("quality"), fps: try optional("fps"),
                                             targetMB: try optional("target_mb"), sizeRatio: try optional("size_ratio"), audioKbps: try optional("audio_kbps")))
        case "frame": self = .frame(at: try need("at"))
        case "frames": self = .frames(fps: try optional("fps"))
        case "slideshow": self = .slideshow(seconds: try optional("seconds") ?? 3)
        case "pdf": self = .pdf(page: try optional("page") ?? .fit)
        case "remove_metadata": self = .removeMetadata
        case "effect": self = .effect(Effect(try need("name"), try optional("options") ?? [:], start: try optional("start"), end: try optional("end")))
        default: self = .gif(width: try int("width"), fps: try optional("fps"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyKey.self)
        try c.encode(op, forKey: AnyKey("op"))
        func put<T: Encodable>(_ key: String, _ value: T?) throws { try c.encodeIfPresent(value, forKey: AnyKey(key)) }
        switch self {
        case let .trim(start, end, mode): try put("start", start); try put("end", end); try put("mode", mode)
        case let .removeRange(start, end): try put("start", start); try put("end", end)
        case let .join(files): try put("files", files)
        case let .scale(w, h): try put("width", w); try put("height", h)
        case let .crop(x, y, w, h): try put("x", x); try put("y", y); try put("width", w); try put("height", h)
        case let .rotate(d, flip): try put("degrees", d); try put("flip", flip)
        case let .speed(f), let .volume(f): try put("factor", f)
        case .removeAudio, .extractAudio, .removeMetadata: break
        case let .fade(i, o): try put("in", i); try put("out", o)
        case let .encode(e):
            try put("codec", e.codec); try put("quality", e.quality); try put("fps", e.fps)
            try put("target_mb", e.targetMB); try put("size_ratio", e.sizeRatio)
            try put("audio_kbps", e.audioKbps)
        case let .gif(w, f): try put("width", w); try put("fps", f)
        case let .frame(at): try put("at", at)
        case let .frames(fps): try put("fps", fps)
        case let .slideshow(s): try put("seconds", s)
        case let .pdf(page): try put("page", page)
        case let .effect(e):
            try put("name", e.name); try put("options", e.options.isEmpty ? nil : e.options); try put("start", e.start); try put("end", e.end)
        }
    }
}

extension EditPlan {
    /// Reads a plan and refuses anything the format doesn't know.
    public static func decode(_ data: Data) throws -> EditPlan {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PlanError("The plan isn't a JSON object.")
        }
        if let extra = object.keys.first(where: { !["input", "steps", "output"].contains($0) }) {
            throw PlanError("The plan has no field \"\(extra)\". Allowed: input, steps, output.")
        }
        if let output = object["output"] as? [String: Any], let extra = output.keys.first(where: { $0 != "container" }) {
            throw PlanError("\"output\" has no field \"\(extra)\". Pulldown chooses the name and folder itself.")
        }
        do { return try JSONDecoder().decode(EditPlan.self, from: data) }
        catch let error as PlanError { throw error }
        catch { throw PlanError("The plan doesn't match the format: it needs \"input\", \"steps\" and an optional \"output\" with a \"container\" of \(Container.allCases.map(\.rawValue).joined(separator: ", ")).") }
    }

    /// The JSON Schema the edit tool publishes to Claude.
    public static var schema: [String: Any] {
        func num(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
        func int(_ d: String) -> [String: Any] { ["type": "integer", "description": d] }
        func step(_ op: String, _ about: String, _ props: [String: Any] = [:], required: [String] = []) -> [String: Any] {
            var p = props
            p["op"] = ["const": op]
            return ["type": "object", "description": about, "properties": p, "required": ["op"] + required, "additionalProperties": false]
        }
        let steps: [[String: Any]] = [
            step("trim", "Keep the part between start and end. Leave one out to keep from the beginning or to the end.",
                 ["start": num("Seconds in the original file"), "end": num("Seconds in the original file"),
                  "mode": ["enum": ["fast", "exact"], "description": "fast copies without re-encoding and can only start on a keyframe; exact re-encodes"]]),
            step("remove_range", "Cut out a part in the middle.", ["start": num("Seconds in the original file"), "end": num("Seconds in the original file")], required: ["start", "end"]),
            step("join", "Put other files after this one, in order. For images only together with pdf or slideshow.", ["files": ["type": "array", "items": ["type": "string"], "description": "File IDs"]], required: ["files"]),
            step("scale", "Resize. With only one side given, the other keeps the shape.", ["width": int("Pixels"), "height": int("Pixels")]),
            step("crop", "Keep a rectangle of the picture.", ["x": int("Left edge in pixels"), "y": int("Top edge in pixels"), "width": int("Pixels"), "height": int("Pixels")], required: ["width", "height"]),
            step("rotate", "Turn clockwise and/or mirror.", ["degrees": ["enum": [0, 90, 180, 270]], "flip": ["enum": ["horizontal", "vertical"]]]),
            step("speed", "Faster (above 1) or slower (below 1), sound included.", ["factor": num("0.1 to 16")], required: ["factor"]),
            step("volume", "Change the loudness.", ["factor": num("1 is unchanged, 0.5 is half, up to 8")], required: ["factor"]),
            step("remove_audio", "Take out the sound."),
            step("extract_audio", "Keep only the sound. Set output.container to m4a, mp3, wav, flac, aiff or alac."),
            step("fade", "Fade picture and sound.", ["in": num("Seconds"), "out": num("Seconds")]),
            step("encode", "Choose how the file is compressed. Images take quality, target_mb and size_ratio.",
                 ["codec": ["enum": ["h264", "hevc", "vp9", "prores"]], "quality": ["enum": ["low", "medium", "high", "best"], "description": "best only if the file details say x264 is available"],
                  "fps": num("Frames per second"), "target_mb": num("The file must stay under this many megabytes"),
                  "size_ratio": num("Share of the original size, 0.05 to 1"), "audio_kbps": num("Bit rate of the sound, 32 to 320")]),
            step("gif", "Make a looping GIF.", ["width": int("Pixels, usually 480"), "fps": num("Usually 12")]),
            step("frame", "Save one frame of a video as an image.", ["at": num("Seconds in the original file")], required: ["at"]),
            step("frames", "Save many frames of a video as images in a new folder. Container jpeg, png or webp.", ["fps": num("Images per second; leave out for every frame")]),
            step("slideshow", "Turn images into a video. Combine with join for several images.", ["seconds": num("How long each image shows, usually 3")]),
            step("pdf", "Put images into a PDF, one page each. Combine with join for several images.", ["page": ["enum": ["fit", "a4", "letter"]]]),
            step("remove_metadata", "Take location, camera and author details out of an image."),
            step("effect", "Change how the file looks or sounds: colours, light, blur, sharpness, style, motion, tone, noise, echo and more. Several effects can be combined and run in the given order.",
                 ["name": ["enum": EffectCatalogue.all.map(\.name)],
                  "options": ["type": "object", "description": "The options of this effect, as listed in your instructions", "additionalProperties": ["type": ["number", "string"]]],
                  "start": num("Only from this second of the original file on; leave out for everything"), "end": num("Only until this second of the original file")], required: ["name"]),
        ]
        return [
            "type": "object", "additionalProperties": false, "required": ["input", "steps"],
            "properties": [
                "input": ["type": "string", "description": "The file's ID, such as file_1"],
                "steps": ["type": "array", "items": ["anyOf": steps]],
                "output": ["type": "object", "additionalProperties": false,
                           "properties": ["container": ["enum": Container.allCases.map(\.rawValue)]]],
            ],
        ]
    }
}
