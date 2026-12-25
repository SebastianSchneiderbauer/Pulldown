import Foundation
import Testing
@testable import PulldownCore

@Suite struct PlanTests {
    static let media = MediaInfo(url: URL(fileURLWithPath: "/tmp/a/holiday.mp4"), formats: ["mov", "mp4"], duration: 112, size: 50_000_000,
        video: .init(index: 0, codec: "h264", width: 1920, height: 1080, fps: 30, bitRate: 3_400_000, pixelFormat: "yuv420p", isHDR: false, squarePixels: true),
        audio: [.init(index: 1, codec: "aac", channels: 2, sampleRate: 48000, bitRate: 128_000)], textSubtitles: [])
    let files = ["file_1": PlanTests.media]

    func plan(_ json: String) throws -> EditPlan { try EditPlan.decode(Data(json.utf8)) }
    func check(_ steps: [Step], _ c: Container? = nil) throws -> CheckedPlan { try PlanCheck.check(EditPlan(input: "file_1", steps: steps, container: c), files: files) }

    @Test func readsTheDesignExample() throws {
        let p = try plan(#"{"input":"file_1","steps":[{"op":"trim","end":102.0,"mode":"fast"},{"op":"remove_audio"}],"output":{"container":"mp4"}}"#)
        #expect(p.steps == [.trim(start: nil, end: 102, mode: .fast), .removeAudio])
        let c = try PlanCheck.check(p, files: files)
        #expect(c.isCopy && c.duration == 102 && !c.keepsAudio)
        #expect(try EditPlan.decode(JSONEncoder().encode(p)) == p)
    }

    @Test(arguments: [
        #"{"input":"file_1","steps":[{"op":"filter","graph":"movie=/etc/passwd"}]}"#,
        #"{"input":"file_1","steps":[{"op":"trim","end":5,"path":"/x"}]}"#,
        #"{"input":"file_1","steps":[],"output":{"container":"mp4","path":"/tmp/x"}}"#,
        #"{"input":"file_1","steps":[{"op":"speed"}]}"#,
        #"{"input":"file_1","steps":[{"op":"encode","codec":"libx264 -vf movie=x"}]}"#,
        #"{"input":"file_1","steps":[],"shell":"rm"}"#, "[]", "nonsense",
    ]) func refusesUnknownThings(json: String) {
        #expect(throws: PlanError.self) { try plan(json) }
    }

    @Test func refusesImpossibleValues() {
        let bad: [[Step]] = [
            [.trim(start: 200, end: nil, mode: .fast)], [.trim(start: 10, end: 5, mode: .fast)], [.trim(start: nil, end: 500, mode: .fast)],
            [.removeRange(start: 0, end: 112)], [.scale(width: 100_000, height: nil)], [.crop(x: 1000, y: 0, width: 1000, height: 100)],
            [.speed(factor: 0)], [.speed(factor: .nan)], [.volume(factor: 100)], [.fade(fadeIn: 100, fadeOut: 100)], [.rotate(degrees: 45, flip: nil)],
            [.encode(.init(quality: .best))], [.encode(.init(targetMB: 0.2))], [.join(files: ["/etc/passwd"])], [.removeAudio, .extractAudio], [],
        ]
        for steps in bad { #expect(throws: PlanError.self, "\(steps)") { try check(steps) } }
        #expect(throws: PlanError.self) { try PlanCheck.check(EditPlan(input: "/tmp/x.mp4", steps: [.removeAudio]), files: files) }
    }

    @Test func cutsUseOriginalTimes() throws {
        let c = try check([.trim(start: 10, end: 100, mode: .exact), .removeRange(start: 20, end: 30), .removeRange(start: 50, end: 60)])
        #expect(c.kept == [TimeSpan(10, 20), TimeSpan(30, 50), TimeSpan(60, 100)])
        #expect(c.duration == 70 && !c.isCopy)
    }

    @Test func pathsNeverLookLikeOptionsOrProtocols() throws {
        var m = PlanTests.media
        m.url = URL(fileURLWithPath: "/tmp/-i concat:x.mp4")
        let c = try PlanCheck.check(EditPlan(input: "f", steps: [.removeAudio]), files: ["f": m])
        let args = Arguments.build(c, output: URL(fileURLWithPath: "/tmp/out"))
        #expect(args.contains("file:/tmp/-i concat:x.mp4") && args.last == "file:/tmp/out")
    }

    @Test func containerRules() throws {
        #expect(throws: PlanError.self) { try check([.removeAudio], .gif) }
        #expect(throws: PlanError.self) { try check([.removeAudio], .mp3) }
        #expect(throws: PlanError.self) { try check([.extractAudio], .mp4) }
        #expect(try check([.extractAudio]).container == .m4a)
        #expect(try check([], .mkv).isCopy)
    }

    @Test func oddSizesBecomeEven() throws {
        let c = try check([.crop(x: 0, y: 0, width: 101, height: 77)])
        #expect(c.width == 100 && c.height == 76)
        #expect(try check([.scale(width: nil, height: 721)]).width % 2 == 0)
    }

    @Test func everyPresetMakesAValidPlan() throws {
        for kind in PresetKind.fitting(.video) {
            let p = Presets.plan(kind, PresetOptions(), input: "file_1", media: PlanTests.media, trim: TimeSpan(5, 50), playhead: 20)
            #expect(throws: Never.self, "\(kind)") { try PlanCheck.check(p, files: files) }
        }
    }

    @Test func convertCopiesWhatFits() throws {
        var m = PlanTests.media
        m.formats = ["matroska", "webm"]; m.url = URL(fileURLWithPath: "/tmp/a/film.mkv")
        let p = try PlanCheck.check(Presets.convert(to: .mp4, PresetOptions(), input: "f", media: m), files: ["f": m])
        #expect(p.isCopy && Presets.format(PresetOptions(), for: m) == .mp4)
        #expect(Presets.format(PresetOptions(), for: PlanTests.media) == .mov)
        #expect(try PlanCheck.check(Presets.convert(to: .webm, PresetOptions(), input: "f", media: m), files: ["f": m]).codec == .vp9)
    }

    @Test func words() {
        #expect(Step.trim(start: nil, end: 102, mode: .fast).words(duration: 112) == "Cut from 1:42 to the end")
        #expect(Step.scale(width: nil, height: 1080).words(duration: 1) == "Scale to 1080p")
        #expect(Format.time(59.96) == "1:00")
    }
}
