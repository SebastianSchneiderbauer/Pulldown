import Foundation

/// The connection between the helper Claude Code starts and the core: one line of JSON each way
/// over a socket only this user can open. Every message carries the token of the chat turn it belongs to.
public enum EditTool {
    public static let socketKey = "PULLDOWN_SOCKET", tokenKey = "PULLDOWN_TOKEN"
    public static let serverName = "pulldown", toolName = "propose_edit"

    public struct Proposal: Codable, Sendable { public var token: String; public var plan: Data }
    public struct Verdict: Codable, Sendable {
        public var accepted: Bool
        public var message: String
        public init(accepted: Bool, message: String) { self.accepted = accepted; self.message = message }
    }

    static func address(_ path: String) -> sockaddr_un? {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        return a
    }

    static func withAddress<R>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) -> R? {
        guard var a = address(path) else { return nil }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    static func readLine(_ fd: Int32, limit: Int = 1_000_000) -> Data? {
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < limit {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { return nil }
            data.append(buffer, count: n)
            if let nl = data.firstIndex(of: 10) { return data[..<nl] }
        }
        return nil
    }

    static func writeAll(_ fd: Int32, _ data: Data) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        data.withUnsafeBytes { p in
            var sent = 0
            while sent < p.count {
                let n = write(fd, p.baseAddress! + sent, p.count - sent)
                if n <= 0 { return }
                sent += n
            }
        }
    }

    /// Used by the helper: hands a plan to the core and waits for its verdict.
    public static func propose(_ plan: Data, socket path: String, token: String) -> Verdict {
        let lost = Verdict(accepted: false, message: "Pulldown isn’t reachable. Tell the person to try again.")
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return lost }
        defer { close(fd) }
        guard withAddress(path, { connect(fd, $0, $1) }) == 0, var line = try? JSONEncoder().encode(Proposal(token: token, plan: plan)) else { return lost }
        line.append(10)
        writeAll(fd, line)
        guard let reply = readLine(fd), let verdict = try? JSONDecoder().decode(Verdict.self, from: reply) else { return lost }
        return verdict
    }

    /// Used by the core: listens for proposals.
    public final class Listener: @unchecked Sendable {
        public let path: String
        private let fd: Int32
        private let folder: URL

        public init(handle: @escaping @Sendable (Proposal) async -> Verdict) throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("pd-" + UUID().uuidString.prefix(8))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            path = folder.appendingPathComponent("s").path
            fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0, EditTool.withAddress(path, { [fd] in bind(fd, $0, $1) }) == 0, listen(fd, 8) == 0 else {
                throw JobError(errorDescription: "The chat couldn’t start its edit tool.")
            }
            let fd = fd
            Thread.detachNewThread {
                while true {
                    let client = accept(fd, nil, nil)
                    if client < 0 { if errno == EINTR || errno == ECONNABORTED { continue }; return }
                    DispatchQueue.global().async {
                        guard let line = EditTool.readLine(client), let p = try? JSONDecoder().decode(Proposal.self, from: line) else { close(client); return }
                        Task {
                            var reply = (try? JSONEncoder().encode(await handle(p))) ?? Data()
                            reply.append(10)
                            EditTool.writeAll(client, reply)
                            close(client)
                        }
                    }
                }
            }
        }

        deinit {
            shutdown(fd, SHUT_RDWR)
            close(fd)
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
