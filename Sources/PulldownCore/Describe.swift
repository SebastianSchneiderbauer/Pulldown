import Foundation

extension Step {
    /// A step in plain words, for the plan card and the queue.
    public func words(duration: Double, name: (String) -> String = { $0 }) -> String {
        switch self {
        case let .trim(start, end, _):
            switch (start ?? 0 > 0 ? start : nil, end) {
            case let (s?, e?): return "Keep \(Format.time(s)) to \(Format.time(e))"
            case let (s?, nil): return "Cut everything before \(Format.time(s))"
            case let (nil, e?): return "Cut from \(Format.time(e)) to the end"
            default: return "Keep everything"
            }
        case let .removeRange(s, e): return "Cut out \(Format.time(s)) to \(Format.time(e))"
        case let .join(files): return "Add \(files.map(name).joined(separator: ", ")) at the end"
        case let .scale(w, h):
            if let w, let h { return "Scale to \(w) × \(h)" }
            return h.map { "Scale to \($0)p" } ?? "Scale to \(w ?? 0) pixels wide"
        case let .crop(_, _, w, h): return "Crop to \(w) × \(h)"
        case let .rotate(d, flip):
            let turn = d == 90 ? "Turn right" : d == 270 ? "Turn left" : d == 180 ? "Turn upside down" : nil
            let mirror = flip == nil ? nil : flip == "vertical" ? "flip top to bottom" : "mirror"
            let text = [turn, mirror].compactMap { $0 }.joined(separator: " and ")
            return text.prefix(1).uppercased() + text.dropFirst()
        case let .speed(f): return f >= 1 ? "Speed up \(Format.number(f))×" : "Slow down to \(Format.number(f))×"
        case let .volume(f): return f == 0 ? "Mute" : "Volume \(Int((f * 100).rounded())) %"
        case .removeAudio: return "Remove the sound"
        case .extractAudio: return "Keep only the sound"
        case let .fade(i, o):
            return "Fade " + [i.flatMap { $0 > 0 ? "in \(Format.number($0)) s" : nil }, o.flatMap { $0 > 0 ? "out \(Format.number($0)) s" : nil }].compactMap { $0 }.joined(separator: ", ")
        case let .encode(e):
            if let mb = e.targetMB { return "Fit into \(Format.number(mb)) MB" }
            var parts: [String] = []
            if let c = e.codec { parts.append(MediaInfo.codecName(c.rawValue)) }
            if let r = e.sizeRatio { parts.append("about \(Int((r * 100).rounded())) % of the size") }
            else if let q = e.quality { parts.append("\(q.title.lowercased()) quality") }
            if let k = e.audioKbps { parts.append("sound at \(Format.number(k)) kbit/s") }
            if let f = e.fps { parts.append("\(Format.number(f)) fps") }
            return "Encode" + (parts.isEmpty ? "" : " as " + parts.joined(separator: ", "))
        case let .gif(w, f): return "GIF, \(w ?? 480) pixels wide, \(Format.number(f ?? 12)) fps"
        case let .frame(at): return "Save the frame at \(Format.time(at))"
        case let .frames(f): return f.map { "Save \(Format.number($0)) frames per second" } ?? "Save every frame"
        case let .slideshow(s): return "Show each image for \(Format.number(s)) s"
        case let .pdf(page): return page == .fit ? "PDF, pages as large as the images" : "PDF on \(page == .a4 ? "A4" : "Letter")"
        case .removeMetadata: return "Remove location and camera details"
        case let .effect(e): return e.words
        }
    }
}
