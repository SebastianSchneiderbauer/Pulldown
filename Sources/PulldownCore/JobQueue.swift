import Foundation
import Observation

@MainActor @Observable
public final class Job: Identifiable {
    public enum State: Equatable { case waiting, running, finished, failed(String), cancelled }
    public nonisolated let id = UUID()
    public let title: String
    public let plan: CheckedPlan
    public internal(set) var state: State = .waiting
    /// 0 to 1.
    public internal(set) var progress = 0.0
    public internal(set) var remaining: Double?
    public internal(set) var output: URL?
    public internal(set) var outputSize: Int64?
    public internal(set) var log = ""
    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var started = Date.now

    init(title: String, plan: CheckedPlan) { self.title = title; self.plan = plan }

    public var isActive: Bool { state == .waiting || state == .running }
}

/// One encode at a time. Jobs that only copy streams, and images, may run beside it.
@MainActor @Observable
public final class JobQueue {
    public private(set) var jobs: [Job] = []
    @ObservationIgnored public var tools: Toolchain?
    @ObservationIgnored public var onFinish: ((Job) -> Void)?

    public init(tools: Toolchain? = nil) { self.tools = tools }

    public var active: [Job] { jobs.filter(\.isActive) }

    @discardableResult
    public func add(_ plan: CheckedPlan, title: String) -> Job {
        let job = Job(title: title, plan: plan)
        jobs.append(job)
        advance()
        return job
    }

    public func cancel(_ job: Job) {
        guard job.isActive else { return }
        let wasRunning = job.state == .running
        job.state = .cancelled
        job.remaining = nil
        job.task?.cancel()
        if !wasRunning { onFinish?(job) }
        advance()
    }

    public func cancelAll() { for job in active { cancel(job) } }
    public func remove(_ job: Job) { cancel(job); jobs.removeAll { $0.id == job.id } }
    public func clearFinished() { jobs.removeAll { !$0.isActive } }

    /// For quitting: stops everything and waits until the partial files are gone.
    public func shutDown() async {
        let tasks = jobs.compactMap(\.task)
        cancelAll()
        for t in tasks { await t.value }
    }

    private func advance() {
        let running = jobs.filter { $0.state == .running }
        var encoding = running.contains { !$0.plan.isLight }
        var copies = running.count { $0.plan.isLight }
        for job in jobs where job.state == .waiting {
            if job.plan.isLight {
                guard copies < 3 else { continue }
                copies += 1
            } else {
                guard !encoding else { continue }
                encoding = true
            }
            start(job)
        }
    }

    private func start(_ job: Job) {
        job.state = .running
        job.started = .now
        guard let tools else { job.state = .failed("ffmpeg is missing. Install Pulldown again."); onFinish?(job); return }
        let plan = job.plan
        job.task = Task { [weak self, weak job] in
            var state = Job.State.finished
            do {
                let url = try await Runner.run(plan, tools: tools) { fraction in
                    Task { @MainActor in job?.advance(to: fraction) }
                } log: { text in Task { @MainActor in job?.log = text } }
                guard let job else { return }
                job.output = url
                job.outputSize = Output.size(url)
            } catch is CancellationError { state = .cancelled }
            catch { state = .failed(error.localizedDescription) }
            guard let self, let job else { return }
            // A job that finished in the same moment it was cancelled still counts as finished: its file exists.
            if job.state == .running || job.output != nil { job.state = state }
            if state == .finished { job.progress = 1 }
            job.remaining = nil
            self.onFinish?(job)
            self.advance()
        }
    }
}

extension Job {
    fileprivate func advance(to fraction: Double) {
        guard state == .running, fraction >= progress else { return }
        progress = fraction
        let elapsed = Date.now.timeIntervalSince(started)
        // The first moments say little about the rest.
        if elapsed > 1.5, fraction > 0.02 { remaining = elapsed / fraction * (1 - fraction) }
    }
}

public struct JobError: Error, LocalizedError {
    public let errorDescription: String?
}

/// Runs one checked plan: ffmpeg into a temporary file, then the rename.
public enum Runner {
    public static func run(_ plan: CheckedPlan, tools: Toolchain, progress: @escaping @Sendable (Double) -> Void = { _ in },
                           log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> URL {
        let folder = plan.input.url.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            throw JobError(errorDescription: "Pulldown can’t save into “\(folder.lastPathComponent)”. Move the file to another folder and try again.")
        }
        if plan.still != nil { return try await Stills.run(plan, tools: tools, progress: progress, log: log) }
        var scale = 1.0
        var plan = plan
        for attempt in 1...6 {
            try Task.checkCancellation()
            let partial = Output.partial(plan)
            Output.register(partial)
            defer { Output.discard(partial) }
            if plan.frames == .all { try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: false) }
            let args = Arguments.build(plan, output: partial, rateScale: scale)
            let length = plan.duration
            let result = try await ChildProcess().run(tools.ffmpeg, args) { line in
                if let t = Progress.time(line) { progress((t / length).clamped(0, 0.99)) }
            }
            log("ffmpeg " + args.joined(separator: " ") + "\n\n" + result.errors)
            try Task.checkCancellation()
            guard result.status == 0 else { throw JobError(errorDescription: reason(result.errors)) }
            let size = Output.size(partial) ?? 0
            guard size > 0 else { throw JobError(errorDescription: "ffmpeg wrote an empty file.") }
            if let limit = plan.limitBytes, size > limit {
                // The hardware encoder treats the bit rate as a wish. Ask for less and try again.
                // It also has a lowest rate for every picture size, so then the picture shrinks as well.
                scale = max(0.3, scale * Double(limit) / Double(size) * 0.93)
                if attempt >= 2, plan.keepsVideo, min(plan.width, plan.height) > 120 {
                    plan.width = plan.width * 3 / 8 * 2
                    plan.height = plan.height * 3 / 8 * 2
                }
                continue
            }
            if plan.frames == .one, plan.container != .png { try await Stills.convert(partial, to: plan.container, tools: tools) }
            return try Output.finish(partial, plan)
        }
        throw JobError(errorDescription: "The video doesn’t fit into this size. Choose a larger limit or a shorter part.")
    }

    /// The one line of an ffmpeg log that helps a person.
    static func reason(_ log: String) -> String {
        let known: [(String, String)] = [
            ("No space left on device", "The disk is full."),
            ("Permission denied", "Pulldown isn’t allowed to read or save this file."),
            ("Operation not permitted", "Pulldown isn’t allowed to read or save this file."),
            ("No such file or directory", "The original file has been moved or deleted."),
            ("Invalid data found", "The file is damaged, or not what its name says."),
            ("moov atom not found", "The file is incomplete. The recording or download may have stopped early."),
            ("Error while opening encoder", "The video encoder can’t handle this size or format."),
            ("No such filter", "Your own ffmpeg doesn’t have this effect. The bundled one does."),
            ("Decoder not found", "The bundled ffmpeg can’t read this format."),
        ]
        return known.first { log.contains($0.0) }?.1 ?? "ffmpeg couldn’t finish this file."
    }
}
