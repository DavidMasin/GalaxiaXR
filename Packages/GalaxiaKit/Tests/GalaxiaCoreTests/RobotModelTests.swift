import XCTest
import simd
@testable import GalaxiaCore

final class RobotModelTests: XCTestCase {
    func testProceduralRobotHasBumpersAndSensibleSize() throws {
        let m = ProceduralRobot.make(length: 0.9, width: 0.8, height: 0.6)
        XCTAssertTrue(m.parts.contains { $0.material.role == .bumper })
        let b = try XCTUnwrap(m.bounds)
        XCTAssertEqual(b.max.x - b.min.x, 0.9, accuracy: 0.02)
        XCTAssertEqual(b.max.y - b.min.y, 0.8, accuracy: 0.02)
        XCTAssertGreaterThanOrEqual(b.min.z, -1e-5, "wheels sit on the floor")
        XCTAssertEqual(b.max.z, 0.655, accuracy: 0.05)
        for p in m.parts {
            XCTAssertEqual(p.positions.count, p.normals.count)
            XCTAssertTrue(p.indices.allSatisfy { Int($0) < p.positions.count })
        }
    }

    func testBoxFacesPointOutward() {
        let box = Shapes.box(size: SIMD3(1, 2, 3), center: .zero, rotation: simd_quatf(angle: 0, axis: SIMD3(0, 0, 1)),
                             material: .color(1, 1, 1))
        var i = 0
        while i < box.indices.count {
            let a = box.positions[Int(box.indices[i])], b = box.positions[Int(box.indices[i + 1])], c = box.positions[Int(box.indices[i + 2])]
            let n = simd_cross(b - a, c - a)
            let center = (a + b + c) / 3
            XCTAssertGreaterThan(simd_dot(n, center), 0, "triangle \(i / 3) faces inward")
            i += 3
        }
    }

    func testGLBRoundTrip() throws {
        let m = ProceduralRobot.make(length: 0.8, width: 0.8, height: 0.5)
        let loaded = try GLBLoader.load(data: GLBLoader.write(m))
        XCTAssertEqual(loaded.triangleCount, m.triangleCount)
        XCTAssertEqual(loaded.parts.count, m.parts.count)
        let a = try XCTUnwrap(m.bounds), b = try XCTUnwrap(loaded.bounds)
        XCTAssertEqual(simd_distance(a.min, b.min), 0, accuracy: 1e-5)
        XCTAssertEqual(simd_distance(a.max, b.max), 0, accuracy: 1e-5)
    }

    func testRejectsNonGLB() {
        XCTAssertThrowsError(try GLBLoader.load(data: Data("hello world, not a model".utf8)))
    }

    func testRotationSequenceIsExtrinsic() {
        // x 90 then z 90, both about the fixed robot axes (AdvantageScope's convention).
        let q = RobotModelConfig.quaternion([.init(axis: "x", degrees: 90), .init(axis: "z", degrees: 90)])
        // glTF +y (up) -> after x90 -> +z -> after z90 stays +z
        XCTAssertEqual(simd_distance(q.act(SIMD3(0, 1, 0)), SIMD3(0, 0, 1)), 0, accuracy: 1e-9)
        // glTF +x -> after x90 stays +x -> after z90 -> +y
        XCTAssertEqual(simd_distance(q.act(SIMD3(1, 0, 0)), SIMD3(0, 1, 0)), 0, accuracy: 1e-9)
    }

    func testConfigDecodingAndSimplify() throws {
        let json = #"{"name":"Kitbot","rotations":[{"axis":"x","degrees":90}],"position":[0,0,0.05],"cameras":[],"components":[{"zeroedRotations":[],"zeroedPosition":[0.1,0,0.3]}]}"#
        var c = try JSONDecoder().decode(RobotModelConfig.self, from: Data(json.utf8))
        XCTAssertEqual(c.components.count, 1)
        XCTAssertEqual(c.baseTransform.translation.z, 0.05, accuracy: 1e-12)
        c.rotate(axis: "x", degrees: -90)
        XCTAssertTrue(c.rotations.isEmpty)
        c.rotate(axis: "z", degrees: 90)
        c.rotate(axis: "z", degrees: 90)
        XCTAssertEqual(c.rotations, [.init(axis: "z", degrees: 180)])
    }

    func testMirroredTransformKeepsFacesOutward() {
        let box = Shapes.box(size: SIMD3(1, 1, 1), center: .zero, rotation: simd_quatf(angle: 0, axis: SIMD3(0, 0, 1)),
                             material: .color(1, 1, 1))
        let mirrored = box.transformed(by: simd_float4x4(diagonal: SIMD4(-1, 1, 1, 1)))
        let a = mirrored.positions[Int(mirrored.indices[0])], b = mirrored.positions[Int(mirrored.indices[1])],
            c = mirrored.positions[Int(mirrored.indices[2])]
        XCTAssertGreaterThan(simd_dot(simd_cross(b - a, c - a), (a + b + c) / 3), 0)
    }
}
