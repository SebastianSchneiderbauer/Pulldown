import AppKit
import Observation
import PulldownCore
import SwiftUI

/// A file that is open in the window, with everything known about it.
@MainActor @Observable
final class OpenFile: Identifiable {
    nonisolated let id: String
    let media: MediaInfo
    var frames: [NSImage?]
    var waveform: [Float] = []
    var poster: NSImage?
    /// A small copy of an image, for the row of files and until the large one is there.
    var thumbnail: NSImage?
    /// The image with the chosen changes, such as a crop.
    private(set) var changed: NSImage?
    @ObservationIgnored private var picture: CGImage?
    @ObservationIgnored private var pictureTask: Task<Void, Never>?
    @ObservationIgnored private var ops: [PictureOp] = []
    @ObservationIgnored private var tools: Toolchain?
    /// What AVKit plays: the original or a preview copy. Nil until it is ready.
    var playable: URL?
    var preparing = 0.0
    var previewProblem: String?
    var trim: TimeSpan
    var scenes: [Double]?
    var searchingScenes: Double?
    /// Where a fast trim really starts.
    var keyframe: Double?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var keyframeTask: Task<Void, Never>?

    static let frameCount = 16

    init(id: String, media: MediaInfo, poster: NSImage?) {
        self.id = id
        self.media = media
        self.poster = poster
        trim = TimeSpan(0, media.duration)
        frames = Array(repeating: nil, count: media.video == nil ? 0 : Self.frameCount)
    }

    var isTrimmed: Bool { trim.start > 0.001 || trim.end < media.duration - 0.001 }

    static func image(_ c: CGImage) -> NSImage { NSImage(cgImage: c, size: NSSize(width: c.width, height: c.height)) }
    var icon: NSImage? { thumbnail ?? poster }

    /// Loads the image at screen size. Only the one on screen is kept that large.
    func showPicture() {
        guard media.image != nil, picture == nil else { return }
        pictureTask?.cancel()
        pictureTask = Task { [weak self, media] in
            let loaded = await Stills.preview(media, side: 2400)
            guard let self, let loaded, !Task.isCancelled else { return }
            picture = loaded
            withAnimation(Motion.crossfade) { self.poster = Self.image(loaded) }
            apply(ops, tools)
        }
    }

    func hidePicture() {
        guard media.image != nil else { return }
        pictureTask?.cancel()
        picture = nil; poster = nil; changed = nil; ops = []
    }

    /// Shows the image as it will come out. The old picture stays until the new one is ready.
    func apply(_ new: [PictureOp], _ tools: Toolchain?) {
        ops = new
        self.tools = tools
        guard let picture else { return }
        pictureTask?.cancel()
        // A resize alone looks the same.
        let visible = new.contains { if case .scale = $0 { false } else { true } }
        if !visible { withAnimation(Motion.crossfade) { changed = nil }; return }
        pictureTask = Task { [weak self, media] in
            guard let out = await Stills.preview(picture, of: media, applying: new, tools: tools), !Task.isCancelled else { return }
            withAnimation(Motion.crossfade) { self?.changed = Self.image(out) }
        }
    }

    func load(_ tools: Toolchain) {
        guard media.image == nil else { return }
        tasks.append(Task { [weak self, media] in
            do {
                let url = try await tools.playable(media) { p in Task { @MainActor in self?.preparing = p } }
                self?.playable = url
            } catch is CancellationError {} catch { self?.previewProblem = error.localizedDescription }
        })
        if media.video == nil {
            tasks.append(Task { [weak self, media] in
                let wave = await tools.waveform(media, buckets: 160)
                animate(.base) { self?.waveform = wave }
            })
            return
        }
        // Four at a time, from coarse to fine, so the strip reads as a whole early on.
        let n = Self.frameCount
        let order = (0..<n).sorted { ($0 % 4 == 0 ? 0 : $0 % 2 == 0 ? 1 : 2, $0) < ($1 % 4 == 0 ? 0 : $1 % 2 == 0 ? 1 : 2, $1) }
        for lane in 0..<4 {
            tasks.append(Task { [weak self, media] in
                for i in stride(from: lane, to: n, by: 4).map({ order[$0] }) {
                    if Task.isCancelled { return }
                    let data = await tools.frame(media, at: (Double(i) + 0.5) / Double(n) * media.duration, height: 124)
                    guard let image = data.flatMap(NSImage.init(data:)) else { continue }
                    animate(.base) { self?.frames[i] = image }
                }
            })
        }
    }

    func findScenes(_ tools: Toolchain) {
        guard media.video != nil, searchingScenes == nil, scenes == nil else { return }
        searchingScenes = 0
        tasks.append(Task { [weak self, media] in
            let found = try? await SceneDetector.scenes(in: media, tools: tools) { p in Task { @MainActor in if self?.searchingScenes != nil { self?.searchingScenes = p } } }
            animate(.base) { self?.searchingScenes = nil; self?.scenes = found }
        })
    }

    func updateKeyframe(_ tools: Toolchain) {
        keyframeTask?.cancel()
        let start = trim.start
        guard media.video != nil, start > 0 else { keyframe = nil; return }
        keyframeTask = Task { [weak self, media] in
            try? await Task.sleep(for: .milliseconds(120))
            if Task.isCancelled { return }
            let k = await tools.keyframe(media, before: start)
            if !Task.isCancelled { self?.keyframe = k }
        }
    }

    func close() { pictureTask?.cancel(); tasks.forEach { $0.cancel() }; keyframeTask?.cancel() }

    /// How Claude hears about this file. The video itself is never part of it.
    func details(current: Bool) -> String {
        var parts = ["\(id): \"\(media.name.replacingOccurrences(of: "\n", with: " "))\"" + (current ? " (current)" : "")]
        if let i = media.image {
            parts += ["\(i.formatName) image", "\(i.width) × \(i.height)\(i.width < i.height ? " portrait" : "")"]
            if i.hasTransparency { parts.append("has see-through areas") }
            if i.hasLocation { parts.append("contains its location") }
            return (parts + [Format.bytes(media.size)]).joined(separator: ", ") + "."
        }
        parts.append("\(Format.number(media.duration)) s")
        if let c = media.container { parts.append(c.title) }
        if let v = media.video {
            parts.append("\(MediaInfo.codecName(v.codec)) \(v.width) × \(v.height)\(v.width < v.height ? " portrait" : "")\(v.isHDR ? " HDR" : "")")
            parts.append("\(Format.number(v.fps, places: 2)) fps")
        } else { parts.append("no picture") }
        parts.append(media.audio.first.map { "sound \(MediaInfo.codecName($0.codec)) \($0.channels == 1 ? "mono" : $0.channels == 2 ? "stereo" : "\($0.channels) channels")" } ?? "no sound")
        parts.append(Format.bytes(media.size))
        var text = parts.joined(separator: ", ") + "."
        if let scenes, media.video != nil {
            text += scenes.isEmpty ? " No shot changes found." : " Shot changes at: " + scenes.prefix(80).map { Format.number($0, places: 2) }.joined(separator: ", ")
        }
        return text
    }
}
