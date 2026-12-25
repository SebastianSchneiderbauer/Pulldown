import Foundation

public enum PresetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case playAnywhere, smaller, sizeLimit, container, audioOnly, removeAudio, gif, trim
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .playAnywhere: "Make it play anywhere"
        case .smaller: "Make it smaller"
        case .sizeLimit: "Fit a size limit"
        case .container: "Change container"
        case .audioOnly: "Audio only"
        case .removeAudio: "Remove audio"
        case .gif: "Make a GIF"
        case .trim: "Trim"
        }
    }

    public var shortTitle: String {
        switch self {
        case .playAnywhere: "Play anywhere"
        case .smaller: "Smaller"
        case .sizeLimit: "Size limit"
        case .container: "Container"
        case .gif: "GIF"
        default: title
        }
    }

    public var detail: String {
        switch self {
        case .playAnywhere: "MP4 with H.264 and AAC"
        case .smaller: "HEVC at a lower bit rate"
        case .sizeLimit: "An MP4 under the size you choose"
        case .container: "Same streams, no re-encoding"
        case .audioOnly: "M4A, MP3 or WAV"
        case .removeAudio: "Same video without sound"
        case .gif: "Loops, with its own colours"
        case .trim: "The part between the handles"
        }
    }

    public var symbol: String {
        switch self {
        case .playAnywhere: "play.rectangle"
        case .smaller: "arrow.down.right.and.arrow.up.left"
        case .sizeLimit: "gauge.with.dots.needle.50percent"
        case .container: "shippingbox"
        case .audioOnly: "waveform"
        case .removeAudio: "speaker.slash"
        case .gif: "square.stack.3d.forward.dottedline"
        case .trim: "scissors"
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
    public var container = Container.mp4
    public var audio = Container.m4a
    public var gifWidth = 480
    public var gifFPS = 12.0
    public var trimMode = CutMode.fast
    public init() {}
}

public enum Presets {
    /// Builds the plan for a preset. `trim` is what the handles say; it goes with every preset.
    public static func plan(_ kind: PresetKind, _ o: PresetOptions, input: String, media: MediaInfo, trim: TimeSpan? = nil) -> EditPlan {
        var steps: [Step] = []
        var container: Container?
        var copies = false
        switch kind {
        case .playAnywhere:
            container = .mp4
            if media.video != nil { steps.append(.encode(.init(codec: .h264, quality: o.quality))) } else { container = .m4a }
        case .smaller:
            let ratio: Double = switch o.smallerQuality { case .low: 0.25; case .medium: 0.45; default: 0.7 }
            if media.video != nil {
                container = media.container == .mov ? .mov : .mp4
                if o.height > 0, o.height < media.video!.height { steps.append(.scale(width: nil, height: o.height)) }
                steps.append(.encode(.init(codec: .hevc, sizeRatio: ratio)))
            } else { container = .m4a; steps.append(.encode(.init(sizeRatio: ratio))) }
        case .sizeLimit:
            container = media.video == nil ? .m4a : .mp4
            steps.append(.encode(.init(codec: media.video == nil ? nil : .h264, targetMB: o.limitMB)))
        case .container: container = o.container; copies = true
        case .audioOnly: container = o.audio; steps.append(.extractAudio)
        case .removeAudio: steps.append(.removeAudio); copies = true
        case .gif: steps.append(.gif(width: min(o.gifWidth, media.video?.width ?? o.gifWidth), fps: o.gifFPS))
        case .trim: copies = o.trimMode == .fast
        }
        if let trim {
            let end = trim.end >= media.duration - 0.001 ? nil : trim.end
            let start = trim.start <= 0.001 ? nil : trim.start
            if start != nil || end != nil { steps.insert(.trim(start: start, end: end, mode: copies ? .fast : .exact), at: 0) }
        }
        return EditPlan(input: input, steps: steps, container: container)
    }

    /// Why a preset makes no sense for a file, or nil if it does.
    public static func problem(_ kind: PresetKind, _ m: MediaInfo) -> String? {
        switch kind {
        case .audioOnly: m.hasAudio ? nil : "This file has no sound"
        case .removeAudio: m.video == nil ? "This file is only sound" : m.hasAudio ? nil : "This file has no sound"
        case .gif: m.video == nil ? "This file has no picture" : nil
        case .container: m.video == nil ? "This file has no picture" : nil
        case .playAnywhere, .smaller, .sizeLimit, .trim: nil
        }
    }

    /// The presets that fit this file best come first.
    public static func suggested(_ m: MediaInfo) -> [PresetKind] {
        var order: [PresetKind] = []
        let plays = m.video.map { $0.codec == "h264" && $0.pixelFormat.hasPrefix("yuv420p") && !$0.pixelFormat.contains("10") } ?? false
        let wellPacked = m.formats.contains("mp4") && m.audio.allSatisfy { ["aac", "mp3"].contains($0.codec) }
        if m.video == nil { order = [.audioOnly, .smaller, .trim] }
        else if m.container == .gif { order = [.playAnywhere, .smaller] }
        else if let v = m.video, !wellPacked, ["h264", "hevc"].contains(v.codec) { order = [.container, .playAnywhere, .smaller] }
        else if plays { order = [.smaller, .trim, .gif] }
        else { order = [.playAnywhere, .smaller] }
        order += PresetKind.allCases.filter { !order.contains($0) }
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
        case .trim, .removeRange, .crop, .join: true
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
