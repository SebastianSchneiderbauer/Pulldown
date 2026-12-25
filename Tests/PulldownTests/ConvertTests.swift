import Foundation
import ImageIO
import Testing
@testable import PulldownCore

/// Converting between formats: images with ImageIO, sound and video with the real ffmpeg.
@Suite(.serialized) struct ConvertTests {
    static let tools = Fixtures.tools

    /// A picture with red top left, green top right, blue bottom left and white bottom right.
    static func corners(_ w: Int = 400, _ h: Int = 300, alpha: Bool = false) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let parts: [(CGFloat, CGFloat, [CGFloat])] = [(0, 1, [1, 0, 0]), (1, 1, [0, 1, 0]), (0, 0, [0, 0, 1]), (1, 0, [1, 1, 1])]
        for (x, y, k) in parts where !(alpha && k == [1, 1, 1]) {
            c.setFillColor(red: k[0], green: k[1], blue: k[2], alpha: 1)
            c.fill(CGRect(x: x * CGFloat(w) / 2, y: y * CGFloat(h) / 2, width: CGFloat(w) / 2, height: CGFloat(h) / 2))
        }
        return c.makeImage()!
    }

    static func write(_ image: CGImage, _ name: String, _ type: String, _ props: [CFString: Any] = [:]) throws -> URL {
        let dir = Fixtures.folder.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        let d = try #require(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
        CGImageDestinationAddImage(d, image, props as CFDictionary)
        #expect(CGImageDestinationFinalize(d))
        return url
    }

    /// A phone photo: stored sideways, with place and camera.
    static func photo() throws -> URL {
        try write(corners(), "photo.jpg", "public.jpeg", [
            kCGImagePropertyOrientation: 6, kCGImageDestinationLossyCompressionQuality: 0.95,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 48.2, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 16.4, kCGImagePropertyGPSLongitudeRef: "E"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Camera", kCGImagePropertyTIFFModel: "One"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:01:02 03:04:05"]])
    }
    static func seeThrough() throws -> URL { try write(corners(alpha: true), "logo.png", "public.png") }
    static func noisy() async throws -> URL {
        try await Fixtures.make("noisy.png", ["-f", "lavfi", "-i", "testsrc2=size=1200x800,noise=alls=40:allf=t", "-frames:v", "1"])
    }

    static func run(_ steps: [Step], _ c: Container? = nil, on url: URL, others: [URL] = []) async throws -> (CheckedPlan, URL) {
        var files = ["file_1": try await tools.probe(url)]
        for (i, o) in others.enumerated() { files["file_\(i + 2)"] = try await tools.probe(o) }
        let checked = try PlanCheck.check(EditPlan(input: "file_1", steps: steps, container: c), files: files)
        return (checked, try await Runner.run(checked, tools: tools))
    }

    /// The colour in a corner, as red, green, blue and alpha.
    static func colour(_ url: URL, right: Bool, bottom: Bool) async throws -> [Int] {
        let m = try await tools.probe(url)
        let image = try Stills.load(m)
        let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let x = image.width * (right ? 7 : 1) / 8, y = image.height * (bottom ? 7 : 1) / 8
        c.draw(try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))), in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (0..<4).map { Int(c.data!.load(fromByteOffset: $0, as: UInt8.self)) }
    }
    static func properties(_ url: URL) -> [CFString: Any] {
        CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil) as! [CFString: Any]
    }

    @Test func readsImages() async throws {
        let photo = try await Self.tools.probe(Self.photo())
        #expect(photo.kind == .image && photo.image?.width == 300 && photo.image?.height == 400 && photo.image?.hasLocation == true && photo.container == .jpeg)
        let logo = try await Self.tools.probe(Self.seeThrough())
        #expect(logo.image?.hasTransparency == true && logo.image?.isLossless == true)
        // An unused transparency channel doesn't count, and moving GIFs are videos.
        #expect(try await Self.tools.probe(Self.write(Self.corners(), "full.png", "public.png")).image?.hasTransparency == false)
        let gif = try await Fixtures.make("loop.gif", Fixtures.picture + ["-t", "1", "-r", "5"])
        #expect(try await Self.tools.probe(gif).kind == .video)
        #expect(try await Self.tools.probe(Fixtures.video()).kind == .video)
    }

    /// Every image format from every image format: right size, right way up, right colours.
    @Test(arguments: Stills.formats) func imageMatrix(to target: Container) async throws {
        var sources = [try Self.photo(), try Self.seeThrough()]
        for c in Stills.formats where c != .pdf && c != .ico && c != target && c != .png {
            sources.append(try await Self.run([], c, on: Self.write(Self.corners(), "from-\(c.rawValue).png", "public.png")).1)
        }
        for url in sources {
            let m = try await Self.tools.probe(url)
            guard let source = m.image, source.format != target else { continue }
            let (p, out) = try await Self.run([], target, on: url)
            #expect(out.pathExtension == target.ext && Fixtures.leftovers(beside: url).isEmpty)
            if target == .pdf {
                let page = try #require(CGPDFDocument(out as CFURL)?.page(at: 1)?.getBoxRect(.mediaBox))
                #expect(Int(page.width) == source.width / 2 && Int(page.height) == source.height / 2, "\(m.name)")
                continue
            }
            let r = try #require(try await Self.tools.probe(out).image, "\(m.name) → \(target)")
            #expect(r.format == target, "\(m.name) → \(target): \(r.formatName)")
            if target != .ico { #expect(r.width == source.width && r.height == source.height, "\(m.name) → \(target)") } else { #expect(r.width == 256); continue }
            // The phone photo was turned right, so its red corner is top right.
            let sideways = m.name == "photo.jpg"
            let red = try await Self.colour(out, right: sideways, bottom: false)
            #expect(red[0] > 200 && red[1] < 80 && red[2] < 80, "\(m.name) → \(target): \(red)")
            if m.name == "logo.png" {
                let empty = try await Self.colour(out, right: true, bottom: true)
                #expect(target.holdsTransparency ? empty[3] < 20 : empty[0] > 240 && empty[2] > 240, "\(target): \(empty)")
                #expect(p.notes.isEmpty == target.holdsTransparency)
            }
        }
    }

    @Test func keepsOrRemovesDetails() async throws {
        let url = try Self.photo()
        for c in [Container.heic, .png, .tiff] {
            let p = Self.properties(try await Self.run([], c, on: url).1)
            #expect(p[kCGImagePropertyGPSDictionary] != nil && (p[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] as? String == "Camera", "\(c)")
        }
        let (_, clean) = try await Self.run([.removeMetadata], on: url)
        #expect(!Stills.isPersonal(Self.properties(clean)) && clean.lastPathComponent == "photo (clean).jpg")
        let raw = try Data(contentsOf: clean)
        #expect(raw.range(of: Data("Camera".utf8)) == nil && raw.range(of: Data("2026:01:02".utf8)) == nil)
        let m = try await Self.tools.probe(clean)
        #expect(m.image?.width == 300 && m.image?.height == 400 && m.image?.hasLocation == false)
        let red = try await Self.colour(clean, right: true, bottom: false)
        #expect(red[0] > 200 && red[1] < 80)
        #expect(!Stills.isPersonal(Self.properties(try await Self.run([.removeMetadata, .scale(width: 100, height: nil)], .heic, on: url).1)))
        #expect(!Stills.isPersonal(Self.properties(try await Self.run([.removeMetadata], on: Self.run([], .heic, on: url).1).1)))
        // The profile is part of the picture, not a detail.
        #expect(try Stills.load(m).colorSpace?.name == CGColorSpace.displayP3)
    }

    @Test func changesPictures() async throws {
        let url = try Self.write(Self.corners(), "sign.png", "public.png")
        let (_, out) = try await Self.run([.rotate(degrees: 90, flip: nil), .crop(x: 0, y: 0, width: 300, height: 301), .scale(width: 101, height: nil)], on: url)
        let r = try await Self.tools.probe(out)
        #expect(r.image?.width == 101 && r.image?.height == 101)
        let red = try await Self.colour(out, right: true, bottom: false)
        #expect(red[0] > 200 && red[1] < 80)
        let left = try await Self.colour(Self.run([.rotate(degrees: 270, flip: nil)], on: url).1, right: false, bottom: true)
        #expect(left[0] > 200 && left[1] < 80)
        let over = try await Self.colour(Self.run([.rotate(degrees: 180, flip: "horizontal")], on: url).1, right: false, bottom: true)
        #expect(over[0] > 200 && over[1] < 80)
    }

    @Test func smallerAndLimits() async throws {
        let png = try await Self.noisy()
        let jpeg = try await Self.run([.encode(.init(quality: .best))], .jpeg, on: png).1
        for (kb, c) in [(200, Container.jpeg), (40, .webp), (30, .heic), (5, .jpeg)] {
            let out = try await Self.run([.encode(.init(targetMB: Double(kb) / 1000))], c, on: png).1
            let size = try await Self.tools.probe(out).size
            #expect(size <= kb * 1000 && size > kb * 300, "\(c) \(size)")
        }
        let before = try await Self.tools.probe(jpeg)
        let plan = Presets.plan(.smaller, PresetOptions(), input: "f", media: before)
        let after = try await Self.tools.probe(Runner.run(PlanCheck.check(plan, files: ["f": before]), tools: Self.tools))
        #expect(after.size < before.size * 6 / 10 && after.image?.width == before.image?.width)
        #expect(throws: PlanError.self) { try PlanCheck.check(EditPlan(input: "f", steps: [.encode(.init(targetMB: 0.1))], container: .png), files: ["f": before]) }
    }

    @Test func imagePresets() async throws {
        let sources = [try Self.photo(), try Self.seeThrough()], other = try Self.seeThrough()
        for url in sources {
            let files = ["f": try await Self.tools.probe(url), "g": try await Self.tools.probe(other)]
            var o = PresetOptions()
            o.resize = 0.5; o.degrees = 90; o.shape = .square; o.slideSeconds = 1; o.imageLimitMB = 0.02
            for kind in PresetKind.fitting(.image) {
                let plan = Presets.plan(kind, o, input: "f", media: files["f"]!, others: kind.combines ? ["g"] : [])
                let checked = try PlanCheck.check(plan, files: files)
                let out = try await Runner.run(checked, tools: Self.tools)
                switch kind {
                case .pdf: #expect(CGPDFDocument(out as CFURL)?.numberOfPages == 2)
                case .slideshow:
                    let v = try await Self.tools.probe(out)
                    #expect(abs(v.duration - 2) < 0.1 && v.video?.codec == "h264", "\(v.duration)")
                default:
                    let r = try #require(try await Self.tools.probe(out).image, "\(kind)")
                    #expect(r.width == checked.width && r.height == checked.height, "\(kind)")
                }
                #expect(Fixtures.leftovers(beside: url).isEmpty)
            }
        }
    }

    @Test func slideshowsHoldEveryImage() async throws {
        let a = try Self.photo(), b = try Self.write(Self.corners(), "two.png", "public.png")
        for c in [Container.mov, .webm] {
            let (_, out) = try await Self.run([.slideshow(seconds: 1.5), .join(files: ["file_2", "file_3"])], c, on: a, others: [b, a])
            #expect(abs(try await Self.tools.probe(out).duration - 4.5) < 0.15, "\(c)")
        }
    }

    @Test func framesBecomeImages() async throws {
        let url = try await Fixtures.video("50%d off.mp4", seconds: 4)
        let (p, folder) = try await Self.run([.frames(fps: 2), .trim(start: 1, end: 3, mode: .exact)], .jpeg, on: url)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names.count == 4 && names[0] == "frame 00001.jpg" && folder.lastPathComponent == "50%d off (frames)" && !p.keepsAudio, "\(names)")
        #expect(try await FileManager.default.contentsOfDirectory(atPath: Self.run([.frames(fps: nil), .trim(start: nil, end: 1, mode: .exact)], .webp, on: url).1.path).count == 30)
        for (at, c) in [(0.0, Container.png), (2.5, .jpeg), (4, .heic), (4, .webp), (1, .pdf)] {
            let out = try await Self.run([.frame(at: at)], c, on: url).1
            #expect(out.lastPathComponent == "50%d off (frame).\(c.ext)")
            if c != .pdf { #expect(try await Self.tools.probe(out).image?.width == 640) }
        }
        #expect(Fixtures.leftovers(beside: url).isEmpty)
    }

    /// Every sound and video format from the usual sources.
    @Test(arguments: Container.sounds + Container.videos) func soundAndVideoMatrix(to target: Container) async throws {
        var sources = [try await Fixtures.make("clip.mkv", Fixtures.picture + Fixtures.sound + ["-t", "2"] + Fixtures.h264 + ["-c:a", "aac"]),
                       try await Fixtures.make("web.webm", Fixtures.picture + Fixtures.sound + ["-t", "2", "-c:v", "libvpx-vp9", "-b:v", "500k", "-cpu-used", "8", "-deadline", "realtime", "-c:a", "libopus"]),
                       try await Fixtures.make("cam.mov", Fixtures.picture + Fixtures.sound + ["-t", "2", "-c:v", "prores_ks", "-c:a", "pcm_s24le"])]
        if target.isAudio {
            sources += [try await Fixtures.make("a.mp3", Fixtures.sound + ["-t", "2"]), try await Fixtures.make("b.flac", Fixtures.sound + ["-t", "2"]),
                        try await Fixtures.make("c.wav", Fixtures.sound + ["-t", "2"]), try await Fixtures.make("d.m4a", Fixtures.sound + ["-t", "2", "-c:a", "alac"])]
        }
        for url in sources {
            let m = try await Self.tools.probe(url)
            if Presets.problem(target, m) != nil { continue }
            let checked = try PlanCheck.check(Presets.convert(to: target, PresetOptions(), input: "f", media: m), files: ["f": m])
            let file = try await Runner.run(checked, tools: Self.tools), out = try await Self.tools.probe(file)
            #expect(out.container == target && file.pathExtension == target.ext, "\(m.name) → \(target): \(out.formats)")
            #expect(abs(out.duration - 2) < 0.2 && out.hasAudio == (target != .gif) && (out.video == nil) == target.isAudio, "\(m.name) → \(target)")
            if m.name == "clip.mkv", [.mp4, .mov].contains(target) { #expect(checked.isCopy) }
            if m.name == "web.webm", target == .mp4 { #expect(out.video?.codec == "h264") }
            if m.name == "cam.mov", target == .flac { #expect(out.audio.first?.isDeep == true) }
        }
    }

    @Test func soundKeepsTitleAndCover() async throws {
        let cover = try Self.write(Self.corners(), "cover.jpg", "public.jpeg")
        let song = try await Fixtures.make("song.mp3", Fixtures.sound + ["-i", cover.path, "-map", "0", "-map", "1", "-t", "3", "-c:v", "copy", "-disposition:v", "attached_pic", "-metadata", "title=Hello", "-metadata", "artist=World"])
        #expect(try await Self.tools.probe(song).cover != nil)
        for c in [Container.m4a, .flac, .alac, .aiff] {
            for trim in [nil, TimeSpan(1, 3)] {
                let m = try await Self.tools.probe(song)
                let plan = Presets.convert(to: c, PresetOptions(), input: "f", media: m, trim: trim)
                let out = try await Runner.run(PlanCheck.check(plan, files: ["f": m]), tools: Self.tools)
                #expect(try await Self.tools.probe(out).cover != nil, "\(c) \(trim != nil)")
                let tags = try await ChildProcess().run(Self.tools.ffprobe, ["-v", "error", "-show_entries", "format_tags=title,artist", "-of", "csv=p=0", out.path])
                #expect(String(decoding: tags.output, as: UTF8.self).contains("Hello"), "\(c)")
            }
        }
        // Ogg keeps its titles in the stream.
        let ogg = try await Fixtures.make("voice.ogg", Fixtures.sound + ["-t", "1", "-c:a", "libopus", "-metadata", "title=Hello"])
        let out = try await Self.run([], .mp3, on: ogg).1
        let tags = try await ChildProcess().run(Self.tools.ffprobe, ["-v", "error", "-show_entries", "format_tags=title", "-of", "csv=p=0", out.path])
        #expect(String(decoding: tags.output, as: UTF8.self).contains("Hello"))
        let low = try await Self.run([.encode(.init(audioKbps: 64))], .m4a, on: song).0
        #expect(low.audioBitRate == 64_000 && !low.copiesAudio)
    }

    @Test func videoLosesItsPlace() async throws {
        let url = try await Fixtures.make("trip.mov", Fixtures.picture + ["-t", "1"] + Fixtures.h264 + ["-metadata", "location=+48.2+16.4/", "-movflags", "use_metadata_tags"])
        #expect(try Data(contentsOf: url).range(of: Data("+48.2".utf8)) != nil)
        let (p, out) = try await Self.run([.removeMetadata], on: url)
        let left = try Data(contentsOf: out).range(of: Data("+48.2".utf8))
        #expect(p.isCopy && left == nil)
    }

    @Test func imagePlansAreChecked() async throws {
        let files = ["i": try await Self.tools.probe(Self.photo()), "v": PlanTests.media]
        let bad: [(String, [Step], Container?)] = [
            ("i", [.trim(start: 1, end: 2, mode: .fast)], nil), ("i", [], .mp4), ("i", [], .jpeg), ("i", [.join(files: ["v"])], .pdf), ("i", [.join(files: ["i"])], .png),
            ("i", [.crop(x: 0, y: 0, width: 301, height: 10)], nil), ("i", [.slideshow(seconds: 0)], nil), ("i", [.slideshow(seconds: 2), .pdf(page: .a4)], nil),
            ("v", [.pdf(page: .fit)], nil), ("v", [.slideshow(seconds: 1)], nil), ("v", [], .png), ("v", [.join(files: ["i"])], nil), ("v", [.frame(at: 500)], .png),
            ("v", [.encode(.init(codec: .h264))], .webm), ("v", [.encode(.init(targetMB: 5))], .prores), ("v", [.encode(.init(audioKbps: 900))], nil),
        ]
        for (id, steps, c) in bad { #expect(throws: PlanError.self, "\(id) \(steps) \(String(describing: c))") { try PlanCheck.check(EditPlan(input: id, steps: steps, container: c), files: files) } }
        for step in [Step.frame(at: 3), .frames(fps: 2), .slideshow(seconds: 2), .pdf(page: .a4), .removeMetadata, .encode(.init(audioKbps: 128))] {
            let p = EditPlan(input: "f", steps: [step], container: .prores)
            #expect(try EditPlan.decode(JSONEncoder().encode(p)) == p)
        }
    }

    @Test func oldSettingsStillLoad() throws {
        let old = Data(#"{"quality":"low","smallerQuality":"high","height":720,"limitMB":8,"container":"mkv","audio":"mp3","gifWidth":320,"gifFPS":15,"trimMode":"exact"}"#.utf8)
        let o = try JSONDecoder().decode(PresetOptions.self, from: old)
        #expect(o.quality == .low && o.limitMB == 8 && o.audio == .mp3 && o.imageFormat == .jpeg)
    }
}
