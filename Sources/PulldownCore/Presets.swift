import Foundation

public enum PresetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case playAnywhere, smaller, sizeLimit, audioOnly, removeAudio, gif, trim, frame, frames
    case resize, turn, clean, pdf, slideshow
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .playAnywhere: "Make it play anywhere"
        case .smaller: "Make it smaller"
        case .sizeLimit: "Fit a size limit"
        case .audioOnly: "Audio only"
        case .removeAudio: "Remove audio"
        case .gif: "Make a GIF"
        case .trim: "Trim"
        case .frame: "Save this frame"
        case .frames: "Save frames as images"
        case .resize: "Resize"
        case .turn: "Crop and turn"
        case .clean: "Remove hidden details"
        case .pdf: "Combine into a PDF"
        case .slideshow: "Turn images into a video"
        }
    }

    public var shortTitle: String {
        switch self {
        case .playAnywhere: "Play anywhere"
        case .smaller: "Smaller"
        case .sizeLimit: "Size limit"
        case .gif: "GIF"
        case .frame: "This frame"
        case .frames: "All frames"
        case .clean: "Hidden details"
        case .pdf: "One PDF"
        case .slideshow: "Slideshow"
        default: title
        }
    }

    public var detail: String {
        switch self {
        case .playAnywhere: "MP4 with H.264 and AAC"
        case .smaller: "The same content in a smaller file"
        case .sizeLimit: "Stays under the size you choose"
        case .audioOnly: "Just the sound, in the format you choose"
        case .removeAudio: "Same video without sound"
        case .gif: "Loops, with its own colours"
        case .trim: "The part between the handles"
        case .frame: "The picture at the playhead as an image"
        case .frames: "A folder with images from the video"
        case .resize: "Never larger than the original"
        case .turn: "Turns the picture and cuts it to a shape"
        case .clean: "Takes out location, camera and author"
        case .pdf: "One page per image"
        case .slideshow: "Shows one image after another"
        }
    }

    public var symbol: String {
        switch self {
        case .playAnywhere: "play.rectangle"
        case .smaller: "arrow.down.right.and.arrow.up.left"
        case .sizeLimit: "gauge.with.dots.needle.50percent"
        case .audioOnly: "waveform"
        case .removeAudio: "speaker.slash"
        case .gif: "square.stack.3d.forward.dottedline"
        case .trim: "scissors"
        case .frame: "photo"
        case .frames: "photo.on.rectangle.angled"
        case .resize: "aspectratio"
        case .turn: "crop.rotate"
        case .clean: "eye.slash"
        case .pdf: "doc.richtext"
        case .slideshow: "play.square.stack"
        }
    }

    /// Makes one file out of all open images.
    public var combines: Bool { self == .pdf || self == .slideshow }

    public static func fitting(_ kind: MediaInfo.Kind) -> [PresetKind] {
        switch kind {
        case .image: [.smaller, .resize, .turn, .clean, .sizeLimit, .pdf, .slideshow]
        case .sound: [.trim, .smaller, .sizeLimit]
        case .video: [.playAnywhere, .smaller, .trim, .sizeLimit, .audioOnly, .removeAudio, .gif, .frame, .frames, .clean]
        }
    }
}

/// The shape an image is cut to, from its middle.
public enum CropShape: String, Codable, CaseIterable, Sendable {
    case original, square, photo, classic, wide, portrait, story
    public var title: String {
        switch self {
        case .original: "Whole picture"
        case .square: "Square"
        case .photo: "3:2"
        case .classic: "4:3"
        case .wide: "16:9"
        case .portrait: "4:5"
        case .story: "9:16"
        }
    }
    var ratio: Double? {
        switch self {
        case .original: nil
        case .square: 1
        case .photo: 1.5
        case .classic: 4 / 3
        case .wide: 16 / 9
        case .portrait: 0.8
        case .story: 9 / 16
        }
    }
}

/// The values behind the quiet chips. One set for all presets; each uses only its own.
public struct PresetOptions: Codable, Equatable, Sendable {
    public var quality = Quality.medium
    public var smallerQuality = Quality.medium
    /// Output height for "Make it smaller". 0 keeps the size.
    public var height = 0
    public var limitMB = 25.0
    public var imageLimitMB = 1.0
    public var audio = Container.m4a
    public var gifWidth = 480
    public var gifFPS = 12.0
    public var trimMode = CutMode.fast
    /// The last format chosen for each kind of file.
    public var imageFormat = Container.jpeg
    public var soundFormat = Container.mp3
    public var videoFormat = Container.mp4
    public var imageQuality = Quality.high
    public var videoQuality = Quality.high
    /// kbit/s. 0 lets Pulldown choose, and copies the sound where it can.
    public var audioKbps = 0.0
    /// Longest side in pixels, or a share of the size up to 1.
    public var resize = 2000.0
    public var degrees = 0
    public var shape = CropShape.original
    public var frameFormat = Container.jpeg
    /// 0 saves every frame.
    public var framesPerSecond = 1.0
    public var page = PageSize.fit
    public var slideSeconds = 3.0
    public init() {}

    /// A missing or unknown value falls back to its default, so older settings keep working.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = PresetOptions()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
        quality = get(.quality, d.quality); smallerQuality = get(.smallerQuality, d.smallerQuality); height = get(.height, d.height)
        limitMB = get(.limitMB, d.limitMB); imageLimitMB = get(.imageLimitMB, d.imageLimitMB); audio = get(.audio, d.audio)
        gifWidth = get(.gifWidth, d.gifWidth); gifFPS = get(.gifFPS, d.gifFPS); trimMode = get(.trimMode, d.trimMode)
        imageFormat = get(.imageFormat, d.imageFormat); soundFormat = get(.soundFormat, d.soundFormat); videoFormat = get(.videoFormat, d.videoFormat)
        imageQuality = get(.imageQuality, d.imageQuality); videoQuality = get(.videoQuality, d.videoQuality); audioKbps = get(.audioKbps, d.audioKbps)
        resize = get(.resize, d.resize); degrees = get(.degrees, d.degrees); shape = get(.shape, d.shape)
        frameFormat = get(.frameFormat, d.frameFormat); framesPerSecond = get(.framesPerSecond, d.framesPerSecond)
        page = get(.page, d.page); slideSeconds = get(.slideSeconds, d.slideSeconds)
    }

    public subscript(kind: MediaInfo.Kind) -> Container {
        get { switch kind { case .image: imageFormat; case .sound: soundFormat; case .video: videoFormat } }
        set { switch kind { case .image: imageFormat = newValue; case .sound: soundFormat = newValue; case .video: videoFormat = newValue } }
    }
}

public enum Presets {
    // MARK: Converting

    /// What a kind of file can become, the common formats first.
    public static func formats(_ kind: MediaInfo.Kind) -> [Container] {
        switch kind {
        case .image: Stills.formats
        case .sound: Container.sounds
        case .video: Container.videos + Container.sounds
        }
    }

    /// Why a file can't become a format, or nil if it can.
    public static func problem(_ c: Container, _ m: MediaInfo) -> String? {
        if m.container == c { return "\(m.name) already is \(c.title)" }
        if m.kind == .video, c.isAudio, !m.hasAudio { return "This file has no sound" }
        return nil
    }

    /// The chosen format, or the first other one if the file already has it.
    public static func format(_ o: PresetOptions, for m: MediaInfo) -> Container {
        let wish = o[m.kind], all = formats(m.kind)
        return all.contains(wish) && problem(wish, m) == nil ? wish : all.first { problem($0, m) == nil } ?? all[0]
    }

    /// Codecs that both fit the container and play in ordinary players.
    static func copies(_ m: MediaInfo, into c: Container) -> Bool {
        guard let v = m.video else { return true }
        if [.mp4, .mov].contains(c), !["h264", "hevc", "mpeg4"].contains(v.codec) { return false }
        return PlanCheck.canCopyVideo(v.codec, into: c)
    }

    /// Whether the quality chip changes anything.
    public static func usesQuality(_ c: Container, _ m: MediaInfo) -> Bool {
        switch m.kind {
        case .image: c.isLossyImage || (c == .pdf && m.image?.isLossless != true)
        case .sound: false
        case .video: !c.isAudio && c != .gif && !copies(m, into: c)
        }
    }

    /// Changes the format and nothing else. Streams are copied where the new format can hold them.
    public static func convert(to c: Container, _ o: PresetOptions, input: String, media: MediaInfo, trim: TimeSpan? = nil) -> EditPlan {
        var steps: [Step] = []
        var copying = true
        switch media.kind {
        case .image: if usesQuality(c, media) { steps.append(.encode(.init(quality: o.imageQuality))) }
        case .sound, .video:
            if c.isAudio {
                if media.kind == .video { steps.append(.extractAudio) }
                if !c.isLosslessSound, o.audioKbps > 0 { steps.append(.encode(.init(audioKbps: o.audioKbps))) }
            } else if c == .gif {
                steps.append(.gif(width: min(o.gifWidth, media.video?.width ?? o.gifWidth), fps: o.gifFPS)); copying = false
            } else if !copies(media, into: c) { steps.append(.encode(.init(quality: o.videoQuality))); copying = false }
        }
        return EditPlan(input: input, steps: trimmed(steps, trim, media, copying: copying), container: c == .gif && media.kind == .video ? nil : c)
    }

    private static func trimmed(_ steps: [Step], _ trim: TimeSpan?, _ media: MediaInfo, copying: Bool) -> [Step] {
        guard let trim, media.image == nil else { return steps }
        let end = trim.end >= media.duration - 0.001 ? nil : trim.end
        let start = trim.start <= 0.001 ? nil : trim.start
        guard start != nil || end != nil else { return steps }
        return [.trim(start: start, end: end, mode: copying ? .fast : .exact)] + steps
    }

    // MARK: Presets

    /// Builds the plan for a preset. `trim` is what the handles say and `playhead` where the video stands;
    /// `others` are the further images a combining preset takes in.
    public static func plan(_ kind: PresetKind, _ o: PresetOptions, input: String, media: MediaInfo, trim: TimeSpan? = nil,
                            playhead: Double = 0, others: [String] = []) -> EditPlan {
        var steps: [Step] = []
        var container: Container?
        var copying = false
        var trim = trim
        let ratio: Double = switch o.smallerQuality { case .low: 0.25; case .medium: 0.45; default: 0.7 }
        // A photo in a format without a quality needs another one to become smaller.
        let compact: Container? = media.image.flatMap { $0.format?.isLossyImage == true ? nil : $0.hasTransparency ? .webp : .jpeg }
        switch kind {
        case .playAnywhere:
            container = .mp4
            if media.video != nil { steps.append(.encode(.init(codec: .h264, quality: o.quality))) } else { container = .m4a }
        case .smaller where media.image != nil: container = compact; steps.append(.encode(.init(sizeRatio: ratio)))
        case .smaller:
            if media.video != nil {
                container = media.container == .mov ? .mov : .mp4
                if o.height > 0, o.height < media.video!.height { steps.append(.scale(width: nil, height: o.height)) }
                steps.append(.encode(.init(codec: .hevc, sizeRatio: ratio)))
            } else { container = .m4a; steps.append(.encode(.init(sizeRatio: ratio))) }
        case .sizeLimit where media.image != nil: container = compact; steps.append(.encode(.init(targetMB: o.imageLimitMB)))
        case .sizeLimit:
            container = media.video == nil ? .m4a : .mp4
            steps.append(.encode(.init(codec: media.video == nil ? nil : .h264, targetMB: o.limitMB)))
        case .audioOnly: container = o.audio; steps.append(.extractAudio); copying = true
        case .removeAudio: steps.append(.removeAudio); copying = true
        case .gif: steps.append(.gif(width: min(o.gifWidth, media.video?.width ?? o.gifWidth), fps: o.gifFPS))
        case .trim: copying = o.trimMode == .fast
        case .frame: container = o.frameFormat; steps.append(.frame(at: (min(playhead, media.duration) * 1000).rounded() / 1000)); trim = nil
        case .frames:
            container = [.jpeg, .png, .webp].contains(o.frameFormat) ? o.frameFormat : .jpeg
            steps.append(.frames(fps: o.framesPerSecond > 0 ? o.framesPerSecond : nil))
        case .clean: steps.append(.removeMetadata); copying = true
        case .resize:
            if let i = media.image {
                let long = Double(max(i.width, i.height)), k = min(1, o.resize <= 1 ? o.resize : o.resize / long)
                steps.append(.scale(width: max(1, Int((Double(i.width) * k).rounded())), height: max(1, Int((Double(i.height) * k).rounded()))))
            }
        case .turn:
            if let i = media.image {
                if o.degrees != 0 { steps.append(.rotate(degrees: o.degrees, flip: nil)) }
                let (w, h) = o.degrees % 180 == 90 ? (i.height, i.width) : (i.width, i.height)
                if let r = o.shape.ratio {
                    let cw = min(w, max(1, Int((Double(h) * r).rounded()))), ch = min(h, max(1, Int((Double(w) / r).rounded())))
                    if cw != w || ch != h { steps.append(.crop(x: (w - cw) / 2, y: (h - ch) / 2, width: cw, height: ch)) }
                }
            }
        case .pdf:
            steps.append(.pdf(page: o.page))
            if !others.isEmpty { steps.append(.join(files: others)) }
        case .slideshow:
            container = [.mp4, .mov, .webm].contains(o.videoFormat) ? o.videoFormat : .mp4
            steps.append(.slideshow(seconds: o.slideSeconds))
            if !others.isEmpty { steps.append(.join(files: others)) }
        }
        return EditPlan(input: input, steps: trimmed(steps, trim, media, copying: copying), container: container)
    }

    /// Why a preset makes no sense for a file, or nil if it does.
    public static func problem(_ kind: PresetKind, _ m: MediaInfo) -> String? {
        guard PresetKind.fitting(m.kind).contains(kind) else {
            return switch m.kind { case .image: "This is for video and sound"; case .sound: "This file has no picture"; case .video: "This is for images" }
        }
        return switch kind {
        case .audioOnly, .removeAudio: m.hasAudio ? nil : "This file has no sound"
        default: nil
        }
    }

    /// The presets for this kind of file. Those that fit best come first.
    public static func suggested(_ m: MediaInfo) -> [PresetKind] {
        var order: [PresetKind] = []
        if m.kind == .video {
            let plays = m.video.map { $0.codec == "h264" && $0.pixelFormat.hasPrefix("yuv420p") && !$0.pixelFormat.contains("10") } ?? false
            order = plays ? [.smaller, .trim, .gif] : [.playAnywhere, .smaller]
        }
        order += PresetKind.fitting(m.kind).filter { !order.contains($0) }
        return order.filter { problem($0, m) == nil } + order.filter { problem($0, m) != nil }
    }
}

/// A preset of the person's own: a plan without a file.
public struct SavedPreset: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public var steps: [Step]
    public var container: Container?

    public init(name: String, steps: [Step], container: Container?) {
        self.name = name; self.steps = steps; self.container = container
    }

    public func plan(input: String) -> EditPlan { EditPlan(input: input, steps: steps, container: container) }

    /// Steps whose values only make sense for the file they were made on.
    public static func isTied(_ step: Step) -> Bool {
        switch step {
        case .trim, .removeRange, .crop, .join, .frame: true
        case let .effect(e): e.start != nil || e.end != nil || e.name == "box"
        default: false
        }
    }
}

public enum PresetStore {
    public static func load() -> [SavedPreset] {
        (try? JSONDecoder().decode([SavedPreset].self, from: Data(contentsOf: AppPaths.presets))) ?? []
    }
    public static func save(_ presets: [SavedPreset]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(presets).write(to: AppPaths.presets, options: .atomic)
    }
}
