import Foundation
import ShadowCore

/// Keeps a WebSocket open to the Shadow Note server on your PC and passes messages to the `SyncEngine`.
/// Reconnects by itself (1.5 s, 3 s, 6 s … up to 30 s, then 2 minutes) whenever the connection drops.
/// Used from the main thread only.
final class SyncClient: NSObject, SyncTransport {
    let engine: SyncEngine
    private(set) var address = ""
    private(set) var code = ""
    private(set) var enabled = false

    private lazy var session = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private var retry = 0
    private var reconnect: DispatchWorkItem?
    private var heartbeat: Timer?
    private var lastFull = Date()
    /// messages handed to the connection that have not gone out yet, and when the last one did
    private var sending = 0
    private var lastSent = Date.distantPast

    /// big messages (whole pages, PDFs) are read and written here, never on the main thread
    private let work = DispatchQueue(label: "shadow-note.sync", qos: .utility)

    init(engine: SyncEngine) {
        self.engine = engine
        super.init()
        engine.transport = self
        engine.encodeQueue = work
        engine.rest = 15000
    }

    /// `my-pc.tailnet.ts.net`, `https://…` or `wss://…` → a WebSocket address.
    static func socketURL(_ address: String) -> URL? {
        var a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return nil }
        let lower = a.lowercased()
        if lower.hasPrefix("https://") { a = "wss://" + String(a.dropFirst(8)) }
        else if lower.hasPrefix("http://") { a = "ws://" + String(a.dropFirst(7)) }
        else if !lower.hasPrefix("ws://") && !lower.hasPrefix("wss://") { a = "wss://" + a }
        guard let u = URL(string: a), u.host != nil else { return nil }
        return u
    }

    func start(address: String, code: String) {
        stop()
        self.address = address; self.code = code; enabled = true; retry = 0
        connect()
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 5 // iOS wakes the radio together with other things
        RunLoop.main.add(t, forMode: .common)
        heartbeat = t
    }

    func stop() {
        enabled = false
        reconnect?.cancel(); reconnect = nil
        heartbeat?.invalidate(); heartbeat = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        engine.closed(switchedOff: true)
    }

    /// The app came back to the screen: reconnect straight away if needed.
    func wake() {
        guard enabled, task == nil else { return }
        reconnect?.cancel(); retry = 0
        connect()
    }

    // MARK: SyncTransport

    func send(_ text: String) {
        guard let t = task else { return }
        sending += 1
        t.send(.string(text)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.task === t else { return }
                self.sending -= 1
                self.lastSent = Date()
                if error != nil { self.dropped() }
            }
        }
    }

    // MARK: private

    private func connect() {
        guard enabled else { return }
        guard let url = Self.socketURL(address) else { engine.failed("Check the server address"); return }
        let t = session.webSocketTask(with: url)
        t.maximumMessageSize = 300 * 1024 * 1024 // whole PDFs travel in one message
        task = t
        sending = 0
        t.resume()
        engine.opened(code: code)
        listen(t)
    }

    private func listen(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self, work] result in
            // the message is read from its text in the background; messages are still handled one at a time, in order
            work.async {
                var parsed: JSON?
                var failed = false
                switch result {
                case .success(.string(let s)): parsed = try? JSON.parse(Data(s.utf8))
                case .success(.data(let d)): parsed = try? JSON.parse(d)
                case .success: break
                case .failure: failed = true
                }
                DispatchQueue.main.async {
                    guard let self, self.task === t else { return }
                    if failed { self.dropped(); return }
                    if let m = parsed { self.engine.receive(message: m) }
                    if self.engine.status == .ok { self.retry = 0 }
                    self.listen(t)
                }
            }
        }
    }

    private func dropped() {
        guard task != nil else { return }
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        engine.closed()
        guard enabled else { return }
        if case .error = engine.status { return } // a wrong code will not fix itself
        // a PC that has been off for a while is asked less often (coming back to the app asks at once)
        let delay = min(retry > 10 ? 120 : 30, 1.5 * pow(2, Double(min(retry, 10))))
        retry += 1
        let w = DispatchWorkItem { [weak self] in self?.connect() }
        reconnect = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func tick() {
        guard let t = task else { return }
        t.sendPing { [weak self] error in
            if error != nil { DispatchQueue.main.async { self?.dropped() } }
        }
        if engine.busy {
            // no answer for 30 s after it went out. A big file still going up is not sent a second time on top.
            if sending == 0, let since = engine.busySince, Date().timeIntervalSince(max(since, lastSent)) > 30 { engine.unstick() }
        } else {
            // a page you keep writing on goes out every two minutes (and always when you pause or leave)
            let long = Date().timeIntervalSince(lastFull) > 120
            if long { lastFull = Date() }
            engine.push(resting: !long)
        }
    }
}
