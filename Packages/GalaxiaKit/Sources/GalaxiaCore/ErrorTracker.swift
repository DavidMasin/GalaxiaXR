import Foundation

public struct PoseError: Equatable, Sendable {
    /// Field-relative offset from the actual pose to the target pose, meters.
    public var dx: Double
    public var dy: Double
    /// Target heading minus actual heading, radians in (-pi, pi].
    public var heading: Double

    public var distance: Double { (dx * dx + dy * dy).squareRoot() }

    public init(actual: Pose2d, target: Pose2d) {
        dx = target.x - actual.x
        dy = target.y - actual.y
        heading = Angle.wrap(target.theta - actual.theta)
    }

    /// The offset in the robot's own frame: forward (+) / back, and left (+) / right.
    public func robotRelative(actualHeading: Double) -> (forward: Double, left: Double) {
        let c = cos(actualHeading), s = sin(actualHeading)
        return (dx * c + dy * s, -dx * s + dy * c)
    }
}

public enum ErrorLevel: Int, Comparable, Sendable {
    case ok, warning, alert
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Keeps a rolling window of tracking error for the HUD and sparkline.
public final class ErrorTracker {
    public struct Sample: Equatable, Sendable {
        public var time: Double
        public var distance: Double
        public var heading: Double
    }

    public var window: Double
    public private(set) var samples: [Sample] = []
    public private(set) var latest: PoseError?

    public init(window: Double = 10) {
        self.window = window
    }

    public func reset() {
        samples.removeAll()
        latest = nil
    }

    @discardableResult
    public func add(actual: Pose2d, target: Pose2d, time: Double) -> PoseError {
        let e = PoseError(actual: actual, target: target)
        latest = e
        samples.append(Sample(time: time, distance: e.distance, heading: abs(e.heading)))
        let cutoff = time - window
        if let first = samples.firstIndex(where: { $0.time >= cutoff }), first > 0 {
            samples.removeFirst(first)
        }
        return e
    }

    public var rms: Double {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + $1.distance * $1.distance } / Double(samples.count)).squareRoot()
    }

    public var maxDistance: Double { samples.map(\.distance).max() ?? 0 }
    public var maxHeading: Double { samples.map(\.heading).max() ?? 0 }

    public static func level(_ e: PoseError, threshold: Double, headingThreshold: Double) -> ErrorLevel {
        if e.distance > threshold || abs(e.heading) > headingThreshold { return .alert }
        if e.distance > threshold * 0.5 || abs(e.heading) > headingThreshold * 0.5 { return .warning }
        return .ok
    }
}
