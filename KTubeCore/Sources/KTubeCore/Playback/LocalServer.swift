#if canImport(Network)
import Foundation
import Network

/**
 * A small web server on the phone itself, for AVPlayer: an HLS video's
 * pieces can't be handed to it any other way (a resource loader may answer
 * the playlists, not the pieces). It listens on 127.0.0.1 only, so nothing
 * else on the network can reach it, and serves only what its handler knows.
 * Connections stay open between requests, one request at a time, as
 * AVPlayer asks.
 */
public final class LocalServer: @unchecked Sendable {
    public struct Request: Sendable {
        public let method: String
        public let path: String
        /** Header names in lower case. */
        public let headers: [String: String]
    }

    public struct Response: Sendable {
        public var status: Int
        public var type: String
        public var body: Data

        public init(status: Int, type: String = "text/plain", body: Data = Data()) {
            self.status = status
            self.type = type
            self.body = body
        }

        public static func status(_ status: Int) -> Response {
            Response(status: status)
        }

        public static func playlist(_ text: String) -> Response {
            Response(status: 200, type: "application/vnd.apple.mpegurl", body: Data(text.utf8))
        }
    }

    public typealias Handler = @Sendable (Request) async -> Response

    private let queue = DispatchQueue(label: "ktube.local-server")
    private let handler: Handler
    private let lock = NSLock()
    private var listener: NWListener?
    private var readyPort: UInt16?
    /** The port to come back on after the system closed the listener, so open playlists keep working. */
    private var wanted: UInt16?
    private var restarts = 0

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    /** The port it listens on; nil until it's ready. */
    public var port: UInt16? { lock.withLock { readyPort } }

    public func start() {
        queue.async { if self.listener == nil { self.listen() } }
    }

    /** Listens again if the system closed it, as it may while the app was in the background. */
    public func check() {
        queue.async {
            guard let listener = self.listener else { return self.listen() }
            if case .ready = listener.state { return }
            if case .setup = listener.state { return }
            if case .waiting = listener.state { return }
            self.restart()
        }
    }

    private func listen() {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        let port = wanted.flatMap { NWEndpoint.Port(rawValue: $0) } ?? .any
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        guard let listener = try? NWListener(using: parameters) else {
            if wanted != nil {
                wanted = nil
                listen()
            }
            return
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener, listener === self.listener else { return }
            switch state {
            case .ready:
                let port = listener.port?.rawValue
                self.lock.withLock { self.readyPort = port }
                self.wanted = port
                self.restarts = 0
            case .failed:
                self.restart()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    private func restart() {
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
        lock.withLock { readyPort = nil }
        restarts += 1
        // The same port again first; after a few failures, any port.
        if restarts > 3 { wanted = nil }
        queue.asyncAfter(deadline: .now() + min(2, 0.2 * Double(restarts))) {
            if self.listener == nil { self.listen() }
        }
    }

    // ------------------------------------------------------- connections --

    private func accept(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak connection] state in
            switch state {
            case .failed: connection?.cancel()
            case .cancelled: connection?.stateUpdateHandler = nil
            default: break
            }
        }
        connection.start(queue: queue)
        next(on: connection, buffer: Data())
    }

    /** Handles the request in [buffer] if it's whole, else reads more. */
    private func next(on connection: NWConnection, buffer: Data) {
        if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
            let head = buffer.subdata(in: buffer.startIndex..<end.lowerBound)
            let rest = buffer.subdata(in: end.upperBound..<buffer.endIndex)
            guard let request = Self.parse(head) else {
                connection.cancel()
                return
            }
            let handler = self.handler
            Task {
                let response = await handler(request)
                self.send(response, for: request, on: connection, then: rest)
            }
            return
        }
        guard buffer.count < 64 << 10 else {
            connection.cancel()
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 << 10) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if error != nil || (complete && (data?.isEmpty ?? true)) {
                connection.cancel()
                return
            }
            self.next(on: connection, buffer: buffer)
        }
    }

    private func send(_ response: Response, for request: Request, on connection: NWConnection, then rest: Data) {
        var status = response.status
        var body = response.body
        var extra = ""
        // Part of a piece, for whoever asks for one.
        if status == 200, let header = request.headers["range"], !response.type.contains("mpegurl") {
            if let (from, to) = Self.range(header, count: body.count) {
                extra = "Content-Range: bytes \(from)-\(to)/\(body.count)\r\n"
                body = body.subdata(in: (body.startIndex + from)..<(body.startIndex + to + 1))
                status = 206
            } else {
                extra = "Content-Range: bytes */\(body.count)\r\n"
                body = Data()
                status = 416
            }
        }
        let close = request.headers["connection"]?.lowercased() == "close"
        let head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
            + "Content-Type: \(response.type)\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Accept-Ranges: bytes\r\n"
            + "Cache-Control: no-store\r\n"
            + "Connection: \(close ? "close" : "keep-alive")\r\n"
            + extra + "\r\n"
        var out = Data(head.utf8)
        if request.method != "HEAD" { out.append(body) }
        connection.send(content: out, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil, !close else {
                connection.cancel()
                return
            }
            self.queue.async { self.next(on: connection, buffer: rest) }
        })
    }

    // ------------------------------------------------------------ parsing --

    static func parse(_ head: Data) -> Request? {
        guard let text = String(data: head, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var path = String(first[1])
        if let query = path.firstIndex(of: "?") { path = String(path[..<query]) }
        return Request(method: String(first[0]).uppercased(), path: path, headers: headers)
    }

    /** "bytes=a-b", "bytes=a-" or "bytes=-n" for a body of [count] bytes: the first and last byte, or nil if it can't be met. */
    static func range(_ header: String, count: Int) -> (Int, Int)? {
        let value = header.trimmingCharacters(in: .whitespaces)
        guard value.lowercased().hasPrefix("bytes="), count > 0 else { return nil }
        let spec = value.dropFirst(6).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let n = Int(parts[1]), n > 0 else { return nil }
            return (max(0, count - n), count - 1)
        }
        guard let from = Int(parts[0]), from < count else { return nil }
        let to = parts[1].isEmpty ? count - 1 : min(count - 1, Int(parts[1]) ?? -1)
        return to >= from ? (from, to) : nil
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 206: return "Partial Content"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 416: return "Range Not Satisfiable"
        case 502: return "Bad Gateway"
        case 504: return "Gateway Timeout"
        default: return "Status"
        }
    }
}
#endif
