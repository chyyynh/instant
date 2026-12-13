#if os(macOS)
import Foundation

/// What the app is hearing now, as it hands it to instant-mcp.
public struct LiveSnapshot: Codable, Sendable {
    public enum Status: String, Codable, Sendable { case idle, preparing, listening }

    public var status: Status
    /// The listening being saved as it's heard.
    public var listeningID: SavedListening.ID?
    public var title: String?
    /// "日本語 → 中文".
    public var languages: String
    /// "麥克風", "Mac 聲音", a file name.
    public var input: String
    public var startedAt: Date?
    public var captions: [SavedListening.Caption]
    /// Speech still being recognized, not yet a caption.
    public var pending: String

    public init(status: Status, listeningID: SavedListening.ID?, title: String?, languages: String, input: String,
                startedAt: Date?, captions: [SavedListening.Caption], pending: String) {
        self.status = status
        self.listeningID = listeningID
        self.title = title
        self.languages = languages
        self.input = input
        self.startedAt = startedAt
        self.captions = captions
        self.pending = pending
    }
}

/// The app and instant-mcp talking on this Mac: a Unix socket only the user can open (no network,
/// no port). instant-mcp reads saved listenings from their files; what's only in the app's memory
/// (what it's hearing now) it asks for here. One request a connection, a line of JSON each way.
public enum LiveChannel {
    private struct Request: Codable {
        var method: String
    }

    /// Asks the app what it's hearing. nil when the app isn't open.
    public static func live(socket: URL, timeout: TimeInterval = 2) throws -> LiveSnapshot? {
        guard let data = try send(Request(method: "live"), socket: socket, timeout: timeout) else { return nil }
        return try decoder.decode(LiveSnapshot.self, from: data)
    }

    private static func send(_ request: Request, socket path: URL, timeout: TimeInterval) throws -> Data? {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw posixError() }
        defer { close(fd) }
        configure(fd, timeout: timeout)
        guard var address = address(path.path) else { throw POSIXError(.ENAMETOOLONG) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        if connected != 0 {
            // No socket, or one left behind by an app that's gone: the app isn't open.
            if errno == ENOENT || errno == ECONNREFUSED { return nil }
            throw posixError()
        }
        try writeAll(fd, try encoder.encode(request) + Data("\n".utf8))
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 { throw posixError() }
            if count == 0 { break }
            response.append(contentsOf: buffer[0..<count])
        }
        return response
    }

    /// The app's end: answers on the socket until stopped. Replaces a socket left behind.
    public final class Server: @unchecked Sendable {
        private let path: String
        private let source: DispatchSourceRead
        private static let queue = DispatchQueue(label: "instant.live-channel")

        public init(socket: URL, snapshot: @escaping @MainActor @Sendable () -> LiveSnapshot) throws {
            let path = socket.path
            self.path = path
            try FileManager.default.createDirectory(at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
            unlink(path)
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw posixError() }
            guard var address = LiveChannel.address(path) else {
                close(fd)
                throw POSIXError(.ENAMETOOLONG)
            }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            // Only this user may connect.
            guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
                let error = posixError()
                close(fd)
                throw error
            }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: Self.queue)
            source.setEventHandler {
                while case let client = accept(fd, nil, nil), client >= 0 {
                    Self.serve(client, snapshot: snapshot)
                }
            }
            source.setCancelHandler {
                close(fd)
                unlink(path)
            }
            source.resume()
        }

        deinit {
            source.cancel()
        }

        private static func serve(_ client: Int32, snapshot: @escaping @MainActor @Sendable () -> LiveSnapshot) {
            _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
            LiveChannel.configure(client, timeout: 2)
            guard let line = readLine(client), let request = try? LiveChannel.decoder.decode(Request.self, from: line),
                  request.method == "live" else {
                close(client)
                return
            }
            Task { @MainActor in
                let data = (try? LiveChannel.encoder.encode(snapshot())) ?? Data()
                queue.async {
                    try? LiveChannel.writeAll(client, data + Data("\n".utf8))
                    close(client)
                }
            }
        }

        private static func readLine(_ fd: Int32) -> Data? {
            var line = Data()
            var byte: UInt8 = 0
            while line.count < 4096 {
                guard read(fd, &byte, 1) == 1 else { return nil }
                if byte == UInt8(ascii: "\n") { return line }
                line.append(byte)
            }
            return nil
        }
    }

    // MARK: -

    private static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    private static func configure(_ fd: Int32, timeout: TimeInterval) {
        var time = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - timeout.rounded(.down)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if written <= 0 { throw posixError() }
                offset += written
            }
        }
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
#endif
