import XCTest
import simd
@testable import GalaxiaCore

final class LayoutTests: XCTestCase {
    func testBuiltInLayoutsLoad() throws {
        for entry in FieldLayout.builtIns {
            let layout = try XCTUnwrap(FieldLayout.builtIn(id: entry.id), entry.id)
            XCTAssertEqual(layout.tags.count, 32)
            XCTAssertGreaterThan(layout.length, 16)
        }
    }

    func testJSONRoundTrip() throws {
        let layout = try XCTUnwrap(FieldLayout.builtIn(id: FieldLayout.defaultID))
        let again = try FieldLayout.decode(json: try layout.encodeJSON(), name: layout.name)
        XCTAssertEqual(again.tags.count, layout.tags.count)
        XCTAssertEqual(again.tags[1]!.pose.x, layout.tags[1]!.pose.x, accuracy: 1e-9)
    }
}

final class GeometryTests: XCTestCase {
    func testTagStraightAheadFacesCamera() {
        // Camera at the AR origin looking down -z. A tag 1 m ahead, upright, facing the camera.
        let world = TagGeometry.worldPoseOfTag(cameraTransform: matrix_identity_double4x4,
                                               rotationCV: matrix_identity_double3x3,
                                               translationCV: SIMD3(0, 0, 1))
        XCTAssertEqual(simd_distance(world.translation, SIMD3(0, 0, -1)), 0, accuracy: 1e-9)
        let r = world.rotation
        XCTAssertEqual(simd_distance(r.columns.0, SIMD3(0, 0, 1)), 0, accuracy: 1e-9, "tag face points at the camera")
        XCTAssertEqual(simd_distance(r.columns.1, SIMD3(1, 0, 0)), 0, accuracy: 1e-9, "tag +y is the viewer's right")
        XCTAssertEqual(simd_distance(r.columns.2, SIMD3(0, 1, 0)), 0, accuracy: 1e-9, "tag +z is up")
    }

    func testFieldTransformRoundTrip() {
        let t = FieldTransform(yaw: 0.7, translation: SIMD3(1, -1.2, 3), scale: 0.5)
        let p = SIMD3(3.0, 4.0, 0.5)
        XCTAssertEqual(simd_distance(t.fieldPoint(fromAR: t.arPoint(fromField: p)), p), 0, accuracy: 1e-9)
        // Field z must map to AR up.
        let up = t.arDirection(fromField: SIMD3(0, 0, 1))
        XCTAssertEqual(simd_distance(up, SIMD3(0, 1, 0)), 0, accuracy: 1e-9)
        let m = t.matrix * SIMD4(p, 1)
        XCTAssertEqual(simd_distance(SIMD3(m.x, m.y, m.z), t.arPoint(fromField: p)), 0, accuracy: 1e-9)
    }

    func testFloorIntersection() {
        let t = FieldTransform(yaw: 0.3, translation: SIMD3(0, -1.4, 0))
        let hit = t.floorIntersection(rayOrigin: SIMD3(0.5, 0, 0.5), direction: simd_normalize(SIMD3(0.2, -1, -0.3)))
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit!.z, 0, accuracy: 1e-9)
    }
}

final class AlignerTests: XCTestCase {
    var layout: FieldLayout!

    override func setUp() {
        layout = FieldLayout.builtIn(id: FieldLayout.defaultID)
    }

    func sightings(for truth: FieldTransform, ids: [Int], noise: Double, seed: UInt64, time: Double = 0) -> [TagSighting] {
        var rng = SeededRandom(seed: seed)
        return ids.map { id in
            let tag = layout.tags[id]!
            let pos = truth.arPoint(fromField: tag.pose.translation)
                + SIMD3(rng.gauss(), rng.gauss(), rng.gauss()) * noise
            let rot = truth.rotation * tag.pose.rotationMatrix
            return TagSighting(id: id, position: pos, rotation: rot, weight: 1, timestamp: time, distance: 2)
        }
    }

    func testRecoversTransformFromSeveralTags() throws {
        let truth = FieldTransform(yaw: 1.1, translation: SIMD3(-3, -1.3, 4))
        let aligner = FieldAligner(layout: layout)
        for i in 0..<20 {
            aligner.add(sightings(for: truth, ids: [1, 2, 3, 4, 5, 10], noise: 0.01, seed: UInt64(i)))
        }
        let r = try XCTUnwrap(aligner.solve())
        XCTAssertEqual(Angle.wrap(r.transform.yaw - truth.yaw), 0, accuracy: 0.01)
        XCTAssertEqual(simd_distance(r.transform.translation, truth.translation), 0, accuracy: 0.03)
        XCTAssertEqual(r.inlierCount, 6)
        XCTAssertGreaterThanOrEqual(r.quality, .good)
    }

    func testSingleTagUsesFaceDirection() throws {
        let truth = FieldTransform(yaw: -2.0, translation: SIMD3(2, -1.5, -1))
        let aligner = FieldAligner(layout: layout)
        aligner.add(sightings(for: truth, ids: [7], noise: 0, seed: 1))
        let r = try XCTUnwrap(aligner.solve())
        XCTAssertEqual(Angle.wrap(r.transform.yaw - truth.yaw), 0, accuracy: 1e-6)
        XCTAssertEqual(simd_distance(r.transform.translation, truth.translation), 0, accuracy: 1e-6)
        XCTAssertEqual(r.quality, .weak)
    }

    func testRejectsMovedTag() throws {
        let truth = FieldTransform(yaw: 0.4, translation: SIMD3(1, -1.4, 2))
        let aligner = FieldAligner(layout: layout)
        var s = sightings(for: truth, ids: [1, 2, 3, 4, 5, 6], noise: 0.005, seed: 9)
        s[2].position += SIMD3(0.6, 0, 0.4) // someone mounted tag 3 in the wrong place
        aligner.add(s)
        let r = try XCTUnwrap(aligner.solve())
        XCTAssertFalse(r.tags.first { $0.id == 3 }!.inlier)
        XCTAssertEqual(r.inlierCount, 5)
        XCTAssertEqual(simd_distance(r.transform.translation, truth.translation), 0, accuracy: 0.03)
        // The survey should report roughly where tag 3 really is.
        let measured = aligner.measuredLayout(from: r, name: "survey")
        let official = layout.tags[3]!.pose.translation
        XCTAssertGreaterThan(simd_distance(measured.tags[3]!.pose.translation, official), 0.5)
    }
}

final class CodecTests: XCTestCase {
    func testMsgPackRoundTrip() throws {
        let v: MsgPackValue = .array([.int(-1), .int(123_456_789_012), .int(2), .double(1.5),
                                      .string("hello"), .binary(Data([1, 2, 3])), .bool(true), .int(-20)])
        let back = try MsgPackReader.readAll(MsgPackWriter.encode(v))
        XCTAssertEqual(back, [v])
    }

    func testMultipleMessagesInOneFrame() throws {
        var d = MsgPackWriter.encode(.array([.int(1), .int(2), .int(1), .double(3)]))
        d.append(MsgPackWriter.encode(.array([.int(4), .int(5), .int(1), .double(6)])))
        XCTAssertEqual(try MsgPackReader.readAll(d).count, 2)
    }

    func testPose2dStruct() throws {
        let p = Pose2d(x: 1.25, y: -3.5, theta: 0.75)
        var data = PoseCodec.encodePose2d(p)
        data.append(PoseCodec.encodePose2d(Pose2d(x: 2, y: 3, theta: -1)))
        let poses = try XCTUnwrap(PoseCodec.decode(type: "struct:Pose2d[]", value: .binary(data)))
        XCTAssertEqual(poses.count, 2)
        XCTAssertEqual(poses[0].x, 1.25)
        XCTAssertEqual(poses[0].yaw, 0.75, accuracy: 1e-12)
        XCTAssertEqual(poses[1].yaw, -1, accuracy: 1e-12)
    }

    func testPose3dStruct() throws {
        var data = Data()
        let q = simd_quatd(angle: 0.5, axis: SIMD3(0, 0, 1))
        for v in [1.0, 2.0, 0.3, q.real, q.imag.x, q.imag.y, q.imag.z] {
            withUnsafeBytes(of: v.bitPattern.littleEndian) { data.append(contentsOf: $0) }
        }
        let poses = try XCTUnwrap(PoseCodec.decode(type: "struct:Pose3d", value: .binary(data)))
        XCTAssertEqual(poses[0].z, 0.3)
        XCTAssertEqual(poses[0].yaw, 0.5, accuracy: 1e-12)
    }

    func testLegacyDoubleArray() throws {
        let deg = try XCTUnwrap(PoseCodec.decode(type: "double[]", value: .array([.double(1), .double(2), .double(90)]),
                                                 doubleArrayDegrees: true))
        XCTAssertEqual(deg[0].yaw, .pi / 2, accuracy: 1e-9)
    }

    func testSettingsSurviveMissingKeys() throws {
        let json = #"{"teamNumber": 6328, "layers": {"grid": true}}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(GalaxiaSettings.self, from: json)
        XCTAssertEqual(s.teamNumber, 6328)
        XCTAssertEqual(s.serverHost, "10.63.28.2")
        XCTAssertTrue(s.layers.grid)
        XCTAssertTrue(s.layers.robot)
        XCTAssertEqual(s.actualTopic, GalaxiaSettings().actualTopic)
    }
}

final class RecordingTests: XCTestCase {
    func testReplayLookupAndCSV() throws {
        let rec = SessionRecorder()
        rec.begin(now: 100)
        rec.record(Channel.target, [Pose2d(x: 1, y: 1, theta: 0).pose3d], now: 100.0)
        rec.record(Channel.actual, [Pose2d(x: 0, y: 1, theta: 0).pose3d], now: 100.5)
        rec.record(Channel.actual, [Pose2d(x: 0.5, y: 1, theta: 0).pose3d], now: 101.0)
        let r = rec.finish(now: 101.2, name: "test", layoutID: FieldLayout.defaultID)
        let loaded = try SessionRecording.load(try r.jsonData())
        let index = ReplayIndex(loaded)
        XCTAssertNil(index.poses(Channel.actual, at: 0.2))
        XCTAssertEqual(index.poses(Channel.actual, at: 0.7)?.first?.x, 0)
        XCTAssertEqual(index.poses(Channel.actual, at: 5)?.first?.x, 0.5)
        let csv = loaded.csv()
        XCTAssertTrue(csv.contains("1.0000,1.0000,0.0000,1.0000"))
        XCTAssertEqual(csv.split(separator: "\n").count, 3)
    }

    func testErrorTracker() {
        let t = ErrorTracker(window: 1)
        t.add(actual: Pose2d(x: 0, y: 0, theta: 0), target: Pose2d(x: 3, y: 4, theta: 0.2), time: 0)
        XCTAssertEqual(t.latest!.distance, 5, accuracy: 1e-12)
        t.add(actual: Pose2d(x: 0, y: 0, theta: 0), target: Pose2d(x: 0, y: 0, theta: 0), time: 2)
        XCTAssertEqual(t.samples.count, 1, "old samples leave the window")
        let rel = PoseError(actual: Pose2d(x: 0, y: 0, theta: .pi / 2), target: Pose2d(x: 0, y: 1, theta: .pi / 2))
            .robotRelative(actualHeading: .pi / 2)
        XCTAssertEqual(rel.forward, 1, accuracy: 1e-9)
        XCTAssertEqual(rel.left, 0, accuracy: 1e-9)
    }
}

struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func gauss() -> Double {
        let u = max(uniform(), 1e-12), v = uniform()
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}
