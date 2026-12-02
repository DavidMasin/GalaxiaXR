import Foundation
import simd

/// A 2D pose on the field in WPILib coordinates: meters, radians, origin at the blue alliance
/// wall's right corner, +x toward the red alliance, +y to the left, counter-clockwise positive.
public struct Pose2d: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var theta: Double

    public init(x: Double, y: Double, theta: Double) {
        self.x = x
        self.y = y
        self.theta = theta
    }

    public var translation: SIMD2<Double> { SIMD2(x, y) }

    public var pose3d: Pose3d { Pose3d(x: x, y: y, z: 0, yaw: theta) }
}

/// A 3D pose on the field in WPILib coordinates (z up). Rotation is a unit quaternion.
public struct Pose3d: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var qw: Double
    public var qx: Double
    public var qy: Double
    public var qz: Double

    public init(x: Double, y: Double, z: Double, qw: Double, qx: Double, qy: Double, qz: Double) {
        self.x = x
        self.y = y
        self.z = z
        self.qw = qw
        self.qx = qx
        self.qy = qy
        self.qz = qz
    }

    public init(x: Double, y: Double, z: Double, yaw: Double) {
        self.init(x: x, y: y, z: z, qw: cos(yaw / 2), qx: 0, qy: 0, qz: sin(yaw / 2))
    }

    public init(translation: SIMD3<Double>, rotation: simd_quatd) {
        self.init(x: translation.x, y: translation.y, z: translation.z,
                  qw: rotation.real, qx: rotation.imag.x, qy: rotation.imag.y, qz: rotation.imag.z)
    }

    public var translation: SIMD3<Double> { SIMD3(x, y, z) }

    public var rotation: simd_quatd {
        let q = simd_quatd(ix: qx, iy: qy, iz: qz, r: qw)
        let len = simd_length(q.vector)
        return len > 1e-9 ? simd_normalize(q) : simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    }

    public var rotationMatrix: simd_double3x3 { simd_double3x3(rotation) }

    /// Rotation about the field z axis, radians.
    public var yaw: Double {
        atan2(2 * (qw * qz + qx * qy), 1 - 2 * (qy * qy + qz * qz))
    }

    public var pose2d: Pose2d { Pose2d(x: x, y: y, theta: yaw) }

    public var matrix: simd_double4x4 {
        let r = rotationMatrix
        return simd_double4x4(columns: (
            SIMD4(r.columns.0, 0),
            SIMD4(r.columns.1, 0),
            SIMD4(r.columns.2, 0),
            SIMD4(translation, 1)
        ))
    }
}

extension Pose3d: Codable {
    // Stored compactly as [x, y, z, qw, qx, qy, qz] to keep recordings small.
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        self.init(x: try c.decode(Double.self), y: try c.decode(Double.self), z: try c.decode(Double.self),
                  qw: try c.decode(Double.self), qx: try c.decode(Double.self),
                  qy: try c.decode(Double.self), qz: try c.decode(Double.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        for v in [x, y, z, qw, qx, qy, qz] {
            try c.encode((v * 1e5).rounded() / 1e5)
        }
    }
}

public enum Angle {
    /// Wraps an angle to (-pi, pi].
    public static func wrap(_ a: Double) -> Double {
        var r = a.truncatingRemainder(dividingBy: 2 * .pi)
        if r > .pi { r -= 2 * .pi }
        if r <= -.pi { r += 2 * .pi }
        return r
    }

    public static func degrees(_ r: Double) -> Double { r * 180 / .pi }
    public static func radians(_ d: Double) -> Double { d * .pi / 180 }
}

public extension simd_double4x4 {
    var translation: SIMD3<Double> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }

    var rotation: simd_double3x3 {
        simd_double3x3(columns: (
            SIMD3(columns.0.x, columns.0.y, columns.0.z),
            SIMD3(columns.1.x, columns.1.y, columns.1.z),
            SIMD3(columns.2.x, columns.2.y, columns.2.z)
        ))
    }

    init(rotation r: simd_double3x3, translation t: SIMD3<Double>) {
        self.init(columns: (SIMD4(r.columns.0, 0), SIMD4(r.columns.1, 0), SIMD4(r.columns.2, 0), SIMD4(t, 1)))
    }

    var floatMatrix: simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4<Float>(columns.0), SIMD4<Float>(columns.1), SIMD4<Float>(columns.2), SIMD4<Float>(columns.3)
        ))
    }
}

public extension simd_float4x4 {
    var doubleMatrix: simd_double4x4 {
        simd_double4x4(columns: (
            SIMD4<Double>(columns.0), SIMD4<Double>(columns.1), SIMD4<Double>(columns.2), SIMD4<Double>(columns.3)
        ))
    }
}

/// Frame conversions between the camera, an AprilTag and the WPILib field.
public enum TagGeometry {
    /// Maps a vector written in the WPILib tag frame (x out of the tag face, y to the viewer's right,
    /// z up) into the AprilTag library's tag frame (x right, y down, z into the tag).
    /// Columns are the WPILib axes expressed in AprilTag axes.
    public static let aprilTagFromWPILibTag = simd_double3x3(columns: (
        SIMD3(0, 0, -1),
        SIMD3(1, 0, 0),
        SIMD3(0, -1, 0)
    ))

    /// OpenCV camera frame (x right, y down, z forward) to ARKit camera frame (x right, y up, z back).
    public static let arCameraFromCVCamera = simd_double3x3(diagonal: SIMD3(1, -1, -1))

    /// Pose of a tag in ARKit world coordinates, with axes in the WPILib tag convention.
    /// - Parameters:
    ///   - cameraTransform: `ARCamera.transform` (camera to world).
    ///   - rotationCV: tag rotation from the detector (OpenCV camera frame, AprilTag tag frame).
    ///   - translationCV: tag center from the detector, OpenCV camera frame.
    public static func worldPoseOfTag(cameraTransform: simd_double4x4,
                                      rotationCV: simd_double3x3,
                                      translationCV: SIMD3<Double>) -> simd_double4x4 {
        let rCam = arCameraFromCVCamera * rotationCV * aprilTagFromWPILibTag
        let tCam = arCameraFromCVCamera * translationCV
        let camToWorld = cameraTransform
        let r = camToWorld.rotation * rCam
        let t = (camToWorld * SIMD4(tCam, 1))
        return simd_double4x4(rotation: r, translation: SIMD3(t.x, t.y, t.z))
    }
}

/// Places the WPILib field inside ARKit's world (y up, gravity aligned).
/// AR point = T(translation) * Ry(yaw) * C * S(scale) * field point, where C swaps the z-up
/// field axes into y-up AR axes: field x -> AR x, field y -> AR -z, field z -> AR y.
public struct FieldTransform: Codable, Equatable, Sendable {
    public var yaw: Double
    public var translation: SIMD3<Double>
    public var scale: Double

    public init(yaw: Double, translation: SIMD3<Double>, scale: Double = 1) {
        self.yaw = yaw
        self.translation = translation
        self.scale = scale
    }

    public static let axisSwap = simd_double3x3(columns: (
        SIMD3(1, 0, 0),
        SIMD3(0, 0, -1),
        SIMD3(0, 1, 0)
    ))

    public static func yRotation(_ a: Double) -> simd_double3x3 {
        let c = cos(a), s = sin(a)
        return simd_double3x3(columns: (SIMD3(c, 0, -s), SIMD3(0, 1, 0), SIMD3(s, 0, c)))
    }

    public var rotation: simd_double3x3 { Self.yRotation(yaw) * Self.axisSwap }

    public var matrix: simd_double4x4 {
        simd_double4x4(rotation: rotation * simd_double3x3(diagonal: SIMD3(repeating: scale)), translation: translation)
    }

    public func arPoint(fromField p: SIMD3<Double>) -> SIMD3<Double> {
        rotation * (p * scale) + translation
    }

    public func fieldPoint(fromAR p: SIMD3<Double>) -> SIMD3<Double> {
        rotation.transpose * (p - translation) / scale
    }

    public func arDirection(fromField d: SIMD3<Double>) -> SIMD3<Double> {
        rotation * d
    }

    /// Intersects a ray given in AR world coordinates with the field floor (field z = 0).
    public func floorIntersection(rayOrigin o: SIMD3<Double>, direction d: SIMD3<Double>) -> SIMD3<Double>? {
        let up = rotation * SIMD3(0, 0, 1)
        let denom = simd_dot(up, d)
        guard abs(denom) > 1e-6 else { return nil }
        let s = simd_dot(up, translation - o) / denom
        guard s > 0 else { return nil }
        return fieldPoint(fromAR: o + d * s)
    }

    /// Smoothly moves toward another transform. `k` is the blend factor in [0, 1].
    public func blended(toward other: FieldTransform, k: Double) -> FieldTransform {
        FieldTransform(yaw: yaw + Angle.wrap(other.yaw - yaw) * k,
                       translation: translation + (other.translation - translation) * k,
                       scale: scale + (other.scale - scale) * k)
    }
}
