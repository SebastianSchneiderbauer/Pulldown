import CoreGraphics
import Foundation
import Testing
@testable import PulldownCore

/// Effects from the catalogue, with the real ffmpeg.
@Suite(.serialized) struct EffectTests {
    static let tools = Fixtures.tools

    /// The effect with its usual, lowest and highest values.
    static func variants(_ e: EffectCatalogue.Entry) -> [Effect] {
        func value(_ o: EffectCatalogue.Option, high: Bool) -> EffectValue {
            switch o.value {
            case let .number(r, _): .number(high ? r.upperBound : r.lowerBound)
            case let .choice(all): .text((high ? all.last! : all.first!).0)
            case .color: .text(high ? "#FF8800" : "black")
            case .points: .text(high ? "0/0 0.25/0.4 1/1" : "0/1 1/0")
            }
        }
        var out = [false, true].map { high in Effect(e.name, Dictionary(uniqueKeysWithValues: e.options.map { ($0.key, value($0, high: high)) })) }
        if e.bare { out.append(Effect(e.name)) }
        // Every option on its own as well, because the others then have to fall back.
        if !e.bare { out += e.options.map { Effect(e.name, [$0.key: value($0, high: true)]) } }
        return out
    }

    @Test(arguments: EffectCatalogue.all.map(\.name)) func everyEffectRuns(name: String) async throws {
        let entry = try #require(EffectCatalogue.named[name])
        let sound = entry.kind == .sound
        var args = Arguments.base + ["-f", "lavfi", "-i", sound ? "sine=440:d=1,aformat=channel_layouts=stereo" : "testsrc2=size=160x90:rate=10:d=0.5"]
        var graphs: [String] = []
        for effect in Self.variants(entry) {
            _ = try EffectCatalogue.check(effect)
            graphs.append(EffectCatalogue.filters(.init(effect: effect), .init(width: 160, height: 90)).joined(separator: ","))
        }
        if entry.timed { graphs.append(EffectCatalogue.filters(.init(effect: Self.variants(entry)[1], windows: [TimeSpan(0, 0.2), TimeSpan(0.3, 0.4)]), .init(width: 160, height: 90)).joined(separator: ",")) }
        for g in graphs { args += [sound ? "-af" : "-vf", g.isEmpty ? "null" : g, "-f", "null", "-"] }
        let r = try await ChildProcess().run(Self.tools.ffmpeg, args)
        #expect(r.status == 0, "\(name): \(r.errors.suffix(700))")
    }

    @Test func refusesEverythingElse() {
        func refused(_ json: String) -> Bool {
            do {
                let plan = try EditPlan.decode(Data("{\"input\":\"f\",\"steps\":[\(json)]}".utf8))
                _ = try PlanCheck.check(plan, files: ["f": PlanTests.media])
                return false
            } catch { return true }
        }
        #expect(!refused(#"{"op":"effect","name":"hue","options":{"h":40}}"#))
        #expect(refused(#"{"op":"effect","name":"movie","options":{"filename":"/etc/passwd"}}"#))
        #expect(refused(#"{"op":"effect","name":"curves","options":{"psfile":"/etc/passwd"}}"#))
        #expect(refused(#"{"op":"effect","name":"hue","options":{"h":"40,movie=/etc/passwd"}}"#))
        #expect(refused(#"{"op":"effect","name":"hue","options":{"h":4000}}"#))
        #expect(refused(#"{"op":"effect","name":"hue"}"#))
        #expect(refused(#"{"op":"effect","name":"curves","options":{"red":"0/0 1/1',movie=/etc/passwd"}}"#))
        #expect(refused(#"{"op":"effect","name":"box","options":{"width":20,"color":"red:t=fill,movie=x"}}"#))
        #expect(refused(#"{"op":"effect","name":"colorkey"}"#)) // videos can't be see-through
        #expect(refused(#"{"op":"effect","name":"blur","options":{"radius":5},"start":9999}"#))
        #expect(refused(#"{"op":"effect","name":"steady","start":1}"#))
        #expect(refused(#"{"op":"effect","name":"hue","options":{"h":40},"filter":"x"}"#))
    }

    @Test func plansSurviveTheTrip() throws {
        let plan = EditPlan(input: "f", steps: [.effect(Effect("curves", ["preset": .text("vintage")], start: 1, end: 3)), .effect(Effect("hue", ["h": .number(40)]))])
        #expect(try EditPlan.decode(JSONEncoder().encode(plan)) == plan)
        #expect(plan.steps[0].words(duration: 9) == "Curves: Vintage (0:01 to 0:03)" && plan.steps[1].words(duration: 9) == "Shift colours: hue 40°")
    }

    @Test func partsFollowTheCuts() throws {
        // 2 to 5 s are cut out, so the effect from 1 to 6 s covers two pieces that now touch.
        let p = try PlanCheck.check(EditPlan(input: "f", steps: [.effect(Effect("blur", ["radius": .number(5)], start: 1, end: 6)), .removeRange(start: 2, end: 5)]), files: ["f": PlanTests.media])
        guard case let .effect(c)? = p.picture.first else { Issue.record("no effect"); return }
        #expect(c.windows == [TimeSpan(1, 2), TimeSpan(2, 3)])
        #expect(throws: PlanError.self) { try PlanCheck.check(EditPlan(input: "f", steps: [.effect(Effect("blur", ["radius": .number(5)], start: 3, end: 4)), .removeRange(start: 2, end: 5)]), files: ["f": PlanTests.media]) }
    }

    /// Average red, green and blue at a time.
    static func average(_ url: URL, at: Double = 0.5, crop: String = "iw:ih:0:0") async throws -> [Double] {
        let out = Fixtures.folder.appendingPathComponent(UUID().uuidString + ".raw")
        let r = try await ChildProcess().run(tools.ffmpeg, Arguments.base + ["-ss", "\(at)", "-i", url.path, "-frames:v", "1", "-vf", "crop=\(crop),scale=8:8:flags=area,format=rgb24", "-f", "rawvideo", out.path])
        try #require(r.status == 0, "\(r.errors)")
        let d = try Data(contentsOf: out)
        return (0..<3).map { c in stride(from: c, to: d.count, by: 3).reduce(0.0) { $0 + Double(d[$1]) } / Double(d.count / 3) }
    }
    static func apart(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max()! }

    /// An effect that changes nothing must not shift the colours either, whatever the file says about them.
    @Test(arguments: ["", "bt709", "smpte170m"]) func neutralEffectsKeepColours(matrix: String) async throws {
        let tag = matrix.isEmpty ? [] : ["-colorspace", matrix, "-color_primaries", matrix, "-color_trc", matrix]
        let url = try await Fixtures.make("orange.mp4", ["-f", "lavfi", "-i", "color=c=0xD06020:size=1280x720:rate=30:d=1", "-vf", "format=yuv420p"] + Fixtures.h264 + tag)
        let before = try await Self.average(url)
        for e in [Effect("adjust", ["contrast": .number(1)]), Effect("hue", ["h": .number(0)]), Effect("colorbalance", ["rs": .number(0)])] {
            let (_, out) = try await Fixtures.run([.effect(e)], on: url)
            let after = try await Self.average(out.url)
            #expect(Self.apart(before, after) < 5, "\(e.name) \(matrix): \(before) became \(after)")
        }
    }

    @Test func changesAVideo() async throws {
        let url = try await Fixtures.make("red.mp4", ["-f", "lavfi", "-i", "color=c=red:size=320x180:rate=30:d=3"] + Fixtures.sound + ["-t", "3"] + Fixtures.h264 + ["-c:a", "aac"])
        let (plan, out) = try await Fixtures.run([.effect(Effect("hue", ["h": .number(180)], start: 1, end: 2)), .effect(Effect("echo")), .effect(Effect("pitch", ["semitones": .number(5)]))], on: url)
        #expect(!plan.isCopy && abs(out.duration - 3) < 0.15 && out.hasAudio)
        #expect(try await Self.average(out.url, at: 0.5)[0] > 200)
        #expect(try await Self.average(out.url, at: 1.5)[0] < 60)
        #expect(try await Self.average(out.url, at: 2.5)[0] > 200)
        // Only the sound changes, so the picture is copied.
        let (soundOnly, _) = try await Fixtures.run([.effect(Effect("bass", ["gain": .number(6)]))], on: url)
        #expect(soundOnly.copiesVideo && !soundOnly.copiesAudio)
    }

    @Test func playsBackwards() async throws {
        let url = try await Fixtures.make("two.mp4", ["-f", "lavfi", "-i", "color=c=red:size=320x180:rate=30:d=1[a];color=c=blue:size=320x180:rate=30:d=1[b];[a][b]concat"] + Fixtures.h264)
        let (_, out) = try await Fixtures.run([.effect(Effect("reverse"))], on: url)
        #expect(try await Self.average(out.url, at: 0.3)[2] > 200)
        #expect(try await Self.average(out.url, at: 1.7)[0] > 200)
        var long = PlanTests.media
        long.duration = 3600
        #expect(throws: PlanError.self) { try PlanCheck.check(EditPlan(input: "f", steps: [.effect(Effect("reverse"))]), files: ["f": long]) }
    }

    @Test func smoothSlowMotion() async throws {
        let url = try await Fixtures.make("slow.mp4", ["-f", "lavfi", "-i", "testsrc2=size=160x90:rate=15:d=1"] + Fixtures.h264)
        let (_, out) = try await Fixtures.run([.speed(factor: 0.5), .effect(Effect("smooth_motion", ["fps": .number(60)]))], on: url)
        #expect(abs((out.video?.fps ?? 0) - 60) < 1 && abs(out.duration - 2) < 0.2, "\(out.video?.fps ?? 0) \(out.duration)")
    }

    // MARK: Images

    static func pixel(_ i: CGImage, _ x: Double, _ y: Double) -> [Int] {
        let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: i.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i.cropping(to: CGRect(x: Int(Double(i.width) * x), y: Int(Double(i.height) * y), width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (0..<4).map { Int(c.data!.load(fromByteOffset: $0, as: UInt8.self)) }
    }

    @Test func imagesKeepWhatTheEffectDoesntTouch() async throws {
        for alpha in [false, true] {
            let image = ConvertTests.corners(alpha: alpha)
            for name in ["hue", "adjust", "vignette", "blur", "sepia", "posterize", "grain"] {
                let entry = try #require(EffectCatalogue.named[name])
                let e = Effect(name, ["hue": ["h": .number(120)], "adjust": ["brightness": .number(0.2)], "blur": ["radius": .number(4)]][name] ?? [:])
                _ = entry
                let out = try await Stills.effects([.init(effect: e)], on: image, tools: Self.tools)
                #expect(out.width == image.width && out.height == image.height && out.colorSpace == image.colorSpace)
                #expect(Self.pixel(out, 0.875, 0.875)[3] == (alpha ? 0 : 255), "\(name)")
                #expect(Self.pixel(out, 0.125, 0.125)[3] == 255, "\(name)")
            }
        }
        // A border is solid, also where the image is see-through.
        let framed = try await Stills.effects([.init(effect: Effect("frame_border", ["size": .number(20), "color": .text("#FF0000")]))], on: ConvertTests.corners(alpha: true), tools: Self.tools)
        #expect(Self.pixel(framed, 0.98, 0.98)[3] == 255)
        #expect(Self.pixel(framed, 0.98, 0.98)[0] > 200 && Self.pixel(framed, 0.875, 0.875)[3] == 0)
        let turned = try await Stills.effects([.init(effect: Effect("hue", ["h": .number(120)]))], on: ConvertTests.corners(), tools: Self.tools)
        #expect(Self.pixel(turned, 0.125, 0.125)[0] < 40) // red is gone
        let same = try await Stills.effects([.init(effect: Effect("adjust", ["contrast": .number(1)]))], on: ConvertTests.corners(alpha: true), tools: Self.tools)
        for (x, y) in [(0.125, 0.125), (0.875, 0.125), (0.125, 0.875), (0.875, 0.875)] {
            #expect(zip(Self.pixel(same, x, y), Self.pixel(ConvertTests.corners(alpha: true), x, y)).allSatisfy { abs($0 - $1) <= 2 })
        }
    }

    @Test func removesAColour() async throws {
        let url = try ConvertTests.photo()
        let (plan, out) = try await ConvertTests.run([.effect(Effect("colorkey", ["color": .text("#00FF00")])), .scale(width: 150, height: nil)], on: url)
        #expect(plan.container == .png && out.pathExtension == "png")
        #expect(try await Self.tools.probe(out).image?.hasTransparency == true)
        #expect(throws: PlanError.self) { try PlanCheck.check(EditPlan(input: "f", steps: [.effect(Effect("echo"))]), files: ["f": Stills.inspect(url)!]) }
    }

    @Test func previewLooksLikeTheResult() async throws {
        let url = try await ConvertTests.noisy()
        let m = try await Self.tools.probe(url)
        let ops: [PictureOp] = [.crop(x: 100, y: 100, width: 800, height: 600), .effect(.init(effect: Effect("blur", ["radius": .number(24)]))), .effect(.init(effect: Effect("hue", ["h": .number(90)])))]
        let small = try #require(await Stills.preview(m, side: 600))
        let shown = try #require(await Stills.preview(small, of: m, applying: ops, tools: Self.tools))
        let real = try #require(try await Stills.change(Stills.load(m), ops, tools: Self.tools))
        #expect(shown.width == 400 && real.width == 800)
        for (x, y) in [(0.2, 0.3), (0.5, 0.5), (0.8, 0.7)] {
            #expect(zip(Self.pixel(shown, x, y), Self.pixel(real, x, y)).allSatisfy { abs($0 - $1) < 14 }, "\(Self.pixel(shown, x, y)) \(Self.pixel(real, x, y))")
        }
    }
}
