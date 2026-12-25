import AppKit
import Observation
import PulldownCore
import SwiftUI
import UniformTypeIdentifiers

enum PresetChoice: Hashable { case builtIn(PresetKind), saved(UUID) }

struct Notice: Identifiable, Equatable {
    let id = UUID()
    var text: String
}

@MainActor @Observable
final class AppModel {
    let settings = AppSettings()
    let themeFile = ThemeFile.load()
    let menu = AnchoredMenu()
    let player = PlayerModel()
    let queue = JobQueue()
    @ObservationIgnored private(set) lazy var chat = ChatModel(app: self)

    private(set) var tools: Toolchain?
    private(set) var toolsProblem: String?
    private(set) var files: [OpenFile] = []
    private(set) var currentID: String?
    private(set) var isOpening = false
    /// Where in the window the last file was dropped. The poster grows out of this point.
    private(set) var dropPoint: CGPoint?

    var choice: PresetChoice = .builtIn(.playAnywhere)
    /// False while Pulldown's own suggestion is selected.
    var choseByHand = false
    var allFiles = true
    var savedPresets: [SavedPreset] = PresetStore.load()
    var savingPreset: SavedPreset?
    /// The job started from the preset row, so its button can show the progress.
    private(set) var presetJob: Job?
    private(set) var refusals = 0

    var chatOpen = false
    var queueOpen = false
    var showsAllPresets = false
    var notice: Notice?
    var highlightedStep: Step?

    @ObservationIgnored var showAbout: (() -> Void)?
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var openTask: Task<Void, Never>?

    init() {
        tools = Toolchain.bundled()
        queue.tools = tools
        if tools == nil { toolsProblem = "ffmpeg is missing. Install Pulldown again." }
        queue.onFinish = { [weak self] job in self?.jobEnded(job) }
        if settings.stored.customFFmpeg != nil { Task { await applyCustomFFmpeg() } }
    }

    // MARK: Files

    var current: OpenFile? { files.first { $0.id == currentID } }

    static let types: [UTType] = [.movie, .audio, .gif, UTType(filenameExtension: "mkv") ?? .movie, UTType(filenameExtension: "webm") ?? .movie]

    func openPanel(adding: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.types
        panel.allowsOtherFileTypes = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { open(panel.urls, adding: adding) }
    }

    /// Opens files. They replace the open ones, unless `adding`.
    func open(_ urls: [URL], at point: CGPoint? = nil, adding: Bool = false) {
        let urls = urls.filter { url in !adding || !files.contains { $0.media.url == url } }
        guard let tools else { show(toolsProblem ?? ""); return }
        guard !urls.isEmpty else { return }
        openTask?.cancel()
        isOpening = true
        dropPoint = point
        openTask = Task {
            var opened: [OpenFile] = []
            var problem: String?
            for url in urls {
                do {
                    let media = try await tools.probe(url)
                    let poster = await tools.frame(media, at: 0, height: min(1080, media.video?.height ?? 0)).flatMap(NSImage.init(data:))
                    if Task.isCancelled { return }
                    opened.append(OpenFile(id: "file_\(nextID)", media: media, poster: poster))
                    nextID += 1
                } catch { problem = error.localizedDescription }
            }
            if Task.isCancelled { return }
            isOpening = false
            if let problem { show(problem) }
            guard let first = opened.first else { return }
            if !adding { files.forEach { $0.close() } }
            animate(.spatial) {
                files = adding ? files + opened : opened
                allFiles = files.count > 1
                select(first)
            }
            opened.forEach { $0.load(tools) }
            NSDocumentController.shared.noteNewRecentDocumentURL(first.media.url)
        }
    }

    func select(_ file: OpenFile) {
        guard currentID != file.id else { return }
        menu.close()
        animate(.spatial) {
            currentID = file.id
            presetJob = nil
            showsAllPresets = false
            if !choseByHand || problem(choice, file) != nil {
                choice = .builtIn(Presets.suggested(file.media)[0])
                choseByHand = false
            }
        }
        player.load(file.playable)
        updateKept()
    }

    func close(_ file: OpenFile) {
        file.close()
        let index = files.firstIndex { $0.id == file.id } ?? 0
        animate(.spatial) {
            files.removeAll { $0.id == file.id }
            if files.count < 2 { allFiles = false }
            if currentID == file.id {
                if files.isEmpty { currentID = nil } else { select(files[min(index, files.count - 1)]) }
            }
        }
        if files.isEmpty { player.load(nil) }
    }

    func playableChanged() { if let url = current?.playable { player.load(url) } }

    // MARK: The edit on screen

    /// The plan of the chat's card if one is waiting, otherwise what the preset row says.
    var shownPlan: CheckedPlan? {
        if chatOpen, let card = chat.activeCard, card.checked?.input == current?.media { return card.checked }
        return nil
    }

    var kept: [TimeSpan] {
        guard let file = current else { return [] }
        if let plan = shownPlan { return plan.kept }
        return [effectiveTrim(file)]
    }

    /// With a saved preset that has its own trim, the strip shows that one.
    private func effectiveTrim(_ file: OpenFile) -> TimeSpan {
        if case .saved = choice, !file.isTrimmed, let plan = try? checkedPlan(file).get(), plan.kept.count == 1 { return plan.kept[0] }
        return file.trim
    }

    func updateKept() { player.kept = kept }

    func setTrim(start: Double? = nil, end: Double? = nil) {
        guard let file = current else { return }
        var t = shownPlan?.kept.first.flatMap { shownPlan?.kept.count == 1 ? $0 : nil } ?? file.trim
        let least = min(0.1, file.media.duration)
        if let start { t.start = start.clamped(0, t.end - least) }
        if let end { t.end = end.clamped(t.start + least, file.media.duration) }
        if let card = chat.activeCard, shownPlan != nil, shownPlan?.kept.count == 1 {
            card.setTrim(t, duration: file.media.duration)
        } else {
            file.trim = t
            if !choseByHand, file.isTrimmed, choice != .builtIn(.trim) { animate(.base) { choice = .builtIn(.trim) } }
            if presetJob?.isActive == false { animate(.base) { presetJob = nil } }
            if let tools { file.updateKeyframe(tools) }
        }
        updateKept()
    }

    func resetTrim() { if let d = current?.media.duration { animate(.base) { setTrim(end: d); setTrim(start: 0) } } }

    // MARK: Presets

    func choose(_ new: PresetChoice) {
        guard let file = current else { return }
        if let problem = problem(new, file) { refuse(problem); return }
        animate(.base) {
            choice = new
            choseByHand = true
            presetJob = nil
        }
        updateKept()
    }

    func problem(_ choice: PresetChoice, _ file: OpenFile) -> String? {
        switch choice {
        case let .builtIn(kind): return Presets.problem(kind, file.media)
        case let .saved(id):
            guard let preset = savedPresets.first(where: { $0.id == id }) else { return "This preset was deleted" }
            do { _ = try PlanCheck.check(preset.plan(input: file.id), files: infos, capabilities: capabilities); return nil }
            catch { return error.localizedDescription }
        }
    }

    var infos: [String: MediaInfo] { Dictionary(files.map { ($0.id, $0.media) }, uniquingKeysWith: { a, _ in a }) }
    var capabilities: Capabilities { tools?.capabilities ?? .init() }

    func plan(_ file: OpenFile) -> EditPlan {
        switch choice {
        case let .builtIn(kind):
            return Presets.plan(kind, settings.stored.options, input: file.id, media: file.media, trim: file.isTrimmed ? file.trim : nil)
        case let .saved(id):
            var plan = savedPresets.first { $0.id == id }?.plan(input: file.id) ?? EditPlan(input: file.id, steps: [])
            if file.isTrimmed {
                plan.steps.removeAll { if case .trim = $0 { true } else { false } }
                plan.steps.insert(.trim(start: file.trim.start > 0.001 ? file.trim.start : nil, end: file.trim.end < file.media.duration - 0.001 ? file.trim.end : nil, mode: .exact), at: 0)
            }
            return plan
        }
    }

    func checkedPlan(_ file: OpenFile) -> Result<CheckedPlan, PlanError> {
        do { return .success(try PlanCheck.check(plan(file), files: infos, capabilities: capabilities)) }
        catch let e as PlanError { return .failure(e) }
        catch { return .failure(PlanError(error.localizedDescription)) }
    }

    var title: String {
        switch choice {
        case let .builtIn(kind): kind.title
        case let .saved(id): savedPresets.first { $0.id == id }?.name ?? "Preset"
        }
    }

    var runsOnAll: Bool { allFiles && files.count > 1 }

    func run() {
        guard let file = current, presetJob?.isActive != true else { return }
        let targets = runsOnAll ? files : [file]
        var started: [Job] = []
        var problem: String?
        for target in targets {
            switch checkedPlan(target) {
            case let .success(plan): started.append(queue.add(plan, title: title))
            case let .failure(e): problem = e.reason
            }
        }
        if let problem { refuse(problem) }
        animate(.base) {
            presetJob = started.count == 1 ? started.first : nil
            if started.count > 1 { queueOpen = true }
        }
    }

    func dismissPresetJob() { animate(.base) { presetJob = nil } }

    func refuse(_ reason: String) {
        refusals += 1
        show(reason)
    }

    func savePresets() {
        do { try PresetStore.save(savedPresets) } catch { show("The preset couldn’t be saved.") }
    }

    func offerSaving(_ plan: EditPlan, name: String) {
        animate(.base) { savingPreset = SavedPreset(name: name, steps: plan.steps, container: plan.container) }
    }

    // MARK: Jobs

    private func jobEnded(_ job: Job) {
        if job.state == .finished, !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        chat.jobEnded(job)
    }

    func showInFinder(_ job: Job) {
        guard let url = job.output, FileManager.default.fileExists(atPath: url.path) else { show("The file has been moved or deleted."); return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: Panels and messages

    func toggleChat() {
        animate(.spatial) { chatOpen.toggle() }
        if chatOpen { chat.opened() }
        updateKept()
    }

    func toggleQueue() { animate(.spatial) { queueOpen.toggle() } }

    func show(_ text: String) {
        guard !text.isEmpty else { return }
        let new = Notice(text: text)
        animate(.base) { notice = new }
        Task {
            try? await Task.sleep(for: .seconds(5))
            if notice?.id == new.id { animate(.base) { notice = nil } }
        }
    }

    // MARK: Own ffmpeg

    func applyCustomFFmpeg() async {
        if let path = settings.stored.customFFmpeg {
            do {
                tools = try await Toolchain.custom(URL(fileURLWithPath: path))
                toolsProblem = nil
            } catch {
                toolsProblem = error.localizedDescription
                tools = Toolchain.bundled()
            }
        } else {
            tools = Toolchain.bundled()
            toolsProblem = tools == nil ? "ffmpeg is missing. Install Pulldown again." : nil
        }
        if !capabilities.x264, settings.stored.options.quality == .best { settings.stored.options.quality = .high }
        queue.tools = tools
    }
}
