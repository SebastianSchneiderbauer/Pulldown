import Foundation

/// A value Claude or a person gives an effect.
public enum EffectValue: Codable, Equatable, Sendable {
    case number(Double), text(String)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .number(b ? 1 : 0) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .text(try c.decode(String.self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case let .number(n): try c.encode(n); case let .text(t): try c.encode(t) }
    }
}

/// One use of an effect from the catalogue. Start and end count in the original file.
public struct Effect: Equatable, Sendable {
    public var name: String
    public var options: [String: EffectValue]
    public var start, end: Double?
    public init(_ name: String, _ options: [String: EffectValue] = [:], start: Double? = nil, end: Double? = nil) {
        self.name = name; self.options = options; self.start = start; self.end = end
    }
}

/// An effect that passed its checks. Without windows it covers everything; with them, only those parts of the result.
public struct CheckedEffect: Equatable, Sendable {
    public var effect: Effect
    public var windows: [TimeSpan]?
}

/// Everything the chat may do to how a file looks or sounds.
///
/// Claude never writes filter text. It names an effect and gives values; every value is checked against
/// the range here, and only then becomes ffmpeg text. No effect in this list can open a file, use the
/// network or evaluate an expression that somebody else wrote.
public enum EffectCatalogue {
    public enum Kind: Sendable { case picture, video, image, sound }
    /// What an effect does with the see-through areas of an image.
    enum Alpha: Sendable { case keeps, moves, makes }

    public struct Option: Sendable {
        public enum Value: Sendable {
            case number(ClosedRange<Double>, whole: Bool)
            /// The value for ffmpeg, and what a person reads.
            case choice([(String, String)])
            case color, points
        }
        public let key, title, unit: String
        public let value: Value
        let fallback: EffectValue?
        /// Counts in pixels, so it shrinks with a smaller copy of the picture.
        var isLength: Bool { unit == " px" }
    }

    struct Context { var width = 0, height = 0, scale = 1.0 }

    public struct Entry: Sendable {
        public let name, title: String
        public let kind: Kind
        public let options: [Option]
        /// Can be limited to a part of the time.
        public let timed: Bool
        /// Does something without any option.
        let bare: Bool
        let alpha: Alpha
        let isSlow: Bool
        /// Filters that need nothing but their name and options are written by `plain`.
        let write: @Sendable (Values, Context) -> [String]
        public func option(_ key: String) -> Option? { options.first { $0.key == key } }
    }

    /// The checked values of one effect.
    struct Values {
        let entry: Entry
        let given: [String: EffectValue]
        let scale: Double

        func has(_ key: String) -> Bool { given[key] != nil }
        func number(_ key: String) -> Double {
            guard let o = entry.option(key), case let .number(range, whole) = o.value else { return 0 }
            guard case let .number(n)? = given[key] ?? o.fallback else { return 0 }
            var v = n
            if o.isLength { v = (v * scale).clamped(min(range.lowerBound, v), max(range.upperBound, v)) }
            v = v.clamped(range.lowerBound, range.upperBound)
            return whole ? v.rounded() : v
        }
        func text(_ key: String) -> String? {
            guard let o = entry.option(key), let v = given[key] ?? o.fallback else { return nil }
            switch o.value {
            case .number: return Format.number(number(key), places: 5)
            case .color: return EffectCatalogue.color(v)
            case .points: return EffectCatalogue.points(v).map { "'\($0)'" }
            case let .choice(all): return all.first { EffectCatalogue.matches($0.0, v) }?.0
            }
        }
    }

    // MARK: Reading values

    static func matches(_ key: String, _ v: EffectValue) -> Bool {
        switch v { case let .text(t): key == t.lowercased(); case let .number(n): key == Format.number(n) }
    }

    private static let colors = ["black": "000000", "white": "FFFFFF", "red": "FF0000", "green": "00FF00", "blue": "0000FF", "yellow": "FFFF00",
                                 "cyan": "00FFFF", "magenta": "FF00FF", "orange": "FFA500", "gray": "808080", "grey": "808080", "pink": "FFC0CB", "purple": "800080", "brown": "A52A2A"]
    /// `0xRRGGBB`, from a name or #RRGGBB.
    public static func color(_ v: EffectValue) -> String? {
        guard case let .text(t) = v else { return nil }
        let s = t.lowercased()
        let hex = colors[s] ?? (s.hasPrefix("#") ? String(s.dropFirst()) : s.hasPrefix("0x") ? String(s.dropFirst(2)) : s)
        guard hex.utf8.count == 6, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) }) else { return nil }
        return "0x" + hex.uppercased()
    }

    /// A curve such as `0/0 0.5/0.6 1/1`. Written anew from the numbers, never passed on as text.
    static func points(_ v: EffectValue) -> String? {
        guard case let .text(t) = v else { return nil }
        var out: [String] = [], last = -1.0
        for pair in t.split(separator: " ") {
            let p = pair.split(separator: "/").map { Double($0) }
            guard p.count == 2, let x = p[0], let y = p[1], (0...1).contains(x), (0...1).contains(y), x > last else { return nil }
            last = x
            out.append(Format.number(x) + "/" + Format.number(y))
        }
        return (2...16).contains(out.count) ? out.joined(separator: " ") : nil
    }

    // MARK: Checking

    static func check(_ e: Effect) throws -> Entry {
        guard let entry = named[e.name] else { throw PlanError("There is no effect \"\(e.name)\". Allowed: \(all.map(\.name).joined(separator: ", ")).") }
        for (key, value) in e.options.sorted(by: { $0.key < $1.key }) {
            guard let o = entry.option(key) else {
                throw PlanError("\"\(e.name)\" has no option \"\(key)\". " + (entry.options.isEmpty ? "It takes none." : "Allowed: \(entry.options.map(\.key).joined(separator: ", "))."))
            }
            switch o.value {
            case let .number(range, _):
                guard case let .number(n) = value, n.isFinite, range.contains(n) else {
                    throw PlanError("\(o.title.prefix(1).uppercased() + o.title.dropFirst()) in \"\(entry.title)\" can be \(Format.number(range.lowerBound)) to \(Format.number(range.upperBound)).")
                }
            case let .choice(list):
                guard list.contains(where: { matches($0.0, value) }) else { throw PlanError("\"\(key)\" in \"\(e.name)\" can be \(list.map(\.0).joined(separator: ", ")).") }
            case .color: guard color(value) != nil else { throw PlanError("\"\(key)\" in \"\(e.name)\" needs a colour such as #FF8800.") }
            case .points: guard points(value) != nil else { throw PlanError("\"\(key)\" in \"\(e.name)\" needs 2 to 16 points from left to right, such as \"0/0 0.5/0.6 1/1\".") }
            }
        }
        guard entry.bare || !e.options.isEmpty else { throw PlanError("\"\(e.name)\" needs at least one option: \(entry.options.map(\.key).joined(separator: ", ")).") }
        if e.start != nil || e.end != nil {
            guard entry.timed else { throw PlanError("\"\(e.name)\" always covers the whole file, so it can’t have a start or an end.") }
        }
        return entry
    }

    // MARK: Writing

    static func filters(_ c: CheckedEffect, _ context: Context = Context()) -> [String] {
        guard let entry = named[c.effect.name] else { return [] }
        let written = entry.write(Values(entry: entry, given: c.effect.options, scale: context.scale), context)
        guard let windows = c.windows else { return written }
        let when = windows.map { "between(t,\(Format.number($0.start)),\(Format.number($0.end)))" }.joined(separator: "+")
        return written.map { $0.hasPrefix("format=") ? $0 : $0 + ($0.contains("=") ? ":" : "=") + "enable='\(when)'" }
    }

    // MARK: The list

    public static let named = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    private static func n(_ key: String, _ title: String, _ lo: Double, _ hi: Double, _ unit: String = "", whole: Bool = false, _ fallback: Double? = nil) -> Option {
        Option(key: key, title: title, unit: unit, value: .number(lo...hi, whole: whole), fallback: fallback.map { .number($0) })
    }
    private static func pick(_ key: String, _ title: String, _ all: [(String, String)], _ fallback: String? = nil) -> Option {
        Option(key: key, title: title, unit: "", value: .choice(all), fallback: fallback.map { .text($0) })
    }
    private static func tint(_ key: String, _ title: String, _ fallback: String? = nil) -> Option {
        Option(key: key, title: title, unit: "", value: .color, fallback: fallback.map { .text($0) })
    }
    private static func curve(_ key: String, _ title: String) -> Option { Option(key: key, title: title, unit: "", value: .points, fallback: nil) }

    /// `filter=key=value:…` with the option names ffmpeg uses itself.
    private static func plain(_ filter: String, _ fixed: String = "") -> @Sendable (Values, Context) -> [String] {
        { v, _ in
            var parts = v.entry.options.compactMap { o in v.text(o.key).map { o.key + "=" + $0 } }
            if !fixed.isEmpty { parts.append(fixed) }
            return [parts.isEmpty ? filter : filter + "=" + parts.joined(separator: ":")]
        }
    }

    private static func e(_ name: String, _ title: String, _ kind: Kind = .picture, _ options: [Option] = [], timed: Bool = true, bare: Bool = false,
                          alpha: Alpha = .keeps, slow: Bool = false, _ write: (@Sendable (Values, Context) -> [String])? = nil) -> Entry {
        Entry(name: name, title: title, kind: kind, options: options, timed: timed, bare: bare, alpha: alpha, isSlow: slow, write: write ?? plain(name))
    }

    /// These two change the time itself, so they run after everything else.
    static let reverse = "reverse", smooth = "smooth_motion"

    public static let all: [Entry] = colour + look + motion + sound

    private static let colour: [Entry] = [
        e("adjust", "Adjust light", .picture, [n("brightness", "brightness", -1, 1), n("contrast", "contrast", 0, 3, "×", 1), n("gamma", "midtones", 0.1, 5, "×", 1)]) { v, _ in
            // Written for each colour value `val` on the scale of the picture's own depth.
            let c = Format.number(v.number("contrast")), b = Format.number(v.number("brightness")), g = Format.number(1 / v.number("gamma"), places: 5)
            let f = "'round(maxval*pow(clip((val/maxval-0.5)*\(c)+0.5+\(b),0,1),\(g)))'"
            return ["lutrgb=r=\(f):g=\(f):b=\(f)"]
        },
        e("hue", "Shift colours", .picture, [n("h", "hue", -360, 360, "°"), n("s", "saturation", 0, 5, "×")]),
        e("huesaturation", "Change one colour", .picture, [
            pick("colors", "colour", [("r", "Reds"), ("y", "Yellows"), ("g", "Greens"), ("c", "Cyans"), ("b", "Blues"), ("m", "Magentas"), ("a", "All")], "a"),
            n("hue", "hue", -180, 180, "°"), n("saturation", "saturation", -1, 1), n("intensity", "brightness", -1, 1), n("strength", "strength", 0, 100, "", 1)]),
        e("vibrance", "Vibrance", .picture, [n("intensity", "strength", -2, 2)]),
        e("exposure", "Exposure", .picture, [n("exposure", "stops", -3, 3), n("black", "black level", -1, 1)]),
        e("colortemperature", "Warmth", .picture, [n("temperature", "temperature", 1000, 40000, " K"), n("mix", "strength", 0, 1), n("pl", "keep brightness", 0, 1)]),
        e("colorbalance", "Colour balance", .picture, [
            n("rs", "red in shadows", -1, 1), n("gs", "green in shadows", -1, 1), n("bs", "blue in shadows", -1, 1),
            n("rm", "red in midtones", -1, 1), n("gm", "green in midtones", -1, 1), n("bm", "blue in midtones", -1, 1),
            n("rh", "red in highlights", -1, 1), n("gh", "green in highlights", -1, 1), n("bh", "blue in highlights", -1, 1)]),
        e("curves", "Curves", .picture, [
            pick("preset", "look", [("vintage", "Vintage"), ("cross_process", "Cross process"), ("darker", "Darker"), ("lighter", "Lighter"), ("increase_contrast", "More contrast"),
                                    ("medium_contrast", "Medium contrast"), ("strong_contrast", "Strong contrast"), ("color_negative", "Colour negative")]),
            curve("all", "all colours"), curve("red", "red"), curve("green", "green"), curve("blue", "blue")]),
        e("channel_mix", "Mix colour channels", .picture, ["rr", "rg", "rb", "gr", "gg", "gb", "br", "bg", "bb"].map { k in
            let names: [Character: String] = ["r": "red", "g": "green", "b": "blue"]
            return n(k, "\(names[k.first!]!) from \(names[k.last!]!)", -2, 2, "", k.first == k.last ? 1 : 0)
        }, plain("colorchannelmixer")),
        e("sepia", "Sepia", .picture, bare: true) { _, _ in ["colorchannelmixer=.393:.769:.189:0:.349:.686:.168:0:.272:.534:.131"] },
        e("monochrome", "Black and white", .picture, [n("cb", "blue filter", -1, 1), n("cr", "red filter", -1, 1), n("high", "highlights", 0, 1)], bare: true),
        e("colorize", "Tint", .picture, [n("hue", "hue", 0, 360, "°"), n("saturation", "saturation", 0, 1), n("lightness", "lightness", 0, 1), n("mix", "keep shading", 0, 1)]),
        e("colorhold", "Keep only one colour", .picture, [tint("color", "colour"), n("similarity", "tolerance", 0.01, 1, "", 0.2), n("blend", "softness", 0, 1, "", 0.1)]),
        e("false_color", "False colours", .picture, [
            pick("preset", "palette", ["magma", "inferno", "plasma", "viridis", "turbo", "cividis", "shadows", "highlights", "solar", "nominal", "preferred", "total", "spectral", "cool", "heat", "fiery", "blues"].map { ($0, $0.capitalized) }, "inferno"),
            n("opacity", "strength", 0, 1)], bare: true) { v, _ in
                // Works on brightness and colour values, which only the plain formats have.
                ["format=yuv444p", "pseudocolor=preset=\(v.text("preset") ?? "inferno")" + (v.text("opacity").map { ":opacity=" + $0 } ?? "")]
            },
        e("negate", "Invert colours", .picture, bare: true),
        e("posterize", "Fewer colours", .picture, [n("levels", "steps per colour", 2, 32, "", whole: true, 6)], bare: true) { v, _ in
            let k = Format.number(v.number("levels") - 1), f = "'round(round(val/maxval*\(k))/\(k)*maxval)'"
            return ["lutrgb=r=\(f):g=\(f):b=\(f)"]
        },
        e("auto_contrast", "Automatic contrast", .picture, [n("strength", "strength", 0, 1), n("independence", "per colour", 0, 1, "", 0)], timed: false, bare: true) { v, _ in
            ["normalize=smoothing=30:independence=\(v.text("independence")!)" + (v.text("strength").map { ":strength=" + $0 } ?? "")]
        },
        e("auto_white_balance", "Automatic white balance", .picture, bare: true, plain("grayworld")),
        e("colorkey", "Make a colour see-through", .image, [tint("color", "colour", "green"), n("similarity", "tolerance", 0.01, 1, "", 0.3), n("blend", "softness", 0, 1, "", 0.1)], timed: false, bare: true, alpha: .makes),
    ]

    private static let look: [Entry] = [
        e("blur", "Blur", .picture, [n("radius", "radius", 0.1, 200, " px")], alpha: .moves) { v, _ in ["gblur=sigma=\(v.text("radius")!):steps=2"] },
        e("motion_blur", "Directional blur", .picture, [n("angle", "angle", 0, 360, "°"), n("radius", "length", 1, 300, " px", 10)], alpha: .moves, plain("dblur")),
        e("sharpen", "Sharpen", .picture, [n("amount", "strength", 0.1, 4)]) { v, _ in ["unsharp=la=\(v.text("amount")!)"] },
        e("clarity", "Clearer details", .picture, [n("strength", "strength", 0, 1, "", 0.5)], bare: true, plain("cas")),
        e("vignette", "Dark corners", .picture, [n("strength", "strength", 0, 1, "", 0.4)], timed: false, bare: true) { v, _ in ["vignette=a=\(Format.number(0.15 + v.number("strength") * 1.1))"] },
        e("grain", "Film grain", .picture, [n("strength", "strength", 1, 100, "", whole: true, 12)], bare: true) { v, _ in ["noise=alls=\(v.text("strength")!):allf=t"] },
        e("pixelize", "Large pixels", .picture, [n("size", "size", 2, 512, " px", whole: true, 16)], bare: true, alpha: .moves) { v, _ in ["pixelize=w=\(v.text("size")!):h=\(v.text("size")!)"] },
        e("outline", "Drawn outlines", .picture, [pick("mode", "style", [("wires", "Lines on black"), ("colormix", "Painted"), ("canny", "Edges in colour")], "colormix")], bare: true, plain("edgedetect")),
        e("relief", "Relief", .picture, bare: true) { _, _ in
            let m = "-2 -1 0 -1 1 1 0 1 2"
            return ["convolution='\(m):\(m):\(m):\(m)'"]
        },
        e("thicken", "Spread light areas", .picture, bare: true, alpha: .moves, plain("dilation")),
        e("thin", "Spread dark areas", .picture, bare: true, alpha: .moves, plain("erosion")),
        e("colour_fringe", "Colour fringes", .picture, [n("rh", "red sideways", -255, 255, " px", whole: true), n("rv", "red down", -255, 255, " px", whole: true),
                                                         n("gh", "green sideways", -255, 255, " px", whole: true), n("gv", "green down", -255, 255, " px", whole: true),
                                                         n("bh", "blue sideways", -255, 255, " px", whole: true), n("bv", "blue down", -255, 255, " px", whole: true)], plain("rgbashift")),
        e("lens", "Lens shape", .picture, [n("k1", "bend", -1, 1), n("k2", "bend at the edge", -1, 1)], alpha: .moves, plain("lenscorrection", "i=bilinear")),
        e("straighten", "Straighten", .picture, [n("degrees", "by", -45, 45, "°")], timed: false, alpha: .moves) { v, c in
            // Turned, then enlarged until no empty corner is left.
            let a = v.number("degrees") * .pi / 180, w = Double(max(1, c.width)), h = Double(max(1, c.height))
            let k = cos(abs(a)) + sin(abs(a)) * max(w / h, h / w)
            return ["rotate=a=\(Format.number(a, places: 6))", "crop=\(max(1, Int(w / k))):\(max(1, Int(h / k)))", "scale=\(c.width):\(c.height):flags=lanczos"]
        },
        e("box", "Box", .picture, [n("x", "from the left", 0, 20000, " px", whole: true, 0), n("y", "from the top", 0, 20000, " px", whole: true, 0),
                                   n("width", "width", 1, 20000, " px", whole: true), n("height", "height", 1, 20000, " px", whole: true), tint("color", "colour", "black")], alpha: .moves) { v, c in
            ["drawbox=x=\(v.text("x")!):y=\(v.text("y")!):w=\(v.has("width") ? v.text("width")! : "iw"):h=\(v.has("height") ? v.text("height")! : "ih"):color=\(v.text("color")!):t=fill:replace=1"]
        },
        e("frame_border", "Border", .picture, [n("size", "width", 1, 2000, " px", whole: true, 20), tint("color", "colour", "white")], bare: true, alpha: .moves) { v, _ in
            ["drawbox=x=0:y=0:w=iw:h=ih:color=\(v.text("color")!):t=\(v.text("size")!):replace=1"]
        },
        e("denoise", "Less picture noise", .picture, [n("strength", "strength", 1, 15, "", 3)], bare: true, slow: true) { v, _ in ["nlmeans=s=\(v.text("strength")!):p=5:r=9"] },
        e("smooth_skin", "Smooth surfaces", .picture, [n("radius", "radius", 0.5, 30, " px", 6), n("strength", "strength", 0.01, 0.5, "", 0.08)], bare: true) { v, _ in
            ["bilateral=sigmaS=\(v.text("radius")!):sigmaR=\(v.text("strength")!)"]
        },
        e("median", "Oil painting", .picture, [n("radius", "radius", 1, 20, " px", whole: true, 4)], bare: true),
        e("deband", "Smoother gradients", .picture, bare: true),
    ]

    private static let motion: [Entry] = [
        e(reverse, "Play backwards", .video, timed: false, bare: true) { _, _ in [] },
        e(smooth, "Smooth motion", .video, [n("fps", "frames per second", 24, 120, "", 60)], timed: false, bare: true, slow: true) { v, _ in ["minterpolate=fps=\(v.text("fps")!):mi_mode=mci:mc_mode=aobmc"] },
        e("steady", "Steadier picture", .video, [n("range", "largest correction", 4, 64, " px", whole: true, 32)], timed: false, bare: true) { v, _ in
            // Only multiples of 16 are allowed here.
            let r = Int((v.number("range") / 16).rounded(.up)) * 16
            return ["deshake=rx=\(r):ry=\(r):edge=mirror"]
        },
        e("trails", "Light trails", .video, [n("decay", "length", 0, 0.999, "", 0.95)], bare: true, plain("lagfun")),
        e("blend_frames", "Motion blur", .video, [n("frames", "frames", 2, 30, "", whole: true, 4)], timed: false, bare: true) { v, _ in
            let k = Int(v.number("frames"))
            return ["tmix=frames=\(k):weights='\(Array(repeating: "1", count: k).joined(separator: " "))'"]
        },
        e("deflicker", "Less flicker", .video, timed: false, bare: true),
        e("denoise_video", "Less noise between frames", .video, bare: true, plain("atadenoise")),
        e("deinterlace", "Remove interlacing", .video, timed: false, bare: true, plain("yadif")),
    ]

    private static let sound: [Entry] = [
        e("bass", "Bass", .sound, [n("gain", "gain", -20, 20, " dB"), n("frequency", "below", 40, 500, " Hz", 100)]),
        e("treble", "Treble", .sound, [n("gain", "gain", -20, 20, " dB"), n("frequency", "above", 1000, 16000, " Hz", 3000)]),
        e("equalizer", "Equaliser", .sound, [n("frequency", "around", 20, 20000, " Hz", 1000), n("gain", "gain", -30, 30, " dB"), n("width", "width in octaves", 0.1, 5, "", 1)], plain("equalizer", "width_type=o")),
        e("highpass", "Cut low sounds", .sound, [n("frequency", "below", 20, 10000, " Hz")]),
        e("lowpass", "Cut high sounds", .sound, [n("frequency", "above", 100, 20000, " Hz")]),
        e("loudness", "Even loudness", .sound, [n("target", "target", -40, -8, " LUFS", -16)], timed: false, bare: true) { v, _ in ["loudnorm=I=\(v.text("target")!):TP=-1.5:LRA=11", "aresample=48000"] },
        e("compressor", "Compressor", .sound, [n("threshold", "above", -60, 0, " dB", -20), n("ratio", "ratio", 1, 20, ":1", 4), n("makeup", "gain", 0, 24, " dB", 4)], timed: false, bare: true) { v, _ in
            ["acompressor=threshold=\(v.text("threshold")!)dB:ratio=\(v.text("ratio")!):makeup=\(v.text("makeup")!)dB"]
        },
        e("speech", "Clearer speech", .sound, timed: false, bare: true) { _, _ in ["highpass=f=80", "speechnorm=e=8:r=0.0005:l=1", "equalizer=f=3000:width_type=o:width=1.5:g=3", "alimiter=limit=0.95:level=0"] },
        e("denoise_sound", "Less background noise", .sound, [n("strength", "strength", 1, 60, " dB", 15)], bare: true) { v, _ in ["afftdn=nr=\(v.text("strength")!):nf=-40:tn=1"] },
        e("remove_clicks", "Remove clicks", .sound, timed: false, bare: true, plain("adeclick")),
        e("soften_s", "Softer S sounds", .sound, [n("strength", "strength", 0, 1, "", 0.5)], bare: true) { v, _ in ["deesser=i=\(v.text("strength")!)"] },
        e("gate", "Mute quiet parts", .sound, [n("threshold", "below", -80, 0, " dB", -40)], bare: true) { v, _ in ["agate=threshold=\(v.text("threshold")!)dB:release=300"] },
        e("echo", "Echo", .sound, [n("delay", "delay", 10, 5000, " ms", 400), n("strength", "strength", 0.05, 0.9, "", 0.4)], timed: false, bare: true) { v, _ in
            ["aecho=0.8:0.8:\(v.text("delay")!):\(v.text("strength")!)"]
        },
        e("reverb", "Room", .sound, [n("strength", "strength", 0.05, 1, "", 0.4)], timed: false, bare: true) { v, _ in
            let k = v.number("strength")
            let decays = [0.5, 0.4, 0.32, 0.25, 0.2, 0.14].map { Format.number($0 * k) }.joined(separator: "|")
            return ["aecho=0.85:0.85:31|53|79|113|167|241:\(decays)"]
        },
        e("pitch", "Pitch", .sound, [n("semitones", "semitones", -24, 24)], timed: false) { v, _ in
            let r = pow(2, v.number("semitones") / 12)
            return ["aresample=48000", "asetrate=\(Int((48000 * r).rounded()))", "aresample=48000"] + Arguments.tempo(1 / r)
        },
        e("chorus", "Chorus", .sound, timed: false, bare: true) { _, _ in ["chorus=0.6:0.9:50|60|40:0.4|0.32|0.3:0.25|0.4|0.3:2|2.3|1.3"] },
        e("flanger", "Flanger", .sound, [n("depth", "depth", 0, 10, " ms", 2), n("speed", "speed", 0.1, 10, " Hz", 0.5)], timed: false, bare: true),
        e("phaser", "Phaser", .sound, [n("speed", "speed", 0.1, 2, " Hz", 0.5)], timed: false, bare: true, plain("aphaser")),
        e("tremolo", "Tremolo", .sound, [n("f", "speed", 0.1, 100, " Hz", 5), n("d", "depth", 0, 1, "", 0.5)], bare: true),
        e("vibrato", "Vibrato", .sound, [n("f", "speed", 0.1, 100, " Hz", 5), n("d", "depth", 0, 1, "", 0.5)], bare: true),
        e("distort", "Distortion", .sound, [n("bits", "bits", 2, 16, "", 8), n("mix", "strength", 0, 1, "", 0.5)], bare: true, plain("acrusher", "mode=log")),
        e("crisp", "Crisper sound", .sound, [n("i", "strength", 0, 10, "", 2)], bare: true, plain("crystalizer")),
        e("wider_stereo", "Wider stereo", .sound, [n("m", "strength", 0, 10, "", 2.5)], bare: true, plain("extrastereo")),
        e("around_the_head", "Moves left and right", .sound, [n("hz", "speed", 0.01, 10, " Hz", 0.125)], timed: false, bare: true, plain("apulsator")),
        e("telephone", "Telephone", .sound, bare: true) { _, _ in ["highpass=f=400", "lowpass=f=3200", "acrusher=bits=10:mix=0.3:mode=log"] },
    ]
}

extension Effect {
    public var entry: EffectCatalogue.Entry? { EffectCatalogue.named[name] }

    /// The options in the order of the catalogue, as a person reads them.
    public var details: [(option: EffectCatalogue.Option, value: String)] {
        (entry?.options ?? []).compactMap { o in
            guard let v = options[o.key] else { return nil }
            switch (o.value, v) {
            case let (.choice(all), v): return (o, all.first { EffectCatalogue.matches($0.0, v) }?.1 ?? "")
            case let (_, .number(x)): return (o, Format.number(x) + o.unit)
            case let (_, .text(t)): return (o, t)
            }
        }
    }

    var words: String {
        let list = details.map { $0.option.key == "colors" || $0.option.key == "preset" ? $0.value : "\($0.option.title) \($0.value)" }
        var text = (entry?.title ?? name) + (list.isEmpty ? "" : ": " + list.joined(separator: ", "))
        if start != nil || end != nil { text += " (\(Format.time(start ?? 0)) to \(end.map { Format.time($0) } ?? "the end"))" }
        return text
    }
}

extension EffectCatalogue {
    /// The list as Claude reads it, one line per effect.
    static var guide: String {
        func line(_ e: Entry) -> String {
            let options = e.options.map { o -> String in
                switch o.value {
                case let .number(r, _): "\(o.key) \(Format.number(r.lowerBound))…\(Format.number(r.upperBound))\(o.unit) (\(o.title)\(o.fallback.map { if case let .number(n) = $0 { ", usually \(Format.number(n))" } else { "" } } ?? ""))"
                case let .choice(all): "\(o.key) one of \(all.map(\.0).joined(separator: "/"))"
                case .color: "\(o.key) as #RRGGBB"
                case .points: "\(o.key) as points like \"0/0 0.5/0.6 1/1\""
                }
            }
            return "  \(e.name): \(e.title)\(options.isEmpty ? "" : ". " + options.joined(separator: "; "))\(e.timed ? "" : " [whole file]")\(e.isSlow ? " [slow]" : "")"
        }
        func group(_ title: String, _ kind: Kind) -> String { ([title] + all.filter { $0.kind == kind }.map(line)).joined(separator: "\n") }
        return [group("Picture effects, for videos and images:", .picture), group("Only for images:", .image), group("Only for videos:", .video), group("Sound effects:", .sound)].joined(separator: "\n")
    }
}
