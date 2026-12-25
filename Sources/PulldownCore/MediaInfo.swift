import Foundation

/// What ffprobe reports about a file, reduced to what Pulldown uses.
public struct MediaInfo: Codable, Equatable, Sendable {
    public struct Video: Codable, Equatable, Sendable {
        public var index: Int
        public var codec: String
        /// Size as shown, with rotation and pixel shape already applied.
        public var width: Int
        public var height: Int
        public var fps: Double
        public var bitRate: Double?
        public var pixelFormat: String
        public var isHDR: Bool
        public var squarePixels: Bool
    }
    public struct Audio: Codable, Equatable, Sendable {
        public var index: Int
        public var codec: String
        public var channels: Int
        public var sampleRate: Int
        public var bitRate: Double?
        /// More than 16 bits per sample.
        public var isDeep = false
    }
    /// A still picture.
    public struct Still: Codable, Equatable, Sendable {
        /// Nil for formats Pulldown reads but never writes, such as camera RAW.
        public var format: Container?
        public var formatName: String
        /// Size as shown, with rotation already applied.
        public var width, height: Int
        /// Whether something really is see-through, not only whether it could be.
        public var hasTransparency = false
        public var hasLocation = false
        public var isLossless = false
        /// Which picture of the file this is; icons hold several sizes.
        public var index = 0
        public var isAnimated = false
    }

    public enum Kind: String, Codable, CaseIterable, Sendable { case image, sound, video }
    public var kind: Kind { image != nil ? .image : video != nil ? .video : .sound }

    public var url: URL
    public var formats: [String]
    public var duration: Double
    public var size: Int64
    public var video: Video?
    public var audio: [Audio]
    public var textSubtitles: [Int]
    /// The stream with the cover picture of a sound file.
    public var cover: Int? = nil
    public var image: Still? = nil

    public var hasAudio: Bool { !audio.isEmpty }
    public var name: String { url.lastPathComponent }

    /// The container as one of ours, or nil for formats Pulldown reads but never writes.
    public var container: Container? {
        if let image { return image.format }
        let ext = url.pathExtension.lowercased()
        if formats.contains("gif") { return .gif }
        if formats.contains("mp4") { return video == nil ? (audio.first?.codec == "alac" ? .alac : .m4a) : video?.codec == "prores" ? .prores : ext == "mov" ? .mov : .mp4 }
        if formats.contains("matroska") { return ext == "webm" ? .webm : .mkv }
        if formats.contains("mp3") { return .mp3 }
        if formats.contains("wav") { return .wav }
        if formats.contains("flac") { return .flac }
        if formats.contains("aiff") { return .aiff }
        return nil
    }

    /// One line for the title bar and for Claude.
    public var summary: String {
        if let i = image { return [i.formatName, Format.size(i.width, i.height), Format.bytes(size)].joined(separator: " · ") }
        var parts = [Format.time(duration)]
        if let v = video { parts.append(Format.size(v.width, v.height)) }
        parts.append(Format.bytes(size))
        return parts.joined(separator: " · ")
    }

    public static func codecName(_ codec: String) -> String {
        ["h264": "H.264", "hevc": "HEVC", "av1": "AV1", "vp9": "VP9", "vp8": "VP8", "prores": "ProRes", "aac": "AAC", "opus": "Opus",
         "mp3": "MP3", "flac": "FLAC", "alac": "Apple Lossless", "vorbis": "Vorbis", "gif": "GIF", "ac3": "Dolby Digital", "eac3": "Dolby Digital Plus"][codec] ?? codec.uppercased()
    }
}

public struct ProbeError: Error, LocalizedError {
    public let errorDescription: String?
    init(_ s: String) { errorDescription = s }
}

extension MediaInfo {
    /// Formats that only point to other files. Opening one would let a file pull in others.
    static let playlists: Set<String> = ["hls", "concat", "dash", "imf", "sdp", "applehttp"]

    static func parse(_ data: Data, url: URL) throws -> MediaInfo {
        struct Root: Decodable {
            struct Side: Decodable { var rotation: Double? }
            struct Stream: Decodable {
                var index: Int
                var codec_type: String?
                var codec_name: String?
                var width, height, channels: Int?
                var pix_fmt, sample_rate, avg_frame_rate, r_frame_rate, bit_rate, duration, color_transfer, sample_aspect_ratio, sample_fmt, bits_per_raw_sample: String?
                var disposition: [String: Int]?
                var side_data_list: [Side]?
            }
            struct Fmt: Decodable { var format_name: String?; var duration: String?; var size: String? }
            var streams: [Stream]?
            var format: Fmt?
        }
        let name = url.lastPathComponent
        guard let root = try? JSONDecoder().decode(Root.self, from: data), let format = root.format else {
            throw ProbeError("Pulldown can’t read \(name).")
        }
        let formats = (format.format_name ?? "").split(separator: ",").map(String.init)
        guard playlists.isDisjoint(with: formats) else { throw ProbeError("\(name) is a playlist, not a video.") }

        func ratio(_ s: String?, _ separator: Character = "/") -> Double? {
            guard let p = s?.split(separator: separator).compactMap({ Double($0) }), p.count == 2, p[0] > 0, p[1] > 0 else { return nil }
            return p[0] / p[1]
        }
        var video: Video?
        var audio: [Audio] = []
        var subtitles: [Int] = []
        var longest = 0.0
        var cover: Int?
        for s in root.streams ?? [] {
            longest = max(longest, Double(s.duration ?? "") ?? 0)
            switch s.codec_type {
            case "video":
                // Cover art is a video stream too, but not a video.
                if s.disposition?["attached_pic"] == 1, ["mjpeg", "png"].contains(s.codec_name ?? "") { cover = cover ?? s.index }
                guard video == nil, s.disposition?["attached_pic"] != 1, let w = s.width, let h = s.height, w > 0, h > 0 else { continue }
                let turned = Int(abs(s.side_data_list?.compactMap(\.rotation).first ?? 0).rounded()) % 180 == 90
                let sar = ratio(s.sample_aspect_ratio, ":") ?? 1
                let wide = Int((Double(w) * sar).rounded())
                var fps = ratio(s.avg_frame_rate) ?? ratio(s.r_frame_rate) ?? 30
                if fps > 480 { fps = 30 }
                video = Video(index: s.index, codec: s.codec_name ?? "unknown", width: turned ? h : wide, height: turned ? wide : h, fps: fps,
                              bitRate: Double(s.bit_rate ?? ""), pixelFormat: s.pix_fmt ?? "",
                              isHDR: ["arib-std-b67", "smpte2084"].contains(s.color_transfer ?? ""), squarePixels: abs(sar - 1) < 0.001)
            case "audio":
                audio.append(Audio(index: s.index, codec: s.codec_name ?? "unknown", channels: s.channels ?? 2,
                                   sampleRate: Int(s.sample_rate ?? "") ?? 48000, bitRate: Double(s.bit_rate ?? ""),
                                   isDeep: (Int(s.bits_per_raw_sample ?? "") ?? 16) > 16 || ["pcm_f32le", "pcm_f32be", "pcm_f64le"].contains(s.codec_name ?? "")))
            case "subtitle":
                if ["subrip", "ass", "ssa", "mov_text", "webvtt", "text"].contains(s.codec_name ?? "") { subtitles.append(s.index) }
            default: break
            }
        }
        guard video != nil || !audio.isEmpty else { throw ProbeError("\(name) has no picture or sound Pulldown can read.") }
        let duration = Double(format.duration ?? "") ?? longest
        guard duration > 0.01 else { throw ProbeError("\(name) has no length, so there is nothing to convert.") }
        let size = Int64(format.size ?? "") ?? Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        return MediaInfo(url: url, formats: formats, duration: duration, size: size, video: video, audio: audio, textSubtitles: subtitles, cover: cover)
    }
}
