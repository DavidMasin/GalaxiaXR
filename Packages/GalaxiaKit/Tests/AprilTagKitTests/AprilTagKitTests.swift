import XCTest
import simd
@testable import AprilTagKit
import GalaxiaCore

final class AprilTagKitTests: XCTestCase {
    static func tagImage() -> [[UInt8]] {
        let cells = AprilTagImage.cells(id: 0)!
        return (0..<10).map { y in Array(cells[(y * 10)..<(y * 10 + 10)]) }
    }

    func render(yaw: Double, center: SIMD3<Double>, fx: Double, width: Int, height: Int, tagSize: Double) -> [UInt8] {
        let tag = Self.tagImage()
        let cx = Double(width) / 2, cy = Double(height) / 2
        let c = cos(yaw), s = sin(yaw)
        let ax = SIMD3(c, 0, -s), ay = SIMD3(0.0, 1, 0), n = SIMD3(s, 0, c)
        var px = [UInt8](repeating: 128, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let d = SIMD3((Double(x) - cx) / fx, (Double(y) - cy) / fx, 1)
                let t = simd_dot(n, center) / simd_dot(n, d)
                let p = d * t - center
                let u = simd_dot(p, ax) / (tagSize / 8) + 5
                let v = simd_dot(p, ay) / (tagSize / 8) + 5
                let iu = Int(floor(u)), iv = Int(floor(v))
                if iu >= 0, iv >= 0, iu < 10, iv < 10 { px[y * width + x] = tag[iv][iu] }
            }
        }
        return px
    }

    func testDetectsAndSolvesPose() throws {
        let w = 960, h = 720, fx = 725.0, size = 0.1651
        let pixels = render(yaw: 0.4, center: SIMD3(0.1, 0.05, 1.2), fx: fx, width: w, height: h, tagSize: size)
        let detector = AprilTagDetector(decimate: 1, threads: 2)
        let dets = detector.detect(pixels: pixels, width: w, height: h,
                                   intrinsics: CameraIntrinsics(fx: fx, fy: fx, cx: Double(w) / 2, cy: Double(h) / 2),
                                   tagSize: size)
        let det = try XCTUnwrap(dets.first, "no tag found")
        XCTAssertEqual(det.id, 0)
        XCTAssertEqual(simd_distance(det.translation, SIMD3(0.1, 0.05, 1.2)), 0, accuracy: 0.02)
        // AprilTag x axis should follow the tag's rotated right direction.
        XCTAssertEqual(simd_distance(det.rotation.columns.0, SIMD3(cos(0.4), 0, -sin(0.4))), 0, accuracy: 0.05)

        // Through TagGeometry, the WPILib face normal must point back toward the camera.
        let world = TagGeometry.worldPoseOfTag(cameraTransform: matrix_identity_double4x4,
                                               rotationCV: det.rotation, translationCV: det.translation)
        let toCamera = simd_normalize(-world.translation)
        XCTAssertGreaterThan(simd_dot(world.rotation.columns.0, toCamera), 0.8)
        XCTAssertGreaterThan(world.rotation.columns.2.y, 0.95, "tag +z is up")
    }
}
