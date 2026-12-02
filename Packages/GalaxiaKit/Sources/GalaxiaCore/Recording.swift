import Foundation

public enum Channel {
    public static let actual = "actual"
    public static let target = "target"
    public static let path = "path"
    public static let components = "components"
    public static func extra(_ topic: String) -> String { "extra:\(topic)" }
}

/// A recorded practice session: every pose update, time-stamped from the start of the recording.
public struct SessionRecording: Codable, Equatable, Sendable {
    public struct Frame: Codable, Equatable, Sendable {
        public var t: Double
        public var channel: String
        public var poses: [Pose3d]

        public init(t: Double, channel: String, poses: [Pose3d]) {
            self.t = t
            self.channel = channel
            self.poses = poses
        }
    }

    public var version = 1
    public var name: String
    public var startDate: Date
    public var layoutID: String
    public var duration: Double
    public var frames: [Frame]

    public init(name: String, startDate: Date, layoutID: String, duration: Double, frames: [Frame]) {
        self.name = name
        self.startDate = startDate
        self.layoutID = layoutID
        self.duration = duration
        self.frames = frames
    }

    public func jsonData() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }

    public static func load(_ data: Data) throws -> SessionRecording {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(SessionRecording.self, from: data)
    }

    /// Actual vs. target with the error at every actual update, for spreadsheets.
    public func csv() -> String {
        let index = ReplayIndex(self)
        var lines = ["time_s,actual_x,actual_y,actual_deg,target_x,target_y,target_deg,error_m,heading_error_deg"]
        for f in frames where f.channel == Channel.actual {
            guard let a = f.poses.first?.pose2d else { continue }
            var row = [f.t, a.x, a.y, Angle.degrees(a.theta)].map { String(format: "%.4f", $0) }
            if let t = index.poses(Channel.target, at: f.t)?.first?.pose2d {
                let e = PoseError(actual: a, target: t)
                row += [t.x, t.y, Angle.degrees(t.theta), e.distance, Angle.degrees(e.heading)].map { String(format: "%.4f", $0) }
            } else {
                row += ["", "", "", "", ""]
            }
            lines.append(row.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

public final class SessionRecorder {
    public private(set) var isRecording = false
    private var start: Double = 0
    private var startDate = Date()
    private var frames: [SessionRecording.Frame] = []
    public var maxFrames = 400_000

    public init() {}

    public func begin(now: Double) {
        frames.removeAll(keepingCapacity: true)
        start = now
        startDate = Date()
        isRecording = true
    }

    public func record(_ channel: String, _ poses: [Pose3d], now: Double) {
        guard isRecording, frames.count < maxFrames else { return }
        frames.append(.init(t: now - start, channel: channel, poses: poses))
    }

    public var elapsed: Double { frames.last?.t ?? 0 }

    public func finish(now: Double, name: String, layoutID: String) -> SessionRecording {
        isRecording = false
        let rec = SessionRecording(name: name, startDate: startDate, layoutID: layoutID,
                                   duration: max(now - start, 0), frames: frames)
        frames.removeAll()
        return rec
    }
}

/// Fast lookups into a recording for playback.
public struct ReplayIndex {
    private var byChannel: [String: [SessionRecording.Frame]] = [:]
    public let duration: Double

    public init(_ rec: SessionRecording) {
        for f in rec.frames { byChannel[f.channel, default: []].append(f) }
        for k in byChannel.keys { byChannel[k]!.sort { $0.t < $1.t } }
        duration = max(rec.duration, rec.frames.map(\.t).max() ?? 0)
    }

    public var channels: [String] { byChannel.keys.sorted() }

    /// The latest value at or before `t`.
    public func poses(_ channel: String, at t: Double) -> [Pose3d]? {
        guard let list = byChannel[channel], !list.isEmpty else { return nil }
        var lo = 0, hi = list.count - 1
        if list[0].t > t { return nil }
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if list[mid].t <= t { lo = mid } else { hi = mid - 1 }
        }
        return list[lo].poses
    }

    /// Single-pose values between two times, for drawing trails.
    public func history(_ channel: String, from: Double, to: Double) -> [Pose3d] {
        (byChannel[channel] ?? []).filter { $0.t >= from && $0.t <= to }.compactMap(\.poses.first)
    }
}
