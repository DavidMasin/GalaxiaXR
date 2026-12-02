import Foundation

public struct NT4Topic: Equatable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var type: String
}

public enum NT4ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting(String)
    case connected(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// A small NetworkTables 4.1 client over WebSocket. Talks directly to a roboRIO or simulator
/// on port 5810. All callbacks run on the client's private queue.
public final class NT4Client: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    public var onState: ((NT4ConnectionState) -> Void)?
    public var onTopics: (([NT4Topic]) -> Void)?
    /// (topic, server timestamp in microseconds, value)
    public var onValue: ((NT4Topic, Int64, MsgPackValue) -> Void)?

    private struct Subscription {
        var topics: [String]
        var prefix: Bool
        var topicsOnly: Bool
        var periodic: Double
    }

    private struct Publisher {
        var uid: Int
        var name: String
        var type: String
    }

    private let queue = DispatchQueue(label: "galaxia.nt4", qos: .userInitiated)
    private lazy var session: URLSession = {
        let ops = OperationQueue()
        ops.underlyingQueue = queue
        ops.maxConcurrentOperationCount = 1
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 4
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: self, delegateQueue: ops)
    }()

    private var task: URLSessionWebSocketTask?
    private var host: String?
    private var port = 5810
    private var running = false
    private var open = false
    private var topics: [Int: NT4Topic] = [:]
    private var subscriptions: [Int: Subscription] = [:]
    private var publishers: [String: Publisher] = [:]
    private var nextUID = 1
    private var timeSync: DispatchSourceTimer?
    private var connectTimeout: DispatchWorkItem?
    private var serverOffsetMicros: Int64?
    public private(set) var roundTripMicros: Int64?
    private let clientName = "GalaxiaXR-\(Int.random(in: 1000...9999))"

    public override init() {
        super.init()
    }

    // MARK: Public API (thread-safe)

    public func connect(host: String, port: Int = 5810) {
        queue.async {
            self.host = host
            self.port = port
            self.running = true
            self.restart()
        }
    }

    public func disconnect() {
        queue.async {
            self.running = false
            self.teardown()
            self.onState?(.disconnected)
        }
    }

    @discardableResult
    public func subscribe(_ topics: [String], prefix: Bool = false, topicsOnly: Bool = false, periodic: Double = 0.02) -> Int {
        let uid = queue.sync { () -> Int in
            defer { nextUID += 1 }
            return nextUID
        }
        queue.async {
            let sub = Subscription(topics: topics, prefix: prefix, topicsOnly: topicsOnly, periodic: periodic)
            self.subscriptions[uid] = sub
            if self.open { self.sendSubscribe(uid, sub) }
        }
        return uid
    }

    public func unsubscribe(_ uid: Int) {
        queue.async {
            guard self.subscriptions.removeValue(forKey: uid) != nil else { return }
            if self.open { self.sendJSON([["method": "unsubscribe", "params": ["subuid": uid]]]) }
        }
    }

    /// Publishes a raw value (for example a `struct:Pose2d`) on a topic, creating the publisher on first use.
    public func publish(topic: String, type: String, value: Data) {
        queue.async {
            var pub = self.publishers[topic]
            if pub == nil || pub!.type != type {
                let p = Publisher(uid: self.nextUID, name: topic, type: type)
                self.nextUID += 1
                self.publishers[topic] = p
                pub = p
                if self.open { self.sendPublish(p) }
            }
            guard self.open, let p = pub else { return }
            // NT4 sends struct values with the raw data type id (5).
            self.sendBinary(.array([.int(Int64(p.uid)), .int(self.serverTimeMicros() ?? 0), .int(5), .binary(value)]))
        }
    }

    public var currentRoundTripMillis: Double? {
        queue.sync { roundTripMicros.map { Double($0) / 1000 } }
    }

    // MARK: Connection

    private func restart() {
        teardown()
        guard running, let host else { return }
        let hostPart = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        guard let url = URL(string: "ws://\(hostPart):\(port)/nt/\(clientName)") else {
            onState?(.disconnected)
            return
        }
        onState?(.connecting(host))
        let t = session.webSocketTask(with: url, protocols: ["v4.1.networktables.first.wpi.edu", "networktables.first.wpi.edu"])
        t.maximumMessageSize = 16 * 1024 * 1024
        task = t
        t.resume()
        receive(on: t)
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.task === t, !self.open else { return }
            self.scheduleReconnect()
        }
        connectTimeout = timeout
        queue.asyncAfter(deadline: .now() + 3, execute: timeout)
    }

    private func teardown() {
        connectTimeout?.cancel()
        connectTimeout = nil
        timeSync?.cancel()
        timeSync = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        open = false
        topics.removeAll()
        serverOffsetMicros = nil
        roundTripMicros = nil
        onTopics?([])
    }

    private func scheduleReconnect() {
        teardown()
        guard running else { return }
        onState?(.connecting(host ?? ""))
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.running, self.task == nil else { return }
            self.restart()
        }
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard webSocketTask === task else { return }
        connectTimeout?.cancel()
        open = true
        onState?(.connected(host ?? ""))
        for (uid, sub) in subscriptions.sorted(by: { $0.key < $1.key }) { sendSubscribe(uid, sub) }
        for p in publishers.values { sendPublish(p) }
        startTimeSync()
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                           didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        guard webSocketTask === task else { return }
        scheduleReconnect()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task === self.task else { return }
        scheduleReconnect()
    }

    private func receive(on t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            guard let self else { return }
            // The completion runs on the session's delegate queue, which is `queue`.
            guard t === self.task else { return }
            switch result {
            case .success(.string(let text)): self.handleText(text)
            case .success(.data(let data)): self.handleBinary(data)
            case .success: break
            case .failure:
                self.scheduleReconnect()
                return
            }
            self.receive(on: t)
        }
    }

    // MARK: Messages

    private func handleText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let msgs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        var changed = false
        for msg in msgs {
            guard let method = msg["method"] as? String, let params = msg["params"] as? [String: Any] else { continue }
            switch method {
            case "announce":
                if let name = params["name"] as? String, let id = (params["id"] as? NSNumber)?.intValue,
                   let type = params["type"] as? String {
                    topics[id] = NT4Topic(id: id, name: name, type: type)
                    changed = true
                }
            case "unannounce":
                if let id = (params["id"] as? NSNumber)?.intValue {
                    topics.removeValue(forKey: id)
                    changed = true
                }
            default:
                break
            }
        }
        if changed { onTopics?(topics.values.sorted { $0.name < $1.name }) }
    }

    private func handleBinary(_ data: Data) {
        guard let values = try? MsgPackReader.readAll(data) else { return }
        for v in values {
            guard let a = v.array, a.count == 4, let id = a[0].int64, let ts = a[1].int64 else { continue }
            if id == -1 {
                if let echo = a[3].int64 {
                    let now = Self.nowMicros()
                    let rtt = max(0, now - echo)
                    roundTripMicros = rtt
                    serverOffsetMicros = ts + rtt / 2 - now
                }
                continue
            }
            if let topic = topics[Int(id)] { onValue?(topic, ts, a[3]) }
        }
    }

    private func sendSubscribe(_ uid: Int, _ sub: Subscription) {
        var options: [String: Any] = ["prefix": sub.prefix, "periodic": sub.periodic]
        if sub.topicsOnly { options["topicsonly"] = true }
        sendJSON([["method": "subscribe", "params": ["topics": sub.topics, "subuid": uid, "options": options]]])
    }

    private func sendPublish(_ p: Publisher) {
        sendJSON([["method": "publish", "params": ["name": p.name, "pubuid": p.uid, "type": p.type, "properties": [String: Any]()]]])
    }

    private func sendJSON(_ obj: Any) {
        guard let task, let data = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: data, encoding: .utf8) else { return }
        task.send(.string(s)) { _ in }
    }

    private func sendBinary(_ v: MsgPackValue) {
        task?.send(.data(MsgPackWriter.encode(v))) { _ in }
    }

    private func startTimeSync() {
        timeSync?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self, self.open else { return }
            self.sendBinary(.array([.int(-1), .int(0), .int(2), .int(Self.nowMicros())]))
        }
        timer.resume()
        timeSync = timer
    }

    private func serverTimeMicros() -> Int64? {
        serverOffsetMicros.map { Self.nowMicros() + $0 }
    }

    static func nowMicros() -> Int64 {
        Int64(ProcessInfo.processInfo.systemUptime * 1_000_000)
    }

    // MARK: Addresses

    /// The roboRIO's static address for a team number, e.g. 6328 -> 10.63.28.2.
    public static func roboRIOAddress(team: Int) -> String {
        "10.\(team / 100).\(team % 100).2"
    }
}
