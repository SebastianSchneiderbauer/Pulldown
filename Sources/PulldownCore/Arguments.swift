import Foundation

/// Turns a checked plan into ffmpeg arguments. Nothing else in Pulldown writes them, and they
/// always go to the process as a list, never through a shell.
public enum Arguments {
    public static let base = ["-hide_banner", "-nostdin", "-y", "-loglevel", "warning"]
    /// ffmpeg may only touch the files it is given.
    static let safe = ["-protocol_whitelist", "file,pipe"]

    static func input(_ url: URL, _ span: TimeSpan? = nil) -> [String] {
        var a = safe
        if let span {
            if span.start > 0 { a += ["-ss", Format.number(span.start)] }
            a += ["-t", Format.number(span.length)]
        }
        return a + ["-i", "file:" + url.path]
    }

    public static func build(_ p: CheckedPlan, output: URL, rateScale: Double = 1) -> [String] {
        var args = base
        let whole = p.kept.count == 1 && p.kept[0].start == 0 && abs(p.kept[0].end - p.input.duration) < 0.001
        let tonemap = p.keepsVideo && !p.copiesVideo && p.input.video?.isHDR == true && p.standardColour
        if tonemap { args += ["-init_hw_device", "videotoolbox=vt", "-filter_hw_device", "vt"] }

        for span in p.kept { args += input(p.input.url, whole ? nil : span) }
        for file in p.joined { args += input(file.url) }
        // The cover comes from an input of its own, so a trim can't lose it.
        let cover = p.container.isAudio && p.container != .wav && p.input.video == nil && !p.stripsMetadata ? p.input.cover : nil
        if cover != nil { args += input(p.input.url) }

        let simple = p.kept.count == 1 && p.joined.isEmpty
        var graph: [String] = []
        var maps: [String] = []

        if p.keepsVideo {
            if p.copiesVideo { maps += ["-map", "0:\(p.input.video!.index)"] }
            else { graph += video(p, tonemap: tonemap); maps += ["-map", "[v]"] }
        }
        if p.keepsAudio {
            if p.copiesAudio { maps += p.input.audio.flatMap { ["-map", "0:\($0.index)"] } }
            else { graph += audio(p); maps += ["-map", "[a]"] }
        }
        // Subtitles only survive when the timeline is untouched.
        let subtitles = p.copiesVideo && whole && simple && !p.input.textSubtitles.isEmpty && ![.gif, .prores].contains(p.container)
        if subtitles { maps += p.input.textSubtitles.flatMap { ["-map", "0:\($0)"] } }

        if !graph.isEmpty { args += ["-filter_complex", graph.joined(separator: ";")] }
        if let cover { maps += ["-map", "\(p.kept.count + p.joined.count):\(cover)"] }
        args += maps
        if cover != nil { args += ["-c:v", "copy", "-disposition:v:0", "attached_pic"] }

        if let frames = p.frames {
            // One frame goes through the image engine afterwards, so it can become any format.
            if frames == .one { return args + ["-frames:v", "1", "-c:v", "png", "-update", "1", "-f", "image2", "file:" + output.path] }
            let encoder: [String] = switch p.container {
            case .png: ["-c:v", "png"]
            case .webp: ["-c:v", "libwebp", "-quality", "88"]
            default: ["-c:v", "mjpeg", "-q:v", "2"]
            }
            let name = output.appendingPathComponent("frame ").path.replacingOccurrences(of: "%", with: "%%") + "%05d." + p.container.ext
            return args + encoder + (p.fps == nil ? ["-fps_mode", "passthrough"] : []) + ["-progress", "pipe:1", "-nostats", "-f", "image2", "file:" + name]
        }
        if p.keepsVideo, !p.isGIF {
            if p.copiesVideo {
                args += ["-c:v", "copy"]
                if p.input.video?.codec == "hevc", p.container != .mkv { args += ["-tag:v", "hvc1"] }
            } else if p.codec == .vp9 || p.codec == .prores {
                args += encoder(p.codec, rate: p.videoBitRate * rateScale, quality: p.proresProfile)
            } else if p.useX264 {
                args += ["-c:v", "libx264", "-crf", "20", "-preset", "slow", "-pix_fmt", "yuv420p"]
            } else {
                let rate = p.videoBitRate * rateScale
                args += ["-c:v", p.codec == .hevc ? "hevc_videotoolbox" : "h264_videotoolbox", "-b:v", String(Int(rate)),
                         "-maxrate", String(Int(rate * (p.limitBytes == nil ? 2 : 1.3))), "-bufsize", String(Int(rate * 2)), "-allow_sw", "1"]
                if p.codec == .hevc, p.container != .mkv { args += ["-tag:v", "hvc1"] }
                if p.codec == .hevc, p.input.video?.isHDR == true, !p.standardColour { args += ["-profile:v", "main10"] }
            }
            if !p.copiesVideo, let fps = p.fps { args += ["-r", Format.number(fps)] }
        }
        if p.keepsAudio {
            if p.copiesAudio { args += ["-c:a", "copy"] }
            else {
                switch p.container {
                case .mp3: args += ["-c:a", "libmp3lame", "-b:a", String(Int(p.audioBitRate))]
                case .wav, .aiff:
                    args += ["-c:a", (p.deepSound ? "pcm_s24" : "pcm_s16") + (p.container == .wav ? "le" : "be")]
                case .flac: args += ["-c:a", "flac", "-sample_fmt", p.deepSound ? "s32" : "s16"]
                case .alac: args += ["-c:a", "alac", "-sample_fmt", p.deepSound ? "s32p" : "s16p"]
                case .prores: args += ["-c:a", p.deepSound ? "pcm_s24le" : "pcm_s16le"]
                case .webm:
                    args += ["-c:a", "libopus", "-ar", "48000", "-b:a", String(Int(p.audioBitRate))]
                    if (p.input.audio.first?.channels ?? 2) > 2 { args += ["-ac", "2"] }
                default: args += ["-c:a", "aac", "-b:a", String(Int(p.audioBitRate))]
                }
            }
        }
        if subtitles { args += ["-c:s", p.container == .mkv ? (p.input.container == .mkv ? "copy" : "srt") : p.container == .webm ? "webvtt" : "mov_text"] }
        if p.isGIF { args += ["-loop", "0"] }
        if [.mp4, .mov, .prores, .m4a, .alac].contains(p.container) { args += ["-movflags", "+faststart"] }
        if p.isCopy { args += ["-avoid_negative_ts", "make_zero"] }
        // Ogg files keep their titles in the sound stream.
        args += ["-map_metadata", p.stripsMetadata ? "-1" : p.input.formats.contains("ogg") ? "0:s:\(p.input.audio.first?.index ?? 0)" : "0"]
        if p.container == .aiff { args += ["-write_id3v2", "1"] }
        // Chapters would point at the wrong times after a cut.
        args += ["-map_chapters", whole && simple && p.speed == 1 ? "0" : "-1"]
        args += ["-progress", "pipe:1", "-nostats", "-f", muxer(p.container), "file:" + output.path]
        return args
    }

    static func muxer(_ c: Container) -> String {
        switch c {
        case .mkv: "matroska"
        case .m4a, .alac: "ipod"
        case .prores: "mov"
        default: c.rawValue
        }
    }

    /// The encoders Apple has no hardware for, or not on every Mac.
    static func encoder(_ codec: VideoCodec, rate: Double, quality: Int = 2) -> [String] {
        if codec == .prores { return ["-c:v", "prores_ks", "-profile:v", String(quality), "-vendor", "apl0"] }
        return ["-c:v", "libvpx-vp9", "-b:v", String(Int(rate)), "-maxrate", String(Int(rate * 1.5)), "-bufsize", String(Int(rate * 2)),
                "-deadline", "good", "-cpu-used", "5", "-row-mt", "1", "-tile-columns", "2", "-g", "240"]
    }

    private static func video(_ p: CheckedPlan, tonemap: Bool) -> [String] {
        let sources = p.kept.map { _ in p.input } + p.joined
        var graph: [String] = []
        let single = sources.count == 1
        // Joined files take on the first file's size and frame rate.
        let base = p.input.video!
        for (i, file) in sources.enumerated() {
            let v = file.video!
            var f = ["setpts=PTS-STARTPTS"]
            if !v.squarePixels { f += ["scale=\(v.width):\(v.height)", "setsar=1"] }
            if v.isHDR, p.standardColour {
                f += ["format=p010", "hwupload", "scale_vt=color_matrix=bt709:color_primaries=bt709:color_transfer=bt709", "hwdownload", "format=p010"]
            }
            if !p.joined.isEmpty {
                let w = base.width / 2 * 2, h = base.height / 2 * 2
                f += ["fps=\(Format.number(base.fps))", "scale=\(w):\(h):force_original_aspect_ratio=decrease:force_divisible_by=2",
                      "pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2", "setsar=1", "format=yuv420p"]
            }
            graph.append("[\(i):\(v.index)]" + f.joined(separator: ",") + (single ? "[vc]" : "[v\(i)]"))
        }
        if !single { graph.append(sources.indices.map { "[v\($0)]" }.joined() + "concat=n=\(sources.count):v=1:a=0[vc]") }

        var f: [String] = []
        var size = (base.width, base.height)
        for op in p.picture {
            switch op {
            case let .scale(w, h): f.append("scale=\(w):\(h):flags=lanczos")
            case let .crop(x, y, w, h): f.append("crop=\(w):\(h):\(x):\(y)")
            case let .rotate(d): f.append(d == 90 ? "transpose=clock" : d == 270 ? "transpose=cclock" : "hflip,vflip")
            case let .flip(vertical): f.append(vertical ? "vflip" : "hflip")
            case let .effect(e): f += EffectCatalogue.filters(e, .init(width: size.0, height: size.1))
            }
            size = after(op, size)
        }
        if p.reversed { f += ["format=yuv420p", "reverse"] }
        if p.speed != 1 { f.append("setpts=PTS/\(Format.number(p.speed, places: 6))") }
        // It needs the pictures that follow, so without a longer last one the end would be lost.
        if let fps = p.smoothFPS { f += ["tpad=stop_mode=clone:stop_duration=2"] + EffectCatalogue.filters(CheckedEffect(effect: Effect(EffectCatalogue.smooth, ["fps": .number(fps)]))) + ["trim=duration=\(Format.number(p.duration))"] }
        if p.fadeIn > 0 { f.append("fade=t=in:st=0:d=\(Format.number(p.fadeIn))") }
        if p.fadeOut > 0 { f.append("fade=t=out:st=\(Format.number(max(0, p.duration - p.fadeOut))):d=\(Format.number(p.fadeOut))") }

        if let frames = p.frames {
            if frames == .all, let fps = p.fps { f.append("fps=\(Format.number(fps))") }
            // JPEG and WebP always use the older colour matrix, whatever the video had.
            let colours = frames == .all && p.container == .jpeg ? ":out_color_matrix=bt601:out_range=pc" : frames == .all && p.container == .webp ? ":out_color_matrix=bt601:out_range=tv" : ""
            f += ["scale=\(p.width):\(p.height)" + colours, "setsar=1", "format=\(colours.isEmpty ? "rgb24" : p.container == .jpeg ? "yuvj420p" : "yuv420p")"]
            graph.append("[vc]" + f.joined(separator: ",") + "[v]")
        } else if p.isGIF {
            f += ["fps=\(Format.number(p.fps ?? 12))", "scale=\(p.width):\(p.height):flags=lanczos", "setsar=1", "split[g0][g1]"]
            graph.append("[vc]" + f.joined(separator: ","))
            graph.append("[g0]palettegen=stats_mode=diff[pal]")
            graph.append("[g1][pal]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle[v]")
        } else {
            let hdr = p.input.video?.isHDR == true && p.codec == .hevc && p.joined.isEmpty && !p.standardColour
            f += ["scale=\(p.width):\(p.height)", "setsar=1", "format=\(p.codec == .prores ? "yuv422p10le" : hdr ? "p010le" : "yuv420p")"]
            graph.append("[vc]" + f.joined(separator: ",") + "[v]")
        }
        return graph
    }

    /// The picture's size after an operation.
    static func after(_ op: PictureOp, _ s: (Int, Int)) -> (Int, Int) {
        switch op {
        case let .scale(w, h), let .crop(_, _, w, h): (w, h)
        case let .rotate(d): d % 180 == 90 ? (s.1, s.0) : s
        case .flip, .effect: s
        }
    }

    private static func audio(_ p: CheckedPlan) -> [String] {
        let sources = p.kept.map { (p.input, $0.length) } + p.joined.map { ($0, $0.duration) }
        let single = sources.count == 1
        var graph: [String] = []
        for (i, (file, length)) in sources.enumerated() {
            let out = single ? "[ac]" : "[a\(i)]"
            // Every part gets exactly its own length, so picture and sound stay together across cuts.
            let fit = single ? "" : ",aresample=48000,aformat=channel_layouts=stereo,apad,atrim=duration=\(Format.number(length))"
            if let a = file.audio.first { graph.append("[\(i):\(a.index)]asetpts=PTS-STARTPTS\(fit)\(out)") }
            else { graph.append("anullsrc=r=48000:cl=stereo,atrim=duration=\(Format.number(length))\(out)") }
        }
        if !single { graph.append(sources.indices.map { "[a\($0)]" }.joined() + "concat=n=\(sources.count):v=0:a=1[ac]") }
        var f: [String] = []
        for e in p.sounds { f += EffectCatalogue.filters(e) }
        if p.reversed { f.append("areverse") }
        // An echo rings on after the end, but the picture doesn't.
        if !p.sounds.isEmpty, p.keepsVideo { f.append("atrim=duration=\(Format.number(p.duration * p.speed))") }
        if p.speed != 1 { f += tempo(p.speed) }
        if p.volume != 1 { f.append("volume=\(Format.number(p.volume))") }
        if p.fadeIn > 0 { f.append("afade=t=in:st=0:d=\(Format.number(p.fadeIn))") }
        if p.fadeOut > 0 { f.append("afade=t=out:st=\(Format.number(max(0, p.duration - p.fadeOut))):d=\(Format.number(p.fadeOut))") }
        graph.append("[ac]" + (f.isEmpty ? "anull" : f.joined(separator: ",")) + "[a]")
        return graph
    }

    /// One `atempo` handles 0.5 to 2 cleanly, so larger changes are chained.
    static func tempo(_ speed: Double) -> [String] {
        var left = speed, out: [String] = []
        while left > 2 { out.append("atempo=2"); left /= 2 }
        while left < 0.5 { out.append("atempo=0.5"); left /= 0.5 }
        out.append("atempo=\(Format.number(left, places: 6))")
        return out
    }

    /// A command a person can paste into Terminal.
    public static func shellCommand(_ p: CheckedPlan, output: URL) -> String {
        var a = build(p, output: output)
        for flag in ["-progress", "-loglevel", "-protocol_whitelist"] {
            while let i = a.firstIndex(of: flag) { a.removeSubrange(i...i + 1) }
        }
        a.removeAll { ["-nostats", "-nostdin", "-hide_banner", "-y"].contains($0) }
        return (["ffmpeg"] + a).map { s in
            s.range(of: "^[A-Za-z0-9_./:=+-]+$", options: .regularExpression) != nil ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }
}

extension CheckedPlan {
    var deepSound: Bool { input.audio.first?.isDeep ?? false }
    /// LT, standard or HQ.
    var proresProfile: Int {
        for case let .encode(e) in plan.steps { switch e.quality { case .low?: return 1; case .high?, .best?: return 3; default: return 2 } }
        return 2
    }
}
