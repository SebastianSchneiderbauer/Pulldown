import AppKit
import Network
import Observation
import PulldownCore
import SwiftUI

/// An edit waiting to run, running or done. Follow-ups change the same card.
@MainActor @Observable
final class PlanCard: Identifiable {
    nonisolated let id = UUID()
    private(set) var plan: EditPlan
    private(set) var checked: CheckedPlan?
    /// The files as they were when the plan was made, so the card outlives closing them.
    var infos: [String: MediaInfo]
    let capabilities: Capabilities
    var job: Job?
    private(set) var refusals = 0
    private(set) var refusal: String?
    @ObservationIgnored var pendingEdit: (() -> Void)?

    init(plan: EditPlan, checked: CheckedPlan, infos: [String: MediaInfo], capabilities: Capabilities) {
        self.plan = plan
        self.checked = checked
        self.infos = infos
        self.capabilities = capabilities
    }

    var name: String { infos[plan.input]?.name ?? "" }

    /// Takes a changed plan if it passes the checks; otherwise the card shakes and says why.
    @discardableResult
    func update(_ new: EditPlan) -> Bool {
        do {
            let result = try PlanCheck.check(new, files: infos, capabilities: capabilities)
            animate(.base) { plan = new; checked = result; refusal = nil }
            return true
        } catch {
            refusals += 1
            animate(.base) { refusal = error.localizedDescription }
            return false
        }
    }

    func replace(_ index: Int, with step: Step) -> Bool {
        var new = plan
        guard new.steps.indices.contains(index) else { return false }
        new.steps[index] = step
        return update(new)
    }

    /// The trim handles move the card's own trim.
    func setTrim(_ t: TimeSpan, duration: Double) {
        var new = plan
        var mode = CutMode.exact
        let index = new.steps.firstIndex { if case let .trim(_, _, m) = $0 { mode = m; return true } else { return false } }
        let step = Step.trim(start: t.start > 0.001 ? t.start : nil, end: t.end < duration - 0.001 ? t.end : nil, mode: mode)
        if let index { new.steps[index] = step } else { new.steps.insert(step, at: 0) }
        update(new)
    }
}

@MainActor @Observable
final class ChatMessage: Identifiable {
    enum Role { case person, claude }
    nonisolated let id = UUID()
    let role: Role
    /// Everything that has arrived, and the part already shown. Shown text runs smoothly behind.
    var text: String
    var shown: String
    var status: String?
    var card: PlanCard?
    var failure: ClaudeFailure?
    var answers: [String] = []
    var isLive = false
    var footer: String?
    var file: String?
    @ObservationIgnored fileprivate var pacing = false

    init(_ role: Role, _ text: String = "") {
        self.role = role
        self.text = text
        shown = text
    }

    /// Splits off the tappable answers, written as [[answer]] on their own lines.
    static func split(_ raw: String) -> (text: String, answers: [String]) {
        var answers: [String] = []
        var rest = raw[...], text = ""
        while let open = rest.range(of: "[[") {
            text += rest[..<open.lowerBound]
            guard let close = rest.range(of: "]]", range: open.upperBound..<rest.endIndex) else { rest = ""; break }
            let answer = rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !answer.isEmpty { answers.append(answer) }
            rest = rest[close.upperBound...]
        }
        text += rest
        // A single bracket at the end may be the start of an answer that is still arriving.
        if text.hasSuffix("[") { text.removeLast() }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), answers)
    }

    func receive(_ delta: String) {
        text += delta
        pace()
    }

    /// Each frame shows a share of what is waiting, so bursts become a steady flow.
    private func pace() {
        guard !pacing else { return }
        pacing = true
        Task {
            while true {
                let goal = Self.split(text).text
                if Motion.reduce { shown = goal; break }
                if !goal.hasPrefix(shown) { shown = goal }
                let gap = goal.count - shown.count
                if gap == 0 { break }
                shown += goal.dropFirst(shown.count).prefix(max(1, Int((Double(gap) * 0.14).rounded(.up))))
                try? await Task.sleep(for: .milliseconds(16))
            }
            pacing = false
        }
    }
}

struct WaitingMessage: Identifiable, Equatable {
    let id = UUID()
    var text: String
}

@MainActor @Observable
final class ChatModel {
    @ObservationIgnored unowned let app: AppModel
    private(set) var messages: [ChatMessage] = []
    private(set) var waiting: [WaitingMessage] = []
    var draft = ""
    var focusRequests = 0
    var pickerOpen = false
    /// Where the picker and its chip are in the window, so a click elsewhere closes it.
    @ObservationIgnored var pickerFrame = CGRect.zero
    @ObservationIgnored var pickerChipFrame = CGRect.zero
    private(set) var isWorking = false
    private(set) var isOffline = false
    /// Nil until checked.
    private(set) var problem: ClaudeFailure?
    private(set) var unavailable: Set<String> = []
    let models: [ClaudeModel]

    @ObservationIgnored private var claude: ClaudeCode?
    @ObservationIgnored private var listener: EditTool.Listener?
    @ObservationIgnored private var session: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var token = ""
    @ObservationIgnored private var refusedPlans = 0
    @ObservationIgnored private let network = NWPathMonitor()

    static let efforts = ["low": "Low", "medium": "Medium", "high": "High", "xhigh": "Extra high", "max": "Max"]

    init(app: AppModel) {
        self.app = app
        models = Resources.url("models", "json").flatMap { try? JSONDecoder().decode([ClaudeModel].self, from: Data(contentsOf: $0)) } ?? []
        network.pathUpdateHandler = { [weak self] path in
            let offline = path.status == .unsatisfied
            Task { @MainActor in if self?.isOffline != offline { animate(.base) { self?.isOffline = offline } } }
        }
        network.start(queue: .global(qos: .utility))
    }

    var model: ClaudeModel { models.first { $0.id == app.settings.stored.model } ?? models[0] }

    /// The chosen effort, or the nearest lower one the model has.
    var effort: String {
        let order = ["low", "medium", "high", "xhigh", "max"]
        let wish = order.firstIndex(of: app.settings.stored.effort) ?? 1
        return model.efforts.last { (order.firstIndex(of: $0) ?? 0) <= wish } ?? model.efforts.first ?? "medium"
    }

    var choiceTitle: String { "\(model.name) · \(Self.efforts[effort] ?? effort)" }

    /// The newest card that hasn't run yet.
    var activeCard: PlanCard? { messages.last { $0.card != nil }?.card.flatMap { $0.job == nil ? $0 : nil } }

    func opened() {
        focusRequests += 1
        Task { await check() }
    }

    /// Looks for Claude Code and asks it whether someone is signed in.
    func check() async {
        guard let executable = ClaudeCode.locate() else { animate(.base) { problem = .notInstalled }; return }
        guard let helper = ClaudeCode.helperURL() else { animate(.base) { problem = .other("The edit tool is missing. Install Pulldown again.") }; return }
        let code = ClaudeCode(executable: executable, helper: helper)
        claude = code
        let signedIn = await code.isSignedIn()
        animate(.base) { problem = signedIn ? nil : .signedOut }
    }

    /// Opens Anthropic's own sign-in. Pulldown only starts it and looks at the result.
    func signIn() {
        guard let executable = ClaudeCode.locate() else { return }
        app.show("Finish signing in in the browser.")
        Task {
            _ = try? await ChildProcess().run(executable, ["auth", "login"], environment: ClaudeCode.environment(), directory: AppPaths.claude)
            await check()
        }
    }

    var suggestions: [String] {
        guard let m = app.current?.media else { return [] }
        if let i = m.image {
            var out = [i.format == .jpeg ? "Turn it into a PNG" : "Turn it into a JPEG"]
            if max(i.width, i.height) > 2200 { out.append("Make it 2000 pixels wide") }
            if app.files.count > 1 { out.append("Put all images into one PDF") }
            return out + ["Make it look like an old photo", "Crop it to a square", "Make it smaller than 500 KB"].prefix(3 - out.count)
        }
        if m.video == nil { return ["Remove the background noise", "Turn it into an MP3", "Cut the last 10 seconds", "Fade out at the end"].filter { m.duration > 15 || !$0.contains("10") }.prefix(3).map { $0 } }
        var out: [String] = []
        if m.duration > 20 { out.append("Cut the last 10 seconds") }
        out.append("Make it look like an old film")
        if let v = m.video, v.width > v.height { out.append("Crop it to portrait for a story") }
        if m.size > 25_000_000 { out.append("Make it fit into 25 MB") }
        if m.hasAudio { out.append("Remove the sound") }
        out.append("Make it twice as fast")
        return Array(out.prefix(3))
    }

    // MARK: Sending

    func submit(_ text: String? = nil) {
        let message = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        // Offline, the draft stays where it is.
        guard !isOffline, problem == nil || problem == .limit(resets: nil), app.current != nil else { app.show(isOffline ? "You’re offline. Your message is kept." : app.current == nil ? "Open a file first." : "The chat isn’t ready yet."); return }
        if text == nil { draft = "" }
        if isWorking { animate(.base) { waiting.append(WaitingMessage(text: message)) }; return }
        start(message)
    }

    func editWaiting(_ w: WaitingMessage) {
        animate(.base) { waiting.removeAll { $0.id == w.id } }
        draft = draft.isEmpty ? w.text : w.text + "\n" + draft
        focusRequests += 1
    }

    func removeWaiting(_ w: WaitingMessage) { animate(.base) { waiting.removeAll { $0.id == w.id } } }

    private func start(_ text: String, shownAs label: String? = nil) {
        guard let claude, let file = app.current else { return }
        let mine = ChatMessage(.person, label ?? text)
        mine.file = file.media.name
        let reply = ChatMessage(.claude)
        reply.isLive = true
        reply.status = "Reading the file details"
        reply.footer = choiceTitle
        animate(.base) {
            messages.last?.answers = []
            messages += [mine, reply]
            isWorking = true
        }
        token = UUID().uuidString
        refusedPlans = 0
        let token = token, model = model.id, effort = effort, session = session
        let prompt = context() + "\n\n[Message]\n" + text
        task = Task {
            do {
                let listener = try self.listener ?? makeListener()
                self.listener = listener
                try await claude.send(prompt, model: model, effort: effort, session: session, socket: listener.path, token: token, capabilities: app.capabilities) { event in
                    Task { @MainActor in self.handle(event, reply, model: model, token: token) }
                }
                // Let the last events, which hop to the main actor one by one, arrive first.
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(30))
            } catch is CancellationError {
                if reply.text.isEmpty, reply.card == nil { reply.receive("Stopped.") }
            } catch { reply.failure = .other("Claude Code couldn’t be started.") }
            finish(reply, token: token)
        }
    }

    private func finish(_ reply: ChatMessage, token: String) {
        guard token == self.token else { return }
        self.token = ""
        task = nil
        animate(.base) {
            reply.isLive = false
            reply.status = nil
            reply.answers = ChatMessage.split(reply.text).answers
            isWorking = false
        }
        if reply.failure == nil, let next = waiting.first {
            animate(.base) { _ = waiting.removeFirst() }
            start(next.text)
        }
    }

    func stop() { task?.cancel() }

    private func handle(_ event: ClaudeEvent, _ reply: ChatMessage, model: String, token: String) {
        guard token == self.token else { return }
        switch event {
        case let .session(id): session = id
        case .thinking: animate(.base) { reply.status = "Thinking it through" }
        case .proposing: animate(.base) { reply.status = "Writing the edit plan" }
        case let .text(t):
            if reply.status != nil { animate(.base) { reply.status = nil } }
            reply.receive(t)
        case let .failed(f):
            if f == .modelUnavailable { unavailable.insert(model) }
            if f == .signedOut { problem = f }
            // Claude Code may have streamed the same words as text already.
            animate(.base) { reply.failure = f; reply.text = ""; reply.shown = "" }
        }
    }

    // MARK: Plans

    private func makeListener() throws -> EditTool.Listener {
        try EditTool.Listener { [weak self] proposal in
            await self?.receive(proposal) ?? .init(accepted: false, message: "Pulldown is closing.")
        }
    }

    private func receive(_ p: EditTool.Proposal) -> EditTool.Verdict {
        guard !p.token.isEmpty, p.token == token, let reply = messages.last, reply.role == .claude else { return .init(accepted: false, message: "This message was stopped.") }
        do {
            let plan = try EditPlan.decode(p.plan)
            let infos = app.infos
            let checked = try PlanCheck.check(plan, files: infos, capabilities: app.capabilities)
            if app.currentID != plan.input, let file = app.files.first(where: { $0.id == plan.input }) { app.select(file) }
            let card: PlanCard
            if let old = activeCard, old.plan.input == plan.input {
                card = old
                card.infos = infos
                card.update(plan)
            } else {
                card = PlanCard(plan: plan, checked: checked, infos: infos, capabilities: app.capabilities)
            }
            animate(.base) {
                for m in messages where m.card === card && m !== reply { m.card = nil }
                reply.card = card
                reply.status = nil
            }
            app.updateKept()
            if app.settings.stored.planMode == .auto {
                run(card)
                return .init(accepted: true, message: "The plan passed the checks and is running now, because the person chose Auto mode. The result will be a new file next to the original.")
            }
            return .init(accepted: true, message: "The plan passed the checks and is shown to the person. It runs when they press Run.")
        } catch {
            refusedPlans += 1
            animate(.base) { reply.status = "Correcting the plan" }
            let stop = refusedPlans > 2 ? " That was the last try. Don’t propose again. Tell the person in plain words what didn’t work." : ""
            return .init(accepted: false, message: error.localizedDescription + stop)
        }
    }

    func run(_ card: PlanCard) {
        let refused = card.refusals
        card.pendingEdit?()
        guard card.refusals == refused else { return }
        guard let checked = card.checked, card.job == nil || card.job?.isActive == false else { return }
        animate(.base) { card.job = app.queue.add(checked, title: Self.title(card)) }
        app.updateKept()
    }

    static func title(_ card: PlanCard) -> String {
        card.plan.steps.first.map { $0.words(duration: 0) { card.infos[$0]?.name ?? $0 } } ?? "Change to \(card.plan.container?.title ?? "")"
    }

    func jobEnded(_ job: Job) {}

    /// "Fix with Claude": sends the plan and the end of the log along.
    func fix(_ job: Job) {
        let plan = (try? JSONEncoder().encode(job.plan.plan)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // Claude gets file names, never the folders they are in.
        let folder = job.plan.input.url.deletingLastPathComponent().path
        let log = String(job.log.suffix(3000)).replacingOccurrences(of: folder + "/", with: "").replacingOccurrences(of: home, with: "~")
        guard !isWorking, problem == nil else { return }
        if !app.chatOpen { app.toggleChat() }
        start("This plan failed when it ran:\n\(plan)\n\nThe end of the ffmpeg log:\n\(log)\n\nPropose a plan that works, or say what is wrong with the file.", shownAs: "Fix this edit")
    }

    func newConversation() {
        stop()
        token = ""
        session = nil
        animate(.base) { messages = []; waiting = []; isWorking = false }
        app.updateKept()
    }

    /// The details that go with every message: names and technical facts, never the video.
    private func context() -> String {
        guard let file = app.current else { return "[No file is open]" }
        var lines = ["[Open files]"] + app.files.map { $0.details(current: $0.id == file.id) }
        if file.media.image != nil {
            if let card = activeCard, let data = try? JSONEncoder().encode(card.plan) { lines.append("The plan on screen, including changes the person made by hand: " + String(decoding: data, as: UTF8.self)) }
            return lines.joined(separator: "\n")
        }
        let trim = file.isTrimmed ? "\(Format.number(file.trim.start)) to \(Format.number(file.trim.end))" : "none"
        lines.append("Playhead: \(Format.number(app.player.time)). Selection: \(trim).")
        if let card = activeCard, let data = try? JSONEncoder().encode(card.plan) {
            lines.append("The plan on screen, including changes the person made by hand: " + String(decoding: data, as: UTF8.self))
        }
        return lines.joined(separator: "\n")
    }
}
