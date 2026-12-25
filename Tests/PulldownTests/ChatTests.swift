import Foundation
import Testing
@testable import PulldownCore

enum Helper {
    static var url: URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        return root.appendingPathComponent(".build/debug/pulldown-edit")
    }
}

final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [ClaudeEvent] = []
    var events: [ClaudeEvent] { lock.withLock { _events } }
    func add(_ e: ClaudeEvent) { lock.withLock { _events.append(e) } }
    var text: String { events.reduce("") { if case let .text(t) = $1 { $0 + t } else { $0 } } }
    var failure: ClaudeFailure? { events.lazy.compactMap { if case let .failed(f) = $0 { f } else { nil } }.first }
    var session: String? { events.lazy.compactMap { if case let .session(s) = $0 { s } else { nil } }.first }
}

@Suite struct ChatTests {
    @Test func helperPassesPlansAndReasons() async throws {
        let listener = try EditTool.Listener { p in
            guard p.token == "secret" else { return .init(accepted: false, message: "Wrong token") }
            do { let plan = try EditPlan.decode(p.plan); return .init(accepted: true, message: "ok \(plan.steps.count)") }
            catch { return .init(accepted: false, message: error.localizedDescription) }
        }
        func talk(_ token: String, _ plan: String) async throws -> String {
            let lines = [#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#,
                #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#,
                #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"propose_edit","arguments":\#(plan)}}"#].joined(separator: "\n") + "\n"
            let r = try await ChildProcess().run(Helper.url, [], environment: [EditTool.socketKey: listener.path, EditTool.tokenKey: token], input: Data(lines.utf8))
            #expect(r.output.split(separator: 10).count == 3)
            return String(decoding: r.output, as: UTF8.self)
        }
        #expect(try await talk("secret", #"{"input":"file_1","steps":[{"op":"remove_audio"}]}"#).contains("ok 1"))
        #expect(try await talk("secret", #"{"input":"file_1","steps":[{"op":"rm"}]}"#).contains("Unknown operation"))
        #expect(try await talk("guess", #"{"input":"file_1","steps":[]}"#).contains("Wrong token"))
    }

    @Test func readsTheStream() {
        let c = Collector()
        let p = StreamParser { c.add($0) }
        p.read(#"{"type":"system","subtype":"init","session_id":"s1"}"#)
        p.read(#"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"tool_use"}}}"#)
        p.read(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}"#)
        p.read("not json")
        p.read(#"{"type":"result","is_error":false,"session_id":"s1"}"#)
        p.end(status: 0, errors: "")
        #expect(c.events == [.session("s1"), .proposing, .text("Hi"), .session("s1")])
    }

    @Test func namesFailures() {
        #expect(StreamParser.failure("Not logged in · Please run /login", status: nil, resets: nil) == .signedOut)
        #expect(StreamParser.failure("You've hit your limit · resets 3pm", status: 429, resets: nil) == .limit(resets: nil))
        #expect(StreamParser.failure("Unable to connect to API (ENOTFOUND)", status: nil, resets: nil) == .offline)
        #expect(StreamParser.failure("There's an issue with the selected model (x)", status: 404, resets: nil) == .modelUnavailable)
    }
}

@Suite struct SceneTests {
    /// Three different pictures and one flash. Only the real changes count.
    @Test func findsCutsAndIgnoresFlashes() async throws {
        let url = try await Fixtures.make("scenes.mp4", ["-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30:duration=2", "-f", "lavfi", "-i", "mandelbrot=size=640x360:rate=30",
            "-f", "lavfi", "-i", "smptehdbars=size=640x360:rate=30:duration=2",
            "-filter_complex", "[1]trim=duration=2,setpts=PTS-STARTPTS,drawbox=t=fill:c=white:enable='between(t,1,1.05)',setsar=1[m];[0]setsar=1[a];[2]setsar=1[c];[a][m][c]concat=n=3:v=1:a=0"] + Fixtures.h264)
        let cuts = try await SceneDetector.scenes(in: Fixtures.tools.probe(url), tools: Fixtures.tools)
        #expect(cuts.count == 2, "\(cuts)")
        for (a, b) in zip(cuts, [2.0, 4.0]) { #expect(abs(a - b) < 0.1) }
    }

    @Test func oneShotHasNoCuts() async throws {
        let url = try await Fixtures.video()
        #expect(try await SceneDetector.scenes(in: Fixtures.tools.probe(url), tools: Fixtures.tools).isEmpty)
    }
}
