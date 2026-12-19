import Foundation
import Network

/// A request arriving from a phone, laptop or browser extension.
struct RemotePlayRequest: Identifiable, Equatable {
    let id = UUID()
    let kind: Kind
    /// Sent with the page's incognito switch on: play it, but record nothing — no history
    /// entry, resume point, watch date, subtitle or artwork, and no copy left on TorrServer.
    var incognito = false
    /// Sent from the web page: what it called the item, shown until the torrent names itself.
    var title: String?
    /// Sent from the web page, where someone already chose to play it: a magnet starts by
    /// itself once it's ready, instead of waiting in the queue to be picked.
    var autoPlay = false

    enum Kind: Equatable {
        case youtube(videoID: String, startSeconds: Int?)
        /// A magnet link, streamed through TorrServer rather than Invidious.
        case magnet(String)
    }
}

/// Recognises a magnet link, or a bare info hash, in pasted text.
enum MagnetLink {
    /// Info hashes are 40 hex characters (SHA-1) or 64 (SHA-256).
    private static func isInfoHash(_ s: String) -> Bool {
        (s.count == 40 || s.count == 64)
            && s.allSatisfy { $0.isHexDigit }
    }

    static func magnet(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("magnet:?") { return trimmed }
        // A bare hash is easy to paste from an indexer, so accept it and build the magnet.
        if isInfoHash(trimmed) { return "magnet:?xt=urn:btih:\(trimmed)" }
        return nil
    }
}

/// A tiny HTTP server so you can push a YouTube link to the Apple TV instead of typing a search
/// with the remote. Open `http://<apple-tv-ip>:8090` on any device on the same network, paste a
/// link, and it plays.
///
/// Built on `Network.framework` rather than a web framework: the whole surface is three routes,
/// and the project deliberately carries no third-party networking code.
///
/// **tvOS suspends apps that aren't on screen**, so this only answers while fTube is open on the
/// TV. There is no way around that — background execution isn't granted for this kind of work.
final class RemoteServer: ObservableObject {
    static let shared = RemoteServer()

    /// Fixed, so the web page and the browser extensions can rely on it.
    static let port: UInt16 = 8090

    @Published private(set) var isRunning = false
    /// The address to type into a browser, e.g. `http://192.168.1.42:8090`.
    @Published private(set) var addressText: String?
    /// Set when a client asks for something; `RootTabView` observes this and starts playback.
    @Published var request: RemotePlayRequest?
    /// Set by the app: magnets are only accepted when torrent streaming is configured.
    var acceptsMagnets = false

    /// Guarded because it's written from the UI and read on the connection queue.
    private let lock = NSLock()
    private var _accepting = true
    /// Kids profiles must not be remote-controllable — that would walk straight past the
    /// approved-channel allowlist. `RootTabView` clears this whenever a child profile is active.
    var isAccepting: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _accepting }
        set { lock.lock(); _accepting = newValue; lock.unlock() }
    }

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.futube.remoteserver")
    /// Whether the *user* wants the server on, kept separate from whether a socket is currently
    /// up. tvOS closes our sockets whenever the app leaves the screen, so "should be running"
    /// and "is running" genuinely differ and we need both to know when to rebuild.
    private var isEnabled = false
    private var retry: DispatchWorkItem?

    private init() {}

    // MARK: - Lifecycle
    //
    // Everything that touches `listener` runs on `queue`, including the state callbacks, so
    // there's a single writer and no lock is needed.

    /// Turn the server on or off — the Options toggle, gated on an adult profile.
    func setEnabled(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.isEnabled = enabled
            if enabled { self.bringUp() } else { self.tearDown() }
        }
    }

    /// The app came back on screen.
    ///
    /// This is the fix for the server never coming back: tvOS suspends backgrounded apps and
    /// tears their sockets down, and an `NWListener` that has reached `.cancelled` or `.failed`
    /// never recovers by itself. Returning to the foreground has to build a fresh one.
    func resume() {
        queue.async { [weak self] in
            guard let self, self.isEnabled else { return }
            self.bringUp()
        }
    }

    /// The app left the screen. Drop the port rather than sit on a socket we can't serve.
    func suspend() {
        queue.async { [weak self] in self?.tearDown() }
    }

    // MARK: Private — all on `queue`

    private func bringUp() {
        // Already listening and healthy: nothing to do. Any other state means rebuild.
        if let listener, case .ready = listener.state { return }
        tearDown()

        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(
                using: parameters,
                on: NWEndpoint.Port(rawValue: Self.port)!
            )
            // Advertise over Bonjour too, so clients that look for it can find it by name.
            listener.service = NWListener.Service(name: "fTube", type: "_ftube._tcp")

            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: self?.queue ?? .global())
                self?.receive(on: connection)
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                // Ignore late callbacks from a listener we've already replaced, so a dying
                // socket can't report "not running" over a healthy new one.
                guard let self, let listener, listener === self.listener else { return }
                switch state {
                case .ready:
                    let address = Self.baseURLText()
                    FTLog("remote server listening on \(address ?? "?")")
                    DispatchQueue.main.async {
                        self.isRunning = true
                        self.addressText = address
                    }
                case .failed(let error):
                    FTLog("remote server failed: \(error.localizedDescription)")
                    self.tearDown()
                    self.scheduleRetry()
                case .waiting(let error):
                    // Usually the port still held by the socket we just dropped; NWListener
                    // retries on its own, so just report it and wait.
                    FTLog("remote server waiting: \(error.localizedDescription)")
                    DispatchQueue.main.async { self.isRunning = false }
                default:
                    break
                }
            }

            self.listener = listener   // assign before start, so the identity check above holds
            listener.start(queue: queue)
        } catch {
            FTLog("remote server couldn't start: \(error.localizedDescription)")
            scheduleRetry()
        }
    }

    private func tearDown() {
        retry?.cancel()
        retry = nil
        let dying = listener
        listener = nil          // clear first, so the identity check drops its callbacks
        dying?.cancel()
        DispatchQueue.main.async {
            self.isRunning = false
            self.addressText = nil
        }
    }

    /// Failures here are nearly always transient (the port not yet released after a suspend),
    /// so try again rather than staying down until the app is relaunched.
    private func scheduleRetry() {
        guard isEnabled else { return }
        retry?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.bringUp() }
        retry = work
        queue.asyncAfter(deadline: .now() + 2, execute: work)
    }

    // MARK: - Connection handling

    /// Accumulates until a full request (headers plus any declared body) has arrived, since a
    /// POST body can land in a later packet than its headers.
    private func receive(on connection: NWConnection, buffer: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] chunk, _, isComplete, error in
            guard let self else { return }

            var buffer = buffer
            if let chunk { buffer.append(chunk) }

            if error != nil {
                connection.cancel()
                return
            }
            if let request = HTTPRequest(buffer) {
                self.route(request, on: connection)
                return
            }
            if isComplete || buffer.count > 256 * 1024 {
                connection.cancel()
                return
            }
            self.receive(on: connection, buffer: buffer)
        }
    }

    private func route(_ request: HTTPRequest, on connection: NWConnection) {
        let path = request.path.components(separatedBy: "?").first ?? request.path

        switch (request.method, path) {
        case ("OPTIONS", _):
            // Preflight for the browser extensions.
            send(status: "204 No Content", body: Data(), on: connection)

        case ("GET", "/"), ("GET", "/index.html"):
            send(status: "200 OK", contentType: "text/html; charset=utf-8",
                 body: Data(Self.page.utf8), on: connection)

        case ("GET", "/status"):
            let payload: [String: Any] = ["app": "fTube", "accepting": isAccepting]
            sendJSON(payload, on: connection)

        case ("POST", "/play"):
            handlePlay(request, on: connection)

        default:
            sendJSON(["error": "not found"], status: "404 Not Found", on: connection)
        }
    }

    private func handlePlay(_ request: HTTPRequest, on connection: NWConnection) {
        guard isAccepting else {
            sendJSON(["error": "fTube is on a kids profile and won't accept links right now."],
                     status: "403 Forbidden", on: connection)
            return
        }

        // Accept either JSON {"url": "..."} or a plain form body, whichever the client sent.
        let raw: String?
        var incognito = false
        if let json = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any] {
            raw = (json["url"] as? String) ?? (json["v"] as? String)
            incognito = json["incognito"] as? Bool ?? false
        } else {
            raw = String(data: request.body, encoding: .utf8)
                .flatMap { $0.removingPercentEncoding ?? $0 }
        }

        guard let raw else {
            sendJSON(["error": "Nothing to play in that."],
                     status: "400 Bad Request", on: connection)
            return
        }

        // A magnet is checked first: a magnet's display name can contain something that looks
        // like a video id, and the link type is unambiguous from its scheme.
        if let magnet = MagnetLink.magnet(from: raw) {
            guard acceptsMagnets else {
                sendJSON(["error": "Torrent streaming isn't set up in fTube Options."],
                         status: "409 Conflict", on: connection)
                return
            }
            DispatchQueue.main.async {
                self.request = RemotePlayRequest(kind: .magnet(magnet), incognito: incognito)
            }
            FTLog("remote: magnet accepted")
            sendJSON(["ok": true, "kind": "magnet", "incognito": incognito], on: connection)
            return
        }

        guard let videoID = YouTubeLink.videoID(from: raw) else {
            sendJSON(["error": "That isn't a YouTube link or a magnet."],
                     status: "400 Bad Request", on: connection)
            return
        }

        let start = YouTubeLink.startSeconds(from: raw)
        DispatchQueue.main.async {
            self.request = RemotePlayRequest(kind: .youtube(videoID: videoID, startSeconds: start),
                                             incognito: incognito)
        }
        // Not even the device log gets the id of a private watch.
        FTLog(incognito ? "remote: play (incognito)" : "remote: play \(videoID)")
        sendJSON(["ok": true, "kind": "youtube", "videoId": videoID, "incognito": incognito],
                 on: connection)
    }

    // MARK: - Responses

    private func sendJSON(_ object: [String: Any], status: String = "200 OK",
                          on connection: NWConnection) {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        send(status: status, contentType: "application/json", body: body, on: connection)
    }

    private func send(status: String, contentType: String = "text/plain",
                      body: Data, on connection: NWConnection) {
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n"
        // The extensions call in from a page context, so they need CORS. Chrome additionally
        // gates requests from public pages into private address space on this header.
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        head += "Access-Control-Allow-Headers: Content-Type\r\n"
        head += "Access-Control-Allow-Private-Network: true\r\n"
        head += "\r\n"

        var response = Data(head.utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Address

    static func baseURLText() -> String? {
        guard let ip = localIPAddress() else { return nil }
        return "http://\(ip):\(port)"
    }

    /// The Apple TV's LAN address, so Options can show you what to type.
    private static func localIPAddress() -> String? {
        var storage: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&storage) == 0, let first = storage else { return nil }
        defer { freeifaddrs(storage) }

        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let addr = interface.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            // en0 is Ethernet on an Apple TV, en1 is Wi-Fi.
            let name = String(cString: interface.ifa_name)
            guard name == "en0" || name == "en1" else { continue }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                              &hostname, socklen_t(hostname.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return String(cString: hostname)
        }
        return nil
    }
}

// MARK: - Minimal HTTP request

/// Just enough HTTP/1.1 to serve one page and accept one POST.
private struct HTTPRequest {
    let method: String
    let path: String
    let body: Data

    /// Returns nil while the request is still incomplete, so the caller keeps reading.
    init?(_ data: Data) {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[data.startIndex..<separator.lowerBound], encoding: .utf8)
        else { return nil }

        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.first?.split(separator: " ") ?? []
        guard requestLine.count >= 2 else { return nil }
        method = String(requestLine[0]).uppercased()
        path = String(requestLine[1])

        var contentLength = 0
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2,
                  parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length"
            else { continue }
            contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
        }

        let bodyStart = separator.upperBound
        guard data.endIndex - bodyStart >= contentLength else { return nil }
        body = Data(data[bodyStart..<(bodyStart + contentLength)])
    }
}
