import Foundation

/// Runs one child process with a list of arguments. Cancelling the task stops the process.
public final class ChildProcess: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false

    public struct Result: Sendable {
        public var status: Int32
        public var output: Data
        public var errors: String
    }

    public init() {}

    public func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if process.isRunning { process.terminate() }
        let pid = process.processIdentifier
        guard pid > 0 else { return }
        // ffmpeg normally stops at once. If it doesn't, don't let it linger.
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in if process.isRunning { kill(pid, SIGKILL) } }
    }

    /// `onLine` gets each line of standard output as it arrives, `onData` the raw bytes; otherwise the output is collected.
    public func run(_ tool: URL, _ arguments: [String], environment: [String: String]? = nil, directory: URL? = nil,
                    input: Data? = nil, onLine: (@Sendable (String) -> Void)? = nil,
                    onData: ((Data) -> Void)? = nil) async throws -> Result {
        process.executableURL = tool
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let directory { process.currentDirectoryURL = directory }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let stdin = input.map { _ in Pipe() }
        process.standardInput = stdin ?? FileHandle.nullDevice

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Result, Error>) in
                let group = DispatchGroup()
                let box = Box()
                group.enter() // process exit
                process.terminationHandler = { _ in group.leave() }
                do {
                    lock.lock(); defer { lock.unlock() }
                    if cancelled { throw CancellationError() }
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    c.resume(throwing: error)
                    return
                }
                if let stdin, let input {
                    DispatchQueue.global().async {
                        // The process may quit before reading everything; that must not kill the app.
                        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                        try? stdin.fileHandleForWriting.write(contentsOf: input)
                        try? stdin.fileHandleForWriting.close()
                    }
                }
                group.enter()
                DispatchQueue.global().async {
                    var buffer = Data()
                    while case let chunk = out.fileHandleForReading.availableData, !chunk.isEmpty {
                        if let onData { onData(chunk); continue }
                        buffer.append(chunk)
                        guard let onLine else { continue }
                        while let nl = buffer.firstIndex(of: 10) {
                            onLine(String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self))
                            buffer = Data(buffer[(nl + 1)...])
                        }
                    }
                    if let onLine, !buffer.isEmpty { onLine(String(decoding: buffer, as: UTF8.self)); buffer = Data() }
                    box.output = buffer
                    group.leave()
                }
                group.enter()
                DispatchQueue.global().async {
                    var text = Data()
                    while case let chunk = err.fileHandleForReading.availableData, !chunk.isEmpty {
                        text.append(chunk)
                        if text.count > 200_000 { text = Data(text.suffix(100_000)) }
                    }
                    box.errors = String(decoding: text, as: UTF8.self)
                    group.leave()
                }
                group.notify(queue: .global()) { [self] in
                    c.resume(returning: Result(status: process.terminationStatus, output: box.output, errors: box.errors))
                }
            }
        } onCancel: { self.cancel() }
    }

    private final class Box: @unchecked Sendable { var output = Data(); var errors = "" }
}

/// The ffmpeg and ffprobe in use: the bundled pair, or the person's own.
public struct Toolchain: Sendable, Equatable {
    public var ffmpeg: URL
    public var ffprobe: URL
    public var capabilities: Capabilities

    public init(ffmpeg: URL, ffprobe: URL, capabilities: Capabilities = .init()) {
        self.ffmpeg = ffmpeg; self.ffprobe = ffprobe; self.capabilities = capabilities
    }

    /// Inside the app bundle, or `vendor/ffmpeg/bin` during development.
    public static func bundled() -> Toolchain? {
        var folders: [URL] = []
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent() {
            folders.append(exe.deletingLastPathComponent().appendingPathComponent("Helpers"))
        }
        #if DEBUG // A release must not carry the path of the folder it was built in.
        var here = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { here.deleteLastPathComponent() }
        folders.append(here.appendingPathComponent("vendor/ffmpeg/bin"))
        #endif
        return folders.lazy.compactMap { pair(in: $0) }.first
    }

    static func pair(in folder: URL) -> Toolchain? {
        let a = folder.appendingPathComponent("ffmpeg"), b = folder.appendingPathComponent("ffprobe")
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: a.path), fm.isExecutableFile(atPath: b.path) else { return nil }
        return Toolchain(ffmpeg: a, ffprobe: b)
    }

    /// Checks the person's own ffmpeg: it needs an ffprobe beside it, and x264 unlocks "Best compression".
    public static func custom(_ ffmpeg: URL) async throws -> Toolchain {
        guard var tools = pair(in: ffmpeg.deletingLastPathComponent()), ffmpeg.lastPathComponent == "ffmpeg" else {
            throw ProbeError("Choose a file named ffmpeg with ffprobe in the same folder.")
        }
        let result = try await ChildProcess().run(tools.ffmpeg, ["-hide_banner", "-encoders"])
        let list = String(decoding: result.output, as: UTF8.self)
        guard result.status == 0, list.contains("h264_videotoolbox") else {
            throw ProbeError("This ffmpeg doesn’t support Apple’s video encoder, which Pulldown needs.")
        }
        tools.capabilities.x264 = list.contains("libx264 ")
        return tools
    }

    public func probe(_ url: URL) async throws -> MediaInfo {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw ProbeError("Pulldown can’t open \(url.lastPathComponent). It may have been moved, or access isn’t allowed.")
        }
        if let image = Stills.inspect(url) { return image }
        let result = try await ChildProcess().run(ffprobe, ["-v", "error"] + Arguments.safe + [
            "-print_format", "json", "-show_format", "-show_streams", "file:" + url.path])
        guard result.status == 0 else { throw ProbeError("\(url.lastPathComponent) isn’t a video, sound or image file Pulldown can read.") }
        return try MediaInfo.parse(result.output, url: url)
    }

    /// One frame as JPEG data, scaled to `height`.
    public func frame(_ media: MediaInfo, at time: Double, height: Int) async -> Data? {
        guard let v = media.video else { return nil }
        let args = Arguments.base + Arguments.safe + ["-ss", Format.number(max(0, time)), "-i", "file:" + media.url.path, "-map", "0:\(v.index)",
            "-frames:v", "1", "-vf", "scale=\(max(2, height * v.width / v.height / 2 * 2)):\(height),setsar=1", "-q:v", "4", "-c:v", "mjpeg",
            "-pix_fmt", "yuvj420p", "-f", "image2pipe", "pipe:1"]
        guard let r = try? await ChildProcess().run(ffmpeg, args), r.status == 0, !r.output.isEmpty else { return nil }
        return r.output
    }

    /// The last keyframe at or before `time`: where a fast trim really starts.
    public func keyframe(_ media: MediaInfo, before time: Double) async -> Double? {
        guard let v = media.video, time > 0 else { return 0 }
        let args = ["-v", "error"] + Arguments.safe + ["-select_streams", "\(v.index)", "-read_intervals", "\(Format.number(time))%+#1",
            "-show_entries", "packet=pts_time,flags", "-of", "csv=p=0", "file:" + media.url.path]
        guard let r = try? await ChildProcess().run(ffprobe, args), r.status == 0 else { return nil }
        // Seeking lands on the keyframe before the time, so the first packet is the answer.
        return String(decoding: r.output, as: UTF8.self).split(separator: "\n").first?.split(separator: ",").first.flatMap { Double($0) }
    }

    /// Loudness peaks from 0 to 1, for files without a picture.
    public func waveform(_ media: MediaInfo, buckets: Int) async -> [Float] {
        guard let a = media.audio.first else { return [] }
        let args = Arguments.base + Arguments.safe + ["-i", "file:" + media.url.path, "-map", "0:\(a.index)", "-ac", "1", "-ar", "2000", "-f", "s16le", "pipe:1"]
        guard let r = try? await ChildProcess().run(ffmpeg, args), r.status == 0 else { return [] }
        let samples = r.output.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        guard samples.count >= buckets, buckets > 0 else { return [] }
        let n = samples.count / buckets
        let peaks = (0..<buckets).map { b in Float(samples[b * n..<(b + 1) * n].lazy.map { abs(Int($0)) }.max() ?? 0) }
        let top = max(peaks.max() ?? 1, 1)
        return peaks.map { $0 / top }
    }
}
