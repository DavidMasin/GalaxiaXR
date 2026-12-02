import CAprilTag
import Foundation
import simd

/// Pinhole camera intrinsics in pixels for the image being searched.
public struct CameraIntrinsics: Equatable, Sendable {
    public var fx: Double
    public var fy: Double
    public var cx: Double
    public var cy: Double

    public init(fx: Double, fy: Double, cx: Double, cy: Double) {
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
    }
}

/// A tag-36h11 detection with its pose relative to the camera.
public struct AprilTagDetection: Equatable, Sendable {
    public var id: Int
    public var hamming: Int
    public var decisionMargin: Float
    /// Corners in pixels: bottom-left, bottom-right, top-right, top-left.
    public var corners: [SIMD2<Double>]
    public var center: SIMD2<Double>
    /// Tag orientation in the OpenCV camera frame (x right, y down, z forward).
    /// Columns are the AprilTag tag axes: x right, y down, z into the tag.
    public var rotation: simd_double3x3
    /// Tag center in the OpenCV camera frame, meters.
    public var translation: SIMD3<Double>
    /// Object-space error reported by the pose solver (lower is better).
    public var poseError: Double

    public var distance: Double { simd_length(translation) }
}

/// Finds FRC AprilTags (36h11) in 8-bit grayscale images, such as the luma plane of an ARKit frame.
/// Not thread-safe: use one detector per queue.
public final class AprilTagDetector {
    private let handle: OpaquePointer
    private var buffer: [galaxia_tag]

    /// - Parameters:
    ///   - decimate: downsampling used to find tag outlines. 2 is a good balance at 1920x1440.
    ///   - threads: worker threads used by the detector.
    ///   - maxHamming: bit errors that may be corrected. 0 or 1 is recommended.
    public init(decimate: Float = 2, threads: Int = 4, refineEdges: Bool = true, maxHamming: Int = 1, maxTags: Int = 32) {
        guard let h = galaxia_detector_create(decimate, Int32(threads), refineEdges ? 1 : 0, Int32(maxHamming)) else {
            fatalError("Could not allocate the AprilTag detector")
        }
        handle = h
        buffer = Array(repeating: galaxia_tag(), count: maxTags)
    }

    deinit {
        galaxia_detector_destroy(handle)
    }

    public var decimate: Float = 2 {
        didSet { galaxia_detector_set_decimate(handle, decimate) }
    }

    public func detect(gray: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int,
                       intrinsics: CameraIntrinsics, tagSize: Double) -> [AprilTagDetection] {
        let capacity = buffer.count
        let count = buffer.withUnsafeMutableBufferPointer { out -> Int32 in
            galaxia_detect(handle, gray, Int32(width), Int32(height), Int32(bytesPerRow),
                           tagSize, intrinsics.fx, intrinsics.fy, intrinsics.cx, intrinsics.cy,
                           out.baseAddress, Int32(capacity))
        }
        guard count > 0 else { return [] }
        return (0..<Int(count)).map { Self.convert(buffer[$0]) }
    }

    /// Convenience for tests and tools: detect in a tightly packed grayscale byte array.
    public func detect(pixels: [UInt8], width: Int, height: Int,
                       intrinsics: CameraIntrinsics, tagSize: Double) -> [AprilTagDetection] {
        pixels.withUnsafeBufferPointer { p in
            detect(gray: p.baseAddress!, width: width, height: height, bytesPerRow: width,
                   intrinsics: intrinsics, tagSize: tagSize)
        }
    }

    private static func convert(_ t: galaxia_tag) -> AprilTagDetection {
        var tag = t
        let corners: [Double] = withUnsafeBytes(of: &tag.corners) { Array($0.bindMemory(to: Double.self)) }
        let r: [Double] = withUnsafeBytes(of: &tag.R) { Array($0.bindMemory(to: Double.self)) }
        let tr: [Double] = withUnsafeBytes(of: &tag.t) { Array($0.bindMemory(to: Double.self)) }
        let c: [Double] = withUnsafeBytes(of: &tag.center) { Array($0.bindMemory(to: Double.self)) }
        // r is row-major; simd matrices are built from columns.
        let rotation = simd_double3x3(rows: [
            SIMD3(r[0], r[1], r[2]),
            SIMD3(r[3], r[4], r[5]),
            SIMD3(r[6], r[7], r[8]),
        ])
        return AprilTagDetection(
            id: Int(tag.id),
            hamming: Int(tag.hamming),
            decisionMargin: tag.decision_margin,
            corners: (0..<4).map { SIMD2(corners[2 * $0], corners[2 * $0 + 1]) },
            center: SIMD2(c[0], c[1]),
            rotation: rotation,
            translation: SIMD3(tr[0], tr[1], tr[2]),
            poseError: tag.pose_error
        )
    }
}

public enum AprilTagImage {
    /// The 10x10 cell pattern for a tag-36h11 id (0 = black, 255 = white), including the white border.
    public static func cells(id: Int) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: 100)
        let ok = out.withUnsafeMutableBufferPointer { galaxia_render_tag(Int32(id), $0.baseAddress) }
        return ok == 1 ? out : nil
    }
}
