import ARKit
import AprilTagKit
import Foundation
import QuartzCore
import GalaxiaCore
import simd

/// Runs AprilTag detection on ARKit camera frames off the main thread and turns each
/// detection into a world-space sighting, using LiDAR depth to sharpen the range when it agrees.
final class TagPipeline {
    struct Config {
        var tagSize: Double
        var maxDistance: Double
        var useDepth: Bool
        var knownIDs: Set<Int>
        var ignoredIDs: Set<Int>
    }

    struct Output {
        var sightings: [TagSighting]
        var visible: Set<Int>
        var timestamp: Double
        var detectMillis: Double
    }

    private let detector = AprilTagDetector(decimate: 2, threads: 4, refineEdges: true, maxHamming: 1)
    private let queue = DispatchQueue(label: "galaxia.apriltag", qos: .userInitiated)
    private var busy = false
    private var lastRun: TimeInterval = 0
    var maxRate: Double = 15

    /// Call from the ARSession delegate on the main thread. Skips frames while busy.
    func process(_ frame: ARFrame, config: Config, completion: @escaping (Output) -> Void) {
        guard !busy, frame.timestamp - lastRun >= 1 / maxRate else { return }
        guard case .normal = frame.camera.trackingState else { return }
        busy = true
        lastRun = frame.timestamp

        let image = frame.capturedImage
        let k = frame.camera.intrinsics
        let intrinsics = CameraIntrinsics(fx: Double(k[0][0]), fy: Double(k[1][1]), cx: Double(k[2][0]), cy: Double(k[2][1]))
        let camera = frame.camera.transform.doubleMatrix
        let depthData = config.useDepth ? (frame.smoothedSceneDepth ?? frame.sceneDepth) : nil
        let depthMap = depthData?.depthMap
        let confidence = depthData?.confidenceMap
        let timestamp = frame.timestamp
        let detector = self.detector

        queue.async { [weak self] in
            let start = CACurrentMediaTime()
            let out = Self.run(detector: detector, image: image, intrinsics: intrinsics, camera: camera,
                               depthMap: depthMap, confidence: confidence, config: config, timestamp: timestamp)
            let ms = (CACurrentMediaTime() - start) * 1000
            DispatchQueue.main.async {
                self?.busy = false
                completion(Output(sightings: out.0, visible: out.1, timestamp: timestamp, detectMillis: ms))
            }
        }
    }

    private static func run(detector: AprilTagDetector, image: CVPixelBuffer, intrinsics: CameraIntrinsics,
                            camera: simd_double4x4, depthMap: CVPixelBuffer?, confidence: CVPixelBuffer?,
                            config: Config, timestamp: Double) -> ([TagSighting], Set<Int>) {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard CVPixelBufferGetPlaneCount(image) >= 1,
              let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return ([], []) }
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)

        // The luma plane of ARKit's YCbCr image is already the grayscale image the detector needs.
        let detections = detector.detect(gray: base.assumingMemoryBound(to: UInt8.self), width: width, height: height,
                                         bytesPerRow: stride, intrinsics: intrinsics, tagSize: config.tagSize)

        var sightings: [TagSighting] = []
        var visible = Set<Int>()
        let camPos = camera.translation
        for det in detections {
            guard config.knownIDs.contains(det.id), det.hamming <= 1, det.decisionMargin >= 25 else { continue }
            visible.insert(det.id)
            guard !config.ignoredIDs.contains(det.id) else { continue }
            var t = det.translation
            guard t.z > 0.15, det.distance <= config.maxDistance else { continue }

            var refined = false
            if let depthMap, let d = sampleDepth(depthMap, confidence: confidence, pixel: det.center,
                                                 imageSize: SIMD2(Double(width), Double(height))) {
                let ratio = d / t.z
                // Only trust LiDAR when it agrees roughly with the tag solve (it may hit something else).
                if d < 5, abs(ratio - 1) < 0.2 {
                    t *= ratio
                    refined = true
                }
            }

            let world = TagGeometry.worldPoseOfTag(cameraTransform: camera, rotationCV: det.rotation, translationCV: t)
            let toCam = simd_normalize(camPos - world.translation)
            let cosine = simd_dot(world.rotation.columns.0, toCam)
            guard cosine > 0.1 else { continue } // seen almost edge-on or from behind: unreliable
            let w = TagSighting.weight(decisionMargin: Double(det.decisionMargin), distance: simd_length(t),
                                       viewingCosine: cosine, hamming: det.hamming, depthRefined: refined)
            sightings.append(TagSighting(id: det.id, position: world.translation, rotation: world.rotation, weight: w,
                                         timestamp: timestamp, distance: simd_length(t), depthRefined: refined))
        }
        return (sightings, visible)
    }

    /// Median of high-confidence LiDAR depth around a camera pixel, meters.
    private static func sampleDepth(_ depth: CVPixelBuffer, confidence: CVPixelBuffer?, pixel: SIMD2<Double>,
                                    imageSize: SIMD2<Double>) -> Double? {
        CVPixelBufferLockBaseAddress(depth, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depth, .readOnly) }
        if let confidence { CVPixelBufferLockBaseAddress(confidence, .readOnly) }
        defer { if let confidence { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) } }

        guard let dBase = CVPixelBufferGetBaseAddress(depth) else { return nil }
        let w = CVPixelBufferGetWidth(depth), h = CVPixelBufferGetHeight(depth)
        let dRow = CVPixelBufferGetBytesPerRow(depth)
        let cBase = confidence.flatMap { CVPixelBufferGetBaseAddress($0) }
        let cRow = confidence.map { CVPixelBufferGetBytesPerRow($0) } ?? 0

        let cx = Int(pixel.x / imageSize.x * Double(w))
        let cy = Int(pixel.y / imageSize.y * Double(h))
        var values: [Float] = []
        for y in (cy - 2)...(cy + 2) where y >= 0 && y < h {
            for x in (cx - 2)...(cx + 2) where x >= 0 && x < w {
                if let cBase {
                    let c = cBase.advanced(by: y * cRow + x).assumingMemoryBound(to: UInt8.self).pointee
                    if c < UInt8(ARConfidenceLevel.high.rawValue) { continue }
                }
                let v = dBase.advanced(by: y * dRow + x * 4).assumingMemoryBound(to: Float32.self).pointee
                if v.isFinite && v > 0.1 { values.append(v) }
            }
        }
        guard values.count >= 8 else { return nil }
        values.sort()
        return Double(values[values.count / 2])
    }
}
