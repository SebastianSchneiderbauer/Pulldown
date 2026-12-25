import Foundation

/// Names, temporary files and the final rename. A result never replaces an existing file.
public enum Output {
    /// The word added to the original's name.
    public static func suffix(_ p: CheckedPlan) -> String {
        let word = plainSuffix(p)
        // The same extension would give the same name, so say what is different.
        if word.isEmpty, p.container.ext == p.input.url.pathExtension.lowercased() { return p.container == .prores || p.container == .alac ? p.container.title : "converted" }
        return word
    }

    private static func plainSuffix(_ p: CheckedPlan) -> String {
        if p.frames == .one { return "frame" }
        if p.frames == .all { return "frames" }
        let names = Set(p.plan.steps.map(\.op))
        if names.contains("slideshow") { return "slideshow" }
        if p.still != nil, !p.joined.isEmpty { return "combined" }
        if names == ["pdf"] { return "" }
        if names == ["scale"], p.still != nil { return "resized" }
        if names == ["remove_metadata"] { return "clean" }
        if p.isGIF || (!p.keepsVideo && p.input.video != nil) { return "" }
        let ops = names
        if ops.isEmpty { return "" }
        if !p.joined.isEmpty { return "joined" }
        if ops.isSubset(of: ["trim", "remove_range"]) { return "trimmed" }
        if ops == ["remove_audio"] { return "no sound" }
        if case let .encode(e)? = p.plan.steps.first, ops.count == 1 {
            if let mb = e.targetMB { return "\(Format.number(mb)) MB" }
            if e.sizeRatio != nil { return "smaller" }
            if e.codec == nil, e.fps == nil { return "" }
            return "converted"
        }
        return "edited"
    }

    /// The nth free-looking name: `holiday (trimmed).mp4`, then `holiday (trimmed) 2.mp4`.
    static func candidate(_ p: CheckedPlan, _ n: Int) -> URL {
        let folder = p.input.url.deletingLastPathComponent()
        let base = p.input.url.deletingPathExtension().lastPathComponent
        let word = suffix(p)
        let name = base + (word.isEmpty ? "" : " (\(word))") + (n > 1 ? " \(n)" : "")
        let url = folder.appendingPathComponent(name)
        return p.frames == .all ? url : url.appendingPathExtension(p.container.ext)
    }

    static func partial(_ p: CheckedPlan) -> URL {
        p.input.url.deletingLastPathComponent()
            .appendingPathComponent(".pulldown-\(UUID().uuidString.prefix(8)).partial")
    }

    /// Renames the finished file to the first name that is really free. The rename itself refuses
    /// to replace anything, so a file that appears in the meantime is safe too.
    static func finish(_ partial: URL, _ p: CheckedPlan) throws -> URL {
        for n in 1...9999 {
            let target = candidate(p, n)
            if renamex_np(partial.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            switch errno {
            case EEXIST: continue
            case ENOTSUP, EINVAL:
                // Some network and memory-card file systems lack the exclusive rename. A hard link refuses
                // to replace files as well; where that is missing, moveItem checks first.
                if FileManager.default.fileExists(atPath: target.path) { continue }
                try FileManager.default.moveItem(at: partial, to: target)
                return target
            default: throw CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)])
            }
        }
        throw PlanError("There are too many files with this name already.")
    }

    /// The size of a file, or of everything in a folder.
    static func size(_ url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        guard let v = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: keys) else { return nil }
        guard v.isDirectory == true else { return v.fileSize.map(Int64.init) }
        let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return inside.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: Partial files

    private static let lock = NSLock()

    static func register(_ url: URL) { edit { $0.append(url.path) } }
    static func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        edit { $0.removeAll { $0 == url.path } }
    }

    private static func edit(_ change: (inout [String]) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var list = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: AppPaths.partials))) ?? []
        change(&list)
        try? JSONEncoder().encode(list).write(to: AppPaths.partials, options: .atomic)
    }

    /// Removes what a crash or power cut left behind. Only files Pulldown itself named.
    public static func cleanUpAfterCrash() {
        edit { list in
            for path in list {
                let name = (path as NSString).lastPathComponent
                if name.hasPrefix(".pulldown-"), name.hasSuffix(".partial") { try? FileManager.default.removeItem(atPath: path) }
            }
            list = []
        }
    }
}
