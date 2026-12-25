import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Images: reading, changing and writing them with macOS's own ImageIO. Only WebP is written by ffmpeg,
/// because macOS reads that format but can't write it.
public enum Stills {
    // MARK: Formats

    private static let types: [Container: String] = [
        .jpeg: "public.jpeg", .png: "public.png", .heic: "public.heic", .avif: "public.avif", .tiff: "public.tiff",
        .bmp: "com.microsoft.bmp", .ico: "com.microsoft.ico", .gif: "com.compuserve.gif",
    ]
    private static let writable = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])

    /// Every format an image can become on this Mac, the common ones first.
    public static let formats: [Container] = (Container.images + [.gif]).filter { $0 == .webp || $0 == .pdf || writable.contains(types[$0] ?? "") }
    public static func canWrite(_ c: Container) -> Bool { formats.contains(c) }

    // MARK: Reading

    /// The details of an image, or nil if the file is something else. An animated GIF counts as a video.
    public static func inspect(_ url: URL) -> MediaInfo? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source) as String?, let uti = UTType(type), uti.conforms(to: .image) else { return nil }
        let count = CGImageSourceGetCount(source)
        if type == types[.gif], count > 1 { return nil }
        // Icons hold several sizes; the largest one counts.
        var index = CGImageSourceGetPrimaryImageIndex(source)
        if type.hasSuffix(".ico") || type.hasSuffix(".icns") {
            index = (0..<count).max { size(source, $0).0 < size(source, $1).0 } ?? 0
        }
        let p = properties(source, index)
        var (w, h) = size(source, index)
        guard w > 0, h > 0 else { return nil }
        if orientation(p) >= 5 { swap(&w, &h) }
        let ext = url.pathExtension.uppercased()
        let format = types.first { $0.value == type }?.key ?? (type == "org.webmproject.webp" ? .webp : type == "public.heif" ? .heic : nil)
        let raw = uti.conforms(to: .rawImage)
        var still = MediaInfo.Still(format: format, formatName: format?.title ?? (raw ? "RAW" : ext.isEmpty ? "Image" : ext), width: w, height: h)
        still.index = index
        still.isLossless = [.png, .tiff, .bmp, .gif, .ico].contains(format) || ["com.adobe.photoshop-image", "com.apple.icns"].contains(type)
        still.isAnimated = count > 1 && [.png, .webp, .avif].contains(format)
        still.hasLocation = p[kCGImagePropertyGPSDictionary] != nil
        still.hasTransparency = p[kCGImagePropertyHasAlpha] as? Bool == true && isSeeThrough(source, index)
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return MediaInfo(url: url, formats: [type], duration: 0, size: Int64(bytes), video: nil, audio: [], textSubtitles: [], image: still)
    }

    private static func properties(_ s: CGImageSource, _ i: Int) -> [CFString: Any] { CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any] ?? [:] }
    private static func size(_ s: CGImageSource, _ i: Int) -> (Int, Int) {
        let p = properties(s, i)
        return (p[kCGImagePropertyPixelWidth] as? Int ?? 0, p[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }
    private static func orientation(_ p: [CFString: Any]) -> Int { p[kCGImagePropertyOrientation] as? Int ?? 1 }

    /// Many images have a transparency channel that isn't used, so a small copy is looked at.
    private static func isSeeThrough(_ s: CGImageSource, _ i: Int) -> Bool {
        guard let small = thumbnail(s, i, 256), let c = context(small.width, small.height, nil) else { return false }
        c.draw(small, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
        guard let data = c.data else { return false }
        let bytes = data.bindMemory(to: UInt8.self, capacity: c.bytesPerRow * small.height)
        for y in 0..<small.height { for x in 0..<small.width where bytes[y * c.bytesPerRow + x * 4 + 3] < 250 { return true } }
        return false
    }

    private static func thumbnail(_ s: CGImageSource, _ i: Int, _ side: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(s, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                   kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }

    /// A copy for the screen, the right way up and at most `side` pixels long.
    public static func preview(_ m: MediaInfo, side: Int) async -> CGImage? {
        guard let image = m.image, let source = CGImageSourceCreateWithURL(m.url as CFURL, nil) else { return nil }
        return thumbnail(source, image.index, min(side, max(image.width, image.height)))
    }

    /// The same changes on a smaller copy, for the picture in the window.
    public static func preview(_ image: CGImage, of m: MediaInfo, applying ops: [PictureOp], tools: Toolchain?) async -> CGImage? {
        guard let full = m.image else { return nil }
        let k = Double(image.width) / Double(full.width)
        func px(_ v: Int) -> Int { max(1, Int((Double(v) * k).rounded())) }
        // Smaller pixels can't be shown well, so a resize only changes the shape here.
        var shrink = 1.0, w = full.width
        var out: CGImage? = image
        for op in ops {
            guard let now = out else { return nil }
            switch op {
            case let .scale(nw, nh):
                shrink *= Double(w) / Double(nw); w = nw
                let high = max(1, Int((Double(now.width) * Double(nh) / Double(nw)).rounded()))
                out = high == now.height ? now : draw(now, now.width, high) { _ in }
            case let .crop(x, y, cw, ch):
                func at(_ v: Int) -> Int { Int((Double(v) * k * shrink).rounded()) }
                let r = CGRect(x: at(x), y: at(y), width: max(1, at(cw)), height: max(1, at(ch))); w = cw
                out = now.cropping(to: r.intersection(CGRect(x: 0, y: 0, width: now.width, height: now.height)))
            case let .rotate(d): out = apply([op], to: now); if d % 180 == 90 { w = Int((Double(out?.width ?? 1) / k / shrink).rounded()) }
            case .flip: out = apply([op], to: now)
            case let .effect(e):
                guard let tools else { continue }
                out = try? await effects([e], on: now, scale: k * shrink, tools: tools)
            }
        }
        return out
    }

    /// The full picture, the right way up.
    static func load(_ m: MediaInfo) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(m.url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, m.image?.index ?? 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            throw JobError(errorDescription: FileManager.default.fileExists(atPath: m.url.path) ? "\(m.name) is damaged, or not what its name says." : "The original file has been moved or deleted.")
        }
        let turn: [PictureOp] = switch orientation(properties(source, m.image?.index ?? 0)) {
        case 2: [.flip(vertical: false)]
        case 3: [.rotate(180)]
        case 4: [.flip(vertical: true)]
        case 5: [.flip(vertical: false), .rotate(270)]
        case 6: [.rotate(90)]
        case 7: [.flip(vertical: false), .rotate(90)]
        case 8: [.rotate(270)]
        default: []
        }
        guard let upright = apply(turn, to: image) else { throw JobError(errorDescription: "\(m.name) is too large to open.") }
        return upright
    }

    // MARK: Changing

    /// A canvas like the image: its own colours, and 16 bits where the image has them.
    private static func context(_ w: Int, _ h: Int, _ like: CGImage?, opaque: Bool = false) -> CGContext? {
        let deep = (like?.bitsPerComponent ?? 8) > 8
        let own = like?.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput && !CGColorSpaceUsesExtendedRange($0) ? $0 : nil }
        let space = own ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
        let info = alpha.rawValue | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0, space: space, bitmapInfo: info)
            ?? CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue)
        c?.interpolationQuality = .high
        return c
    }

    private static func isOpaque(_ i: CGImage) -> Bool { [.none, .noneSkipFirst, .noneSkipLast].contains(i.alphaInfo) }

    private static func draw(_ image: CGImage, _ w: Int, _ h: Int, rect: CGRect? = nil, _ setup: (CGContext) -> Void) -> CGImage? {
        guard let c = context(w, h, image, opaque: isOpaque(image)) else { return nil }
        setup(c)
        c.draw(image, in: rect ?? CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }

    static func apply(_ ops: [PictureOp], to image: CGImage) -> CGImage? {
        var out = image
        for op in ops {
            let w = out.width, h = out.height, whole = CGRect(x: 0, y: 0, width: w, height: h)
            let next: CGImage?
            switch op {
            case .effect: next = out // Handled by `change`, because ffmpeg does these.
            case let .scale(nw, nh): next = draw(out, nw, nh) { _ in }
            case let .crop(x, y, cw, ch): next = out.cropping(to: CGRect(x: x, y: y, width: cw, height: ch))
            case .rotate(90): next = draw(out, h, w, rect: whole) { $0.translateBy(x: 0, y: CGFloat(w)); $0.rotate(by: -.pi / 2) }
            case .rotate(270): next = draw(out, h, w, rect: whole) { $0.translateBy(x: CGFloat(h), y: 0); $0.rotate(by: .pi / 2) }
            case .rotate: next = draw(out, w, h) { $0.translateBy(x: CGFloat(w), y: CGFloat(h)); $0.rotate(by: .pi) }
            case let .flip(vertical):
                next = draw(out, w, h) { c in
                    if vertical { c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1) } else { c.translateBy(x: CGFloat(w), y: 0); c.scaleBy(x: -1, y: 1) }
                }
            }
            guard let next else { return nil }
            out = next
        }
        return out
    }

    /// All operations in order: macOS does the geometry, ffmpeg the effects.
    static func change(_ image: CGImage, _ ops: [PictureOp], tools: Toolchain) async throws -> CGImage? {
        var out = image, waiting: [CheckedEffect] = []
        for op in ops {
            if case let .effect(e) = op { waiting.append(e); continue }
            if !waiting.isEmpty { out = try await effects(waiting, on: out, tools: tools); waiting = [] }
            guard let next = apply([op], to: out) else { return nil }
            out = next
        }
        return waiting.isEmpty ? out : try await effects(waiting, on: out, tools: tools)
    }

    /// Sends the bare pixels through ffmpeg. They keep their colour profile, and see-through areas stay as they are
    /// unless the effect moves them (a blur) or makes them (a colour key).
    static func effects(_ list: [CheckedEffect], on image: CGImage, scale: Double = 1, tools: Toolchain) async throws -> CGImage {
        let w = image.width, h = image.height
        let problem = JobError(errorDescription: "The effect couldn’t be applied to this image.")
        var clear = !isOpaque(image)
        guard let c = context(w, h, image) else { throw problem }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let pixels = c.data else { throw problem }
        let deep = c.bitsPerComponent == 16, row = w * (deep ? 8 : 4), format = deep ? "rgba64le" : "rgba"
        var raw = Data(capacity: row * h)
        for y in 0..<h { raw.append(Data(bytesNoCopy: pixels + y * c.bytesPerRow, count: row, deallocator: .none)) }

        // CoreGraphics keeps colours multiplied by their opacity. Most effects need the plain colour.
        let plain = "unpremultiply=inplace=1", multiplied = "premultiply=inplace=1", planar = deep ? "gbrap16le" : "gbrap"
        var graph: [String] = [], at = "0:v", step = 0
        func add(_ f: [String]) { step += 1; graph.append("[\(at)]\(f.joined(separator: ","))[s\(step)]"); at = "s\(step)" }
        for e in list {
            let filters = EffectCatalogue.filters(e, .init(width: w, height: h, scale: scale))
            switch e.effect.entry?.alpha {
            case .makes?:
                add((clear ? ["format=\(planar)", plain] : []) + ["format=rgba"] + filters + ["format=\(planar)", multiplied])
                clear = true
            case .moves? where clear: add(["format=\(planar)"] + filters + ["format=\(planar)"])
            case .keeps? where clear:
                step += 1
                graph.append("[\(at)]format=\(planar),\(plain),split[c\(step)][o\(step)];[o\(step)]alphaextract[m\(step)];[c\(step)]format=\(deep ? "rgb48le" : "rgb24"),\(filters.joined(separator: ",")),format=\(deep ? "gbrp16le" : "gbrp")[d\(step)];[d\(step)][m\(step)]alphamerge,format=\(planar),\(multiplied)[s\(step)]")
                at = "s\(step)"
            default: add(["format=\(deep ? "rgb48le" : "rgb24")"] + filters)
            }
        }
        graph.append("[\(at)]scale=\(w):\(h),format=\(format)[out]")

        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let from = folder.appendingPathComponent("in.raw"), to = folder.appendingPathComponent("out.raw")
        try raw.write(to: from)
        let r = try await ChildProcess().run(tools.ffmpeg, Arguments.base + Arguments.safe + ["-f", "rawvideo", "-pix_fmt", format, "-s", "\(w)x\(h)", "-i", "file:" + from.path,
            "-filter_complex", graph.joined(separator: ";"), "-map", "[out]", "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", format, "file:" + to.path])
        try Task.checkCancellation()
        guard r.status == 0, let data = try? Data(contentsOf: to), data.count == row * h, let provider = CGDataProvider(data: data as CFData), let space = c.colorSpace else {
            throw r.errors.contains("No such filter") ? JobError(errorDescription: "Your own ffmpeg doesn’t have this effect. The bundled one does.") : problem
        }
        let alpha: CGImageAlphaInfo = clear ? .premultipliedLast : .noneSkipLast
        guard let out = CGImage(width: w, height: h, bitsPerComponent: deep ? 16 : 8, bitsPerPixel: deep ? 64 : 32, bytesPerRow: row, space: space,
                                bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0)),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw problem }
        return out
    }

    /// On white (or black), without a transparency channel.
    private static func flatten(_ image: CGImage, white: CGFloat = 1) -> CGImage? {
        guard let c = context(image.width, image.height, image, opaque: true) else { return nil }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        c.setFillColor(gray: white, alpha: 1); c.fill(r); c.draw(image, in: r)
        return c.makeImage()
    }

    /// Fits an image into a canvas without stretching it.
    private static func fit(_ image: CGImage, _ w: Int, _ h: Int, background: CGFloat?) -> CGImage? {
        guard let c = context(w, h, nil, opaque: background != nil) else { return nil }
        if let background { c.setFillColor(gray: background, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        c.draw(image, in: inner(image, CGSize(width: w, height: h)))
        return c.makeImage()
    }

    private static func inner(_ image: CGImage, _ box: CGSize) -> CGRect {
        let k = min(box.width / CGFloat(image.width), box.height / CGFloat(image.height))
        let s = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
        return CGRect(x: (box.width - s.width) / 2, y: (box.height - s.height) / 2, width: s.width, height: s.height)
    }

    // MARK: Writing

    /// Camera, author and location details that make sense for the new file too.
    private static func details(_ m: MediaInfo) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithURL(m.url as CFURL, nil) else { return [:] }
        let all = properties(source, m.image?.index ?? 0)
        var out: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyExifAuxDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyTIFFDictionary] { out[key] = all[key] }
        // The new picture is upright and may have another size.
        if var exif = out[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = nil; exif[kCGImagePropertyExifPixelYDimension] = nil
            out[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = out[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            for key in [kCGImagePropertyTIFFOrientation, kCGImagePropertyTIFFCompression, kCGImagePropertyTIFFPhotometricInterpretation, kCGImagePropertyTIFFTileWidth, kCGImagePropertyTIFFTileLength] { tiff[key] = nil }
            out[kCGImagePropertyTIFFDictionary] = tiff
        }
        for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { out[key] = all[key] }
        out[kCGImagePropertyOrientation] = 1
        return out
    }

    static func encode(_ image: CGImage, as c: Container, quality: Double, details: [CFString: Any], tools: Toolchain) async throws -> Data {
        var image = image
        if !c.holdsTransparency, !isOpaque(image) { image = flatten(image) ?? image }
        if let model = image.colorSpace?.model, model != .rgb, model != .monochrome, model != .indexed { image = draw(image, image.width, image.height) { _ in } ?? image }
        if c == .webp { return try await webp(image, quality: quality, tools: tools) }

        var images = [image]
        if c == .ico {
            let side = max(image.width, image.height)
            images = [256, 128, 48, 32, 16].filter { $0 <= side || $0 == 16 }.compactMap { fit(image, $0, $0, background: nil) }
        }
        let data = NSMutableData()
        guard let type = types[c], let out = CGImageDestinationCreateWithData(data, type as CFString, images.count, nil) else { throw failed(c) }
        var options = details
        if c.isLossyImage { options[kCGImageDestinationLossyCompressionQuality] = quality }
        if c == .tiff {
            var tiff = options[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            tiff[kCGImagePropertyTIFFCompression] = 5 // LZW: smaller, and nothing is lost
            options[kCGImagePropertyTIFFDictionary] = tiff
        }
        for i in images { CGImageDestinationAddImage(out, i, options as CFDictionary) }
        guard CGImageDestinationFinalize(out), data.length > 0 else { throw failed(c) }
        return data as Data
    }

    private static func failed(_ c: Container) -> JobError { JobError(errorDescription: "This image couldn’t be saved as \(c.title). It may be too large for the format.") }

    private static func webp(_ image: CGImage, quality: Double, tools: Toolchain) async throws -> Data {
        guard max(image.width, image.height) <= 16_383 else { throw JobError(errorDescription: "WebP images can be at most 16383 pixels wide or high. Resize it first.") }
        // WebP files carry no colour profile here, so the colours become sRGB first.
        guard let c = context(image.width, image.height, nil, opaque: isOpaque(image)) else { throw failed(.webp) }
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let plain = c.makeImage() else { throw failed(.webp) }
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = folder.appendingPathComponent("in.png"), out = folder.appendingPathComponent("out.webp")
        try await encode(plain, as: .png, quality: 1, details: [:], tools: tools).write(to: png)
        let r = try await ChildProcess().run(tools.ffmpeg, Arguments.base + Arguments.input(png) + ["-c:v", "libwebp", "-pix_fmt", "bgra", "-quality", String(Int(quality * 100)), "-f", "webp", "file:" + out.path])
        try Task.checkCancellation()
        guard r.status == 0, let data = try? Data(contentsOf: out), !data.isEmpty else {
            throw r.errors.contains("Unknown encoder") ? JobError(errorDescription: "Your own ffmpeg can’t write WebP. The bundled one can.") : failed(.webp)
        }
        return data
    }

    private static func temporary() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pulldown-image-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Finds the best quality below the limit. If even a low one is too large, the picture shrinks.
    private static func fitted(_ start: CGImage, _ p: CheckedPlan, _ still: StillPlan, limit: Int64, details: [CFString: Any], tools: Toolchain) async throws -> Data {
        var image = start
        let least = still.softLimit ? 0.35 : 0.25
        for _ in 0..<10 {
            var best: Data?, low = least, high = still.quality
            let top = try await encode(image, as: p.container, quality: high, details: details, tools: tools)
            if top.count <= limit { return top }
            var smallest = top
            let floor = try await encode(image, as: p.container, quality: low, details: details, tools: tools)
            if floor.count < smallest.count { smallest = floor }
            if floor.count <= limit {
                best = floor
                for _ in 0..<5 {
                    try Task.checkCancellation()
                    let q = (low + high) / 2
                    let d = try await encode(image, as: p.container, quality: q, details: details, tools: tools)
                    if d.count <= limit { best = d; low = q } else { high = q }
                }
            }
            if let best { return best }
            if still.softLimit, smallest.count < p.input.size * 9 / 10 { return smallest }
            let k = min(0.9, max(0.1, (Double(limit) / Double(smallest.count)).squareRoot() * 0.95))
            guard min(image.width, image.height) > 16, let next = apply([.scale(max(1, Int(Double(image.width) * k)), max(1, Int(Double(image.height) * k)))], to: image) else { break }
            image = next
        }
        throw JobError(errorDescription: "The image doesn’t fit into this size. Choose a larger limit.")
    }

    /// Drops the details without touching the picture. Nil if the format can't do that.
    private static func withoutDetails(_ m: MediaInfo) -> Data? {
        guard let source = CGImageSourceCreateWithURL(m.url as CFURL, nil), CGImageSourceGetCount(source) == 1, let type = CGImageSourceGetType(source) else { return nil }
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }
        let keep = CGImageMetadataCreateMutable()
        let turn = orientation(properties(source, 0))
        if turn != 1 { CGImageMetadataSetValueWithPath(keep, nil, "tiff:Orientation" as CFString, "\(turn)" as CFString) }
        guard CGImageDestinationCopyImageSource(out, source, [kCGImageDestinationMetadata: keep, kCGImageDestinationMergeMetadata: false] as CFDictionary, nil),
              let check = CGImageSourceCreateWithData(data, nil), !isPersonal(properties(check, 0)), orientation(properties(check, 0)) == turn else { return nil }
        return data as Data
    }

    static func isPersonal(_ p: [CFString: Any]) -> Bool {
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let harmless: Set<CFString> = [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifColorSpace, kCGImagePropertyExifVersion,
                                       kCGImagePropertyExifComponentsConfiguration, kCGImagePropertyExifFlashPixVersion]
        return p[kCGImagePropertyGPSDictionary] != nil || p[kCGImagePropertyIPTCDictionary] != nil || p[kCGImagePropertyMakerAppleDictionary] != nil
            || exif.keys.contains { !harmless.contains($0) } || tiff[kCGImagePropertyTIFFMake] != nil || tiff[kCGImagePropertyTIFFModel] != nil
            || tiff[kCGImagePropertyTIFFArtist] != nil || tiff[kCGImagePropertyTIFFSoftware] != nil || tiff[kCGImagePropertyTIFFDateTime] != nil
    }

    // MARK: Several images

    private static func pdf(_ p: CheckedPlan, _ page: PageSize, tools: Toolchain, progress: @Sendable (Double) -> Void) async throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let pdf = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw failed(.pdf) }
        let all = [p.input] + p.joined
        for (i, m) in all.enumerated() {
            try Task.checkCancellation()
            guard var image = try await change(try load(m), i == 0 ? p.picture : [], tools: tools) else { throw failed(.pdf) }
            // Photos stay compressed inside the PDF. Screenshots and drawings keep every pixel.
            if m.image?.isLossless != true, m.image?.hasTransparency != true {
                let jpeg = try await encode(image, as: .jpeg, quality: p.still?.quality ?? 0.9, details: [:], tools: tools)
                if let provider = CGDataProvider(data: jpeg as CFData), let small = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) { image = small }
            }
            let wide = image.width > image.height
            var box = CGRect(x: 0, y: 0, width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
            if page != .fit {
                let s = page == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 612, height: 792)
                box.size = wide ? CGSize(width: s.height, height: s.width) : s
            }
            let margin: CGFloat = page == .fit ? 0 : 28
            let place = inner(image, CGSize(width: box.width - 2 * margin, height: box.height - 2 * margin)).offsetBy(dx: margin, dy: margin)
            pdf.beginPage(mediaBox: &box)
            pdf.draw(image, in: place)
            pdf.endPage()
            progress(Double(i + 1) / Double(all.count) * 0.95)
        }
        pdf.closePDF()
        return data as Data
    }

    private static func slideshow(_ p: CheckedPlan, _ seconds: Double, to partial: URL, tools: Toolchain, progress: @escaping @Sendable (Double) -> Void, log: @Sendable (String) -> Void) async throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let all = [p.input] + p.joined
        for (i, m) in all.enumerated() {
            try Task.checkCancellation()
            guard let canvas = fit(try load(m), p.width, p.height, background: 0) else { throw failed(p.container) }
            try await encode(canvas, as: .png, quality: 1, details: [:], tools: tools).write(to: folder.appendingPathComponent(String(format: "%05d.png", i + 1)))
            progress(Double(i + 1) / Double(all.count) * 0.4)
        }
        var args = Arguments.base + Arguments.safe + ["-framerate", "1000/\(Int((seconds * 1000).rounded()))", "-i", "file:" + folder.path + "/%05d.png",
            "-vf", "fps=30,scale=out_color_matrix=bt709:out_range=tv,setsar=1,format=yuv420p", "-t", Format.number(p.duration)]
        if p.codec == .vp9 { args += Arguments.encoder(.vp9, rate: p.videoBitRate * 0.7) }
        else { args += ["-c:v", "h264_videotoolbox", "-b:v", String(Int(p.videoBitRate)), "-allow_sw", "1", "-movflags", "+faststart"] }
        args += ["-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-progress", "pipe:1", "-nostats", "-f", Arguments.muxer(p.container), "file:" + partial.path]
        let length = p.duration
        let r = try await ChildProcess().run(tools.ffmpeg, args) { line in if let t = Progress.time(line) { progress(0.4 + 0.6 * (t / length).clamped(0, 0.99)) } }
        log("ffmpeg " + args.joined(separator: " ") + "\n\n" + r.errors)
        try Task.checkCancellation()
        guard r.status == 0 else { throw JobError(errorDescription: Runner.reason(r.errors)) }
    }

    // MARK: Running

    static func run(_ p: CheckedPlan, tools: Toolchain, progress: @escaping @Sendable (Double) -> Void, log: @escaping @Sendable (String) -> Void) async throws -> URL {
        guard let still = p.still else { throw failed(p.container) }
        let partial = Output.partial(p)
        Output.register(partial)
        defer { Output.discard(partial) }
        progress(0.05)
        if let seconds = still.seconds {
            try await slideshow(p, seconds, to: partial, tools: tools, progress: progress, log: log)
        } else {
            let data: Data
            if let page = still.page {
                data = try await pdf(p, page, tools: tools, progress: progress)
            } else if p.stripsMetadata, p.plan.steps == [.removeMetadata], p.container == p.input.image?.format, let clean = withoutDetails(p.input) {
                data = clean
            } else {
                guard let image = try await change(try load(p.input), p.picture, tools: tools) else { throw failed(p.container) }
                progress(0.4)
                try Task.checkCancellation()
                let details = p.stripsMetadata ? [:] : details(p.input)
                if let limit = p.limitBytes { data = try await fitted(image, p, still, limit: limit, details: details, tools: tools) }
                else { data = try await encode(image, as: p.container, quality: still.quality, details: details, tools: tools) }
            }
            progress(0.9)
            try Task.checkCancellation()
            try data.write(to: partial)
        }
        return try Output.finish(partial, p)
    }

    /// Turns a saved frame into another format, in place.
    static func convert(_ file: URL, to c: Container, tools: Toolchain) async throws {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw failed(c) }
        let data: Data
        if c == .pdf {
            guard let m = inspect(file) else { throw failed(c) }
            let p = try PlanCheck.check(EditPlan(input: "f", steps: [], container: .pdf), files: ["f": m])
            data = try await pdf(p, .fit, tools: tools) { _ in }
        } else { data = try await encode(image, as: c, quality: 0.92, details: [:], tools: tools) }
        try data.write(to: file)
    }
}
