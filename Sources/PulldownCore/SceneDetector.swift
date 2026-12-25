import CoreGraphics
import Foundation
import Vision

/// Finds the moments where one shot changes to the next, entirely on this Mac.
///
/// ffmpeg decodes small frames. A quick comparison of colours finds the sudden changes, and Apple's
/// built-in image model (Vision feature prints, which run through Core ML) decides whether the
/// picture before and after really shows something else. That second look drops flashes and fast pans.
public enum SceneDetector {
    static let width = 160, height = 90
    static let bytes = width * height * 3

    public static func scenes(in media: MediaInfo, tools: Toolchain, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> [Double] {
        guard let v = media.video else { return [] }
        let fps = min(30, max(5, v.fps))
        let args = Arguments.base + ["-hwaccel", "videotoolbox"] + Arguments.safe + ["-i", "file:" + media.url.path, "-map", "0:\(v.index)",
            "-vf", "fps=\(Format.number(fps)),scale=\(width):\(height):flags=area", "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"]
        let finder = Finder(fps: fps, total: media.duration * fps, progress: progress)
        let result = try await ChildProcess().run(tools.ffmpeg, args, onData: { finder.feed($0) })
        try Task.checkCancellation()
        guard result.status == 0 else { throw JobError(errorDescription: "The scenes in this file couldn’t be found.") }
        return finder.finish()
    }

    private final class Finder {
        let fps: Double, total: Double
        let progress: @Sendable (Double) -> Void
        var pending = Data()
        var index = 0
        var last: (frame: Data, histogram: [Float])?
        var recent: [Float] = []
        /// A sudden change waits a few frames, so a camera flash has passed before the comparison.
        var candidate: (before: Data, index: Int)?
        var cuts: [Double] = []
        let wait = 3

        init(fps: Double, total: Double, progress: @escaping @Sendable (Double) -> Void) {
            self.fps = fps; self.total = total; self.progress = progress
        }

        func feed(_ chunk: Data) {
            pending.append(chunk)
            var offset = pending.startIndex
            while pending.endIndex - offset >= SceneDetector.bytes {
                take(Data(pending[offset..<offset + SceneDetector.bytes]))
                offset += SceneDetector.bytes
            }
            pending = Data(pending[offset...])
        }

        func take(_ frame: Data) {
            let histogram = SceneDetector.histogram(frame)
            if let c = candidate, index - c.index >= wait { settle(c, with: frame) }
            if let last {
                let change = zip(histogram, last.histogram).reduce(Float(0)) { $0 + abs($1.0 - $1.1) } / 2 + SceneDetector.difference(frame, last.frame)
                let usual = recent.isEmpty ? 0 : recent.reduce(0, +) / Float(recent.count)
                if candidate == nil, change > 0.18, change > usual * 2.5 { candidate = (last.frame, index) }
                recent.append(change)
                if recent.count > 10 { recent.removeFirst() }
            }
            last = (frame, histogram)
            index += 1
            if index % 30 == 0 { progress((Double(index) / total).clamped(0, 1)) }
        }

        func settle(_ c: (before: Data, index: Int), with after: Data) {
            candidate = nil
            let time = Double(c.index) / fps
            guard time - (cuts.last ?? 0) >= 0.4, let distance = SceneDetector.distance(c.before, after), distance > 0.35 else { return }
            cuts.append((time * 1000).rounded() / 1000)
        }

        func finish() -> [Double] {
            if let c = candidate, let last { settle(c, with: last.frame) }
            return cuts
        }
    }

    /// Share of pixels per coarse colour (4 levels per channel).
    static func histogram(_ frame: Data) -> [Float] {
        var bins = [Float](repeating: 0, count: 64)
        frame.withUnsafeBytes { p in
            for i in stride(from: 0, to: p.count, by: 3) { bins[Int(p[i] >> 6) << 4 | Int(p[i + 1] >> 6) << 2 | Int(p[i + 2] >> 6)] += 1 }
        }
        let n = Float(frame.count / 3)
        return bins.map { $0 / n }
    }

    /// Mean change per channel, 0 to 1.
    static func difference(_ a: Data, _ b: Data) -> Float {
        var sum = 0
        a.withUnsafeBytes { p in b.withUnsafeBytes { q in for i in 0..<p.count { sum += abs(Int(p[i]) - Int(q[i])) } } }
        return Float(sum) / Float(a.count * 255)
    }

    static func distance(_ a: Data, _ b: Data) -> Float? {
        guard let x = print(a), let y = print(b) else { return nil }
        var d: Float = 0
        do { try x.computeDistance(&d, to: y) } catch { return nil }
        return d
    }

    private static func print(_ frame: Data) -> VNFeaturePrintObservation? {
        guard let provider = CGDataProvider(data: frame as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: width * 3,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: [], provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return request.results?.first
    }
}
