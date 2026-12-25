import Foundation
import Testing
@testable import PulldownCore

/// Every operation, on real files with the real ffmpeg.
@Suite struct RunTests {
    func near(_ a: Double, _ b: Double, _ tolerance: Double = 0.15) -> Bool { abs(a - b) <= tolerance }

    @Test func containerChangeCopies() async throws {
        let mkv = try await Fixtures.make("clip.mkv", Fixtures.picture + Fixtures.sound + ["-t", "4"] + Fixtures.h264 + ["-c:a", "aac"])
        let (plan, out) = try await Fixtures.run([], container: .mp4, on: mkv)
        #expect(plan.isCopy && out.container == .mp4 && near(out.duration, 4) && out.name == "clip.mp4")
        #expect(FileManager.default.fileExists(atPath: mkv.path) && Fixtures.leftovers(beside: mkv).isEmpty)
    }

    @Test func neverOverwrites() async throws {
        let url = try await Fixtures.video()
        let names = try await [Fixtures.run([.removeAudio], on: url).1.name, Fixtures.run([.removeAudio], on: url).1.name]
        #expect(names == ["holiday (no sound).mp4", "holiday (no sound) 2.mp4"])
    }

    @Test func exactTrimAndCuts() async throws {
        let url = try await Fixtures.video()
        #expect(near(try await Fixtures.run([.trim(start: 1.3, end: 3.8, mode: .exact)], on: url).1.duration, 2.5))
        #expect(near(try await Fixtures.run([.removeRange(start: 1, end: 2), .removeRange(start: 3, end: 4)], on: url).1.duration, 4))
        let fast = try await Fixtures.run([.trim(start: nil, end: 3, mode: .fast)], on: url)
        #expect(fast.0.isCopy && near(fast.1.duration, 3))
    }

    @Test func pictureOperations() async throws {
        let url = try await Fixtures.video()
        let turned = try await Fixtures.run([.crop(x: 0, y: 0, width: 320, height: 200), .rotate(degrees: 90, flip: "horizontal"), .scale(width: 100, height: nil)], on: url).1
        #expect(turned.video?.width == 100 && turned.video?.height == 160)
        let fast = try await Fixtures.run([.speed(factor: 3), .volume(factor: 0.5), .fade(fadeIn: 0.3, fadeOut: 0.5)], on: url).1
        #expect(near(fast.duration, 2) && fast.hasAudio)
        #expect(near(try await Fixtures.run([.speed(factor: 0.25)], on: Fixtures.silent()).1.duration, 16, 0.3))
    }

    @Test func joinsDifferentFiles() async throws {
        let a = try await Fixtures.video(), b = try await Fixtures.silent()
        let out = try await Fixtures.run([.join(files: ["file_2"])], on: a, others: [b]).1
        #expect(near(out.duration, 10, 0.3) && out.hasAudio && out.video?.width == 640)
    }

    @Test func soundFormats() async throws {
        let url = try await Fixtures.video()
        for c in [Container.m4a, .mp3, .wav] {
            let out = try await Fixtures.run([.extractAudio], container: c, on: url).1
            #expect(out.video == nil && near(out.duration, 6) && out.container == c, "\(c)")
        }
    }

    @Test func gifAndSizeLimit() async throws {
        let url = try await Fixtures.video()
        let gif = try await Fixtures.run([.gif(width: 200, fps: 10)], on: url).1
        #expect(gif.container == .gif && gif.video?.width == 200 && near(gif.duration, 6, 0.2))
        for mb in [0.2, 0.6] {
            let small = try await Fixtures.run([.encode(.init(codec: .h264, targetMB: mb))], container: .mp4, on: url).1
            #expect(Double(small.size) <= mb * 1_000_000, "\(small.size)")
        }
    }

    @Test func smallerIsSmaller() async throws {
        let url = try await Fixtures.video(seconds: 10)
        let before = try await Fixtures.tools.probe(url)
        let (plan, out) = try await Fixtures.run([.encode(.init(codec: .hevc, sizeRatio: 0.45))], on: url)
        #expect(Double(out.size) < Double(before.size) * 0.65 && out.video?.codec == "hevc")
        #expect(plan.estimatedBytes! < before.size)
    }

    @Test func smallerWorksOnSound() async throws {
        let url = try await Fixtures.make("loud.m4a", ["-f", "lavfi", "-i", "anoisesrc=d=8:r=48000:a=0.4", "-ac", "2", "-c:a", "aac", "-b:a", "192k"])
        let before = try await Fixtures.tools.probe(url)
        let plan = Presets.plan(.smaller, PresetOptions(), input: "file_1", media: before)
        let out = try await Fixtures.run(plan.steps, container: plan.container, on: url).1
        #expect(Double(out.size) < Double(before.size) * 0.65 && near(out.duration, 8))
    }

    @Test func hdrBecomesStandard() async throws {
        let url = try await Fixtures.make("hlg.mov", Fixtures.picture + ["-t", "2", "-vf", "format=p010le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc",
            "-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-b:v", "4M", "-tag:v", "hvc1", "-color_primaries", "bt2020", "-color_trc", "arib-std-b67", "-colorspace", "bt2020nc"])
        #expect(try await Fixtures.tools.probe(url).video?.isHDR == true)
        let sdr = try await Fixtures.run([.encode(.init(codec: .h264))], on: url).1
        #expect(sdr.video?.isHDR == false && sdr.video?.pixelFormat == "yuv420p")
        let hdr = try await Fixtures.run([.scale(width: 320, height: nil), .encode(.init(codec: .hevc))], on: url).1
        #expect(hdr.video?.isHDR == true)
        #expect(try await Fixtures.run([.gif(width: 100, fps: 5)], on: url).1.container == .gif)
    }

    /// The milestone 2 check: every preset on a phone video, a screen recording and a file without sound.
    @Test(arguments: PresetKind.fitting(.video).filter { $0 != .frame && $0 != .frames }) func presetMatrix(kind: PresetKind) async throws {
        let phone = try await Fixtures.make("phone.mov", ["-f", "lavfi", "-i", "testsrc2=size=360x640:rate=60"] + Fixtures.sound + ["-t", "3", "-c:v", "hevc_videotoolbox", "-tag:v", "hvc1", "-b:v", "3M", "-pix_fmt", "yuv420p", "-c:a", "aac"])
        let screen = try await Fixtures.make("screen.mov", ["-f", "lavfi", "-i", "testsrc=size=864x558:rate=30"] + Fixtures.sound + ["-t", "3"] + Fixtures.h264 + ["-c:a", "pcm_s16le"])
        for url in [phone, screen, try await Fixtures.silent()] {
            let media = try await Fixtures.tools.probe(url)
            if Presets.problem(kind, media) != nil { continue }
            var options = PresetOptions()
            options.limitMB = 0.5
            let plan = Presets.plan(kind, options, input: "f", media: media, trim: kind == .trim ? TimeSpan(0, 2) : nil)
            let checked = try PlanCheck.check(plan, files: ["f": media])
            let out = try await Fixtures.tools.probe(Runner.run(checked, tools: Fixtures.tools))
            #expect(near(out.duration, checked.duration, 0.25), "\(kind) \(media.name)")
            #expect((out.video != nil) == checked.keepsVideo && out.hasAudio == checked.keepsAudio && out.container == checked.container, "\(kind) \(media.name)")
            #expect(Fixtures.leftovers(beside: url).isEmpty)
        }
    }

    @Test func playlistsAreRefused() async throws {
        let video = try await Fixtures.video()
        let list = video.deletingLastPathComponent().appendingPathComponent("trick.mp4")
        try "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\n\(video.path)\n#EXT-X-ENDLIST\n".write(to: list, atomically: true, encoding: .utf8)
        await #expect(throws: (any Error).self) { try await Fixtures.tools.probe(list) }
    }

    @Test func framesKeyframesAndPreview() async throws {
        let url = try await Fixtures.video()
        let m = try await Fixtures.tools.probe(url)
        #expect(await Fixtures.tools.frame(m, at: 2, height: 60) != nil)
        let key = try #require(await Fixtures.tools.keyframe(m, before: 2.5))
        #expect(key <= 2.5 && key >= 1.4)
        #expect(await Fixtures.tools.waveform(m, buckets: 50).count == 50)
        #expect(try await Fixtures.tools.playable(m) == url)
        let odd = try await Fixtures.tools.probe(Fixtures.webm())
        let copy = try await Fixtures.tools.playable(odd)
        let copied = try await Fixtures.tools.probe(copy)
        #expect(copy != odd.url && Toolchain.playsDirectly(copied))
        try FileManager.default.removeItem(at: copy)
    }

    @MainActor @Test func cancelLeavesNothingBehind() async throws {
        let url = try await Fixtures.make("long.mkv", ["-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=60", "-t", "20"] + Fixtures.h264)
        let media = try await Fixtures.tools.probe(url)
        let plan = try PlanCheck.check(EditPlan(input: "f", steps: [.encode(.init(codec: .h264))], container: .mp4), files: ["f": media])
        let queue = JobQueue(tools: Fixtures.tools)
        let first = queue.add(plan, title: "One"), second = queue.add(plan, title: "Two")
        #expect(first.state == .running && second.state == .waiting)
        while first.progress < 0.05, first.isActive { try await Task.sleep(for: .milliseconds(20)) }
        #expect(first.progress < 0.95 && !Fixtures.leftovers(beside: url).isEmpty)
        queue.cancel(first)
        #expect(first.state == .cancelled && second.state == .running)
        await first.task?.value
        await queue.shutDown()
        #expect(Fixtures.leftovers(beside: url).isEmpty && first.output == nil)
        let again = queue.add(plan, title: "Again")
        await again.task?.value
        #expect(again.state == .finished && again.output?.lastPathComponent == "long (converted).mp4")
    }
}
