import Foundation

/// Fake robot data so the app can be tried with no robot: a figure eight around the field
/// center, with the "actual" robot lagging and wobbling around the target.
public struct DemoGenerator {
    public var center: SIMD2<Double>
    public var radiusX: Double
    public var radiusY: Double
    public var period: Double

    public init(layout: FieldLayout) {
        center = SIMD2(layout.length / 2, layout.width / 2)
        radiusX = min(4, layout.length / 4)
        radiusY = min(1.8, layout.width / 4)
        period = 16
    }

    func point(_ s: Double) -> SIMD2<Double> {
        // Lemniscate of Gerono: x = sin(s), y = sin(s)cos(s)
        SIMD2(center.x + radiusX * sin(s), center.y + radiusY * 2 * sin(s) * cos(s))
    }

    func heading(_ s: Double) -> Double {
        let a = point(s - 0.01), b = point(s + 0.01)
        return atan2(b.y - a.y, b.x - a.x)
    }

    public func target(at t: Double) -> Pose2d {
        let s = 2 * .pi * t / period
        let p = point(s)
        return Pose2d(x: p.x, y: p.y, theta: heading(s))
    }

    public func actual(at t: Double) -> Pose2d {
        let s = 2 * .pi * (t - 0.18) / period
        let p = point(s)
        let wobble = 0.06 * sin(t * 2.3) + 0.03 * sin(t * 7.1)
        let h = heading(s)
        return Pose2d(x: p.x - sin(h) * wobble, y: p.y + cos(h) * wobble, theta: h + 0.08 * sin(t * 1.7))
    }

    public func path(samples: Int = 120) -> [Pose2d] {
        (0...samples).map { i in
            let s = 2 * .pi * Double(i) / Double(samples)
            let p = point(s)
            return Pose2d(x: p.x, y: p.y, theta: heading(s))
        }
    }

    /// A pretend vision estimate that jitters around the actual pose.
    public func vision(at t: Double) -> Pose2d {
        let a = actual(at: t)
        return Pose2d(x: a.x + 0.05 * sin(t * 13), y: a.y + 0.05 * cos(t * 11), theta: a.theta)
    }
}
