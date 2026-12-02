import Foundation
import simd

/// One sighting of an AprilTag, already placed in ARKit world coordinates.
public struct TagSighting: Equatable, Sendable {
    public var id: Int
    /// Tag center in AR world coordinates (meters, y up).
    public var position: SIMD3<Double>
    /// Tag axes in AR world coordinates, WPILib tag convention (column 0 = out of the tag face).
    public var rotation: simd_double3x3
    /// Relative trust in this sighting (bigger is better).
    public var weight: Double
    public var timestamp: Double
    public var distance: Double
    public var depthRefined: Bool

    public init(id: Int, position: SIMD3<Double>, rotation: simd_double3x3, weight: Double,
                timestamp: Double, distance: Double, depthRefined: Bool = false) {
        self.id = id
        self.position = position
        self.rotation = rotation
        self.weight = weight
        self.timestamp = timestamp
        self.distance = distance
        self.depthRefined = depthRefined
    }

    public var normal: SIMD3<Double> { rotation.columns.0 }

    /// Weight for a sighting from detector quality, range and viewing angle.
    public static func weight(decisionMargin: Double, distance: Double, viewingCosine: Double,
                              hamming: Int, depthRefined: Bool) -> Double {
        let margin = min(max(decisionMargin / 120, 0.15), 1)
        let range = 1 / (1 + pow(distance / 2.5, 2))
        let angle = max(viewingCosine, 0.15)
        let bits = hamming == 0 ? 1.0 : 0.3
        return margin * range * angle * bits * (depthRefined ? 1.6 : 1)
    }
}

public enum AlignmentQuality: Int, Comparable, Sendable, CaseIterable {
    case none, weak, good, excellent

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .none: return "Not aligned"
        case .weak: return "Rough"
        case .good: return "Good"
        case .excellent: return "Excellent"
        }
    }
}

public struct TagFitInfo: Equatable, Sendable, Identifiable {
    public var id: Int
    public var sightings: Int
    /// Distance between where the tag was seen and where the layout says it is, after the fit.
    public var residual: Double
    public var inlier: Bool
    public var lastSeen: Double
    /// Where the phone measured the tag, in field coordinates.
    public var measuredFieldPosition: SIMD3<Double>
    public var measuredFieldYaw: Double
}

public struct AlignmentResult: Equatable, Sendable {
    public var transform: FieldTransform
    public var tags: [TagFitInfo]
    public var rmsResidual: Double
    /// Largest distance between two inlier tags (a wider spread pins down yaw better).
    public var spread: Double
    public var quality: AlignmentQuality

    public var inlierCount: Int { tags.filter(\.inlier).count }
    public var outliers: [TagFitInfo] { tags.filter { !$0.inlier } }

    /// A rough 1-sigma accuracy estimate for display, meters.
    public var estimatedAccuracy: Double {
        inlierCount <= 1 ? max(0.05, rmsResidual) : max(0.01, rmsResidual)
    }
}

/// Works out where the WPILib field sits in the AR world from AprilTag sightings.
///
/// The fit has four degrees of freedom (yaw, x, y, z) because ARKit's world is already level.
/// Tag centers drive a weighted 2D Procrustes fit; tag face directions add yaw information so a
/// single tag is enough to start. Tags that disagree with the rest are dropped as outliers.
public final class FieldAligner {
    public var layout: FieldLayout
    /// How long a sighting stays in the fit, seconds.
    public var memory: Double = 30
    public var maxSightingsPerTag = 60
    /// Lever arm (m) that converts a tag's face direction into yaw information.
    public var normalLever: Double = 0.5
    public var outlierThreshold: Double = 0.15

    private var history: [Int: [TagSighting]] = [:]

    public init(layout: FieldLayout) {
        self.layout = layout
    }

    public func reset() {
        history.removeAll()
    }

    public var seenTagIDs: [Int] { history.keys.sorted() }

    public func add(_ sightings: [TagSighting]) {
        for s in sightings where layout.tags[s.id] != nil {
            var list = history[s.id, default: []]
            list.append(s)
            if list.count > maxSightingsPerTag { list.removeFirst(list.count - maxSightingsPerTag) }
            history[s.id] = list
        }
    }

    /// Drops sightings older than `memory` seconds before `now`.
    public func prune(now: Double) {
        for (id, list) in history {
            let kept = list.filter { now - $0.timestamp <= memory }
            history[id] = kept.isEmpty ? nil : kept
        }
    }

    struct Aggregate {
        var id: Int
        var position: SIMD3<Double>
        var normal: SIMD3<Double>
        var weight: Double
        var count: Int
        var lastSeen: Double
    }

    /// Robust per-tag average: drop sightings far from the median, then take a weighted mean.
    func aggregates() -> [Aggregate] {
        history.compactMap { id, list -> Aggregate? in
            guard !list.isEmpty else { return nil }
            let median = SIMD3(
                Self.median(list.map(\.position.x)),
                Self.median(list.map(\.position.y)),
                Self.median(list.map(\.position.z)))
            var kept = list.filter { simd_distance($0.position, median) < 0.08 }
            if kept.isEmpty { kept = list }
            let wsum = kept.reduce(0) { $0 + $1.weight }
            guard wsum > 0 else { return nil }
            let pos = kept.reduce(SIMD3<Double>()) { $0 + $1.position * $1.weight } / wsum
            let n = kept.reduce(SIMD3<Double>()) { $0 + $1.normal * $1.weight }
            let normal = simd_length(n) > 1e-9 ? simd_normalize(n) : SIMD3(1, 0, 0)
            // Many consistent sightings earn more trust, with diminishing returns.
            let weight = (wsum / Double(kept.count)) * sqrt(Double(kept.count))
            return Aggregate(id: id, position: pos, normal: normal, weight: weight, count: kept.count,
                             lastSeen: kept.map(\.timestamp).max() ?? 0)
        }
        .sorted { $0.id < $1.id }
    }

    public func solve() -> AlignmentResult? {
        let all = aggregates()
        guard !all.isEmpty else { return nil }

        var active = all
        var transform = Self.fit(active, layout: layout, lever: normalLever)
        // Up to two rounds of outlier rejection, never dropping below two tags.
        for _ in 0..<2 where active.count >= 3 {
            let residuals = active.map { residual(of: $0, transform: transform) }
            let med = Self.median(residuals)
            let limit = max(outlierThreshold, 3 * med)
            let kept = zip(active, residuals).filter { $0.1 <= limit }.map(\.0)
            if kept.count == active.count || kept.count < 2 { break }
            active = kept
            transform = Self.fit(active, layout: layout, lever: normalLever)
        }

        let activeIDs = Set(active.map(\.id))
        let infos: [TagFitInfo] = all.map { a in
            let field = transform.fieldPoint(fromAR: a.position)
            let n = transform.rotation.transpose * a.normal
            return TagFitInfo(id: a.id, sightings: a.count, residual: residual(of: a, transform: transform),
                              inlier: activeIDs.contains(a.id), lastSeen: a.lastSeen,
                              measuredFieldPosition: field, measuredFieldYaw: atan2(n.y, n.x))
        }
        let inl = infos.filter(\.inlier)
        let rms = sqrt(inl.reduce(0) { $0 + $1.residual * $1.residual } / Double(max(inl.count, 1)))

        var spread = 0.0
        let pts = active.compactMap { layout.tags[$0.id]?.pose.translation }
        for i in pts.indices { for j in pts.indices where j > i { spread = max(spread, simd_distance(pts[i], pts[j])) } }

        let quality: AlignmentQuality
        if active.count >= 3 && rms <= 0.03 && spread >= 2 { quality = .excellent }
        else if active.count >= 2 && rms <= 0.08 && spread >= 0.5 { quality = .good }
        else { quality = .weak }

        return AlignmentResult(transform: transform, tags: infos, rmsResidual: rms, spread: spread, quality: quality)
    }

    func residual(of a: Aggregate, transform: FieldTransform) -> Double {
        guard let tag = layout.tags[a.id] else { return .infinity }
        return simd_distance(transform.arPoint(fromField: tag.pose.translation), a.position)
    }

    /// Weighted 4-DOF fit. Works in the level plane using (AR x, -AR z), which lines up with
    /// field (x, y) when yaw is zero.
    static func fit(_ tags: [Aggregate], layout: FieldLayout, lever: Double) -> FieldTransform {
        struct Pair { var o: SIMD2<Double>; var oh: Double; var on: SIMD2<Double>
                      var q: SIMD2<Double>; var qh: Double; var qn: SIMD2<Double>; var w: Double }
        let pairs: [Pair] = tags.compactMap { a in
            guard let tag = layout.tags[a.id] else { return nil }
            let qn3 = tag.normal
            return Pair(o: SIMD2(a.position.x, -a.position.z), oh: a.position.y,
                        on: SIMD2(a.normal.x, -a.normal.z),
                        q: SIMD2(tag.pose.x, tag.pose.y), qh: tag.pose.z,
                        qn: SIMD2(qn3.x, qn3.y), w: a.weight)
        }
        guard !pairs.isEmpty else { return FieldTransform(yaw: 0, translation: .zero) }
        let wsum = pairs.reduce(0) { $0 + $1.w }
        let oMean = pairs.reduce(SIMD2<Double>()) { $0 + $1.o * $1.w } / wsum
        let qMean = pairs.reduce(SIMD2<Double>()) { $0 + $1.q * $1.w } / wsum

        var sCross = 0.0, sDot = 0.0
        let l2 = lever * lever
        for p in pairs {
            let a = p.q - qMean, b = p.o - oMean
            sCross += p.w * (a.x * b.y - a.y * b.x)
            sDot += p.w * simd_dot(a, b)
            // Face directions only count when they are not pointing straight up or down.
            let qnl = simd_length(p.qn), onl = simd_length(p.on)
            if qnl > 0.3 && onl > 0.3 {
                let qa = p.qn / qnl, ob = p.on / onl
                sCross += p.w * l2 * (qa.x * ob.y - qa.y * ob.x)
                sDot += p.w * l2 * simd_dot(qa, ob)
            }
        }
        let yaw = atan2(sCross, sDot)
        let c = cos(yaw), s = sin(yaw)
        let rq = SIMD2(c * qMean.x - s * qMean.y, s * qMean.x + c * qMean.y)
        let t2 = oMean - rq
        let h = pairs.reduce(0) { $0 + ($1.oh - $1.qh) * $1.w } / wsum
        return FieldTransform(yaw: yaw, translation: SIMD3(t2.x, h, -t2.y))
    }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// A layout built from where the phone actually measured each tag, for surveying practice fields.
    public func measuredLayout(from result: AlignmentResult, name: String) -> FieldLayout {
        var tags: [FieldLayout.Tag] = []
        for info in result.tags {
            guard let official = layout.tags[info.id] else { continue }
            var pose = official.pose
            pose.x = info.measuredFieldPosition.x
            pose.y = info.measuredFieldPosition.y
            pose.z = info.measuredFieldPosition.z
            // Keep the official pitch, swap in the measured heading.
            let officialYaw = official.pose.yaw
            let dq = simd_quatd(angle: Angle.wrap(info.measuredFieldYaw - officialYaw), axis: SIMD3(0, 0, 1))
            let q = simd_normalize(dq * official.pose.rotation)
            pose = Pose3d(translation: pose.translation, rotation: q)
            tags.append(.init(id: info.id, pose: pose))
        }
        return FieldLayout(name: name, length: layout.length, width: layout.width, tags: tags)
    }
}
