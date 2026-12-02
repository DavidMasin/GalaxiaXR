import GalaxiaCore
import RealityKit
import UIKit
import simd

enum Palette {
    static let blueAlliance = UIColor(red: 0.18, green: 0.45, blue: 1.0, alpha: 1)
    static let redAlliance = UIColor(red: 1.0, green: 0.22, blue: 0.25, alpha: 1)
    static let neutral = UIColor(white: 0.55, alpha: 1)
    static let ghost = UIColor(red: 0.3, green: 0.95, blue: 1.0, alpha: 1)
    static let ok = UIColor(red: 0.25, green: 0.9, blue: 0.45, alpha: 1)
    static let warning = UIColor(red: 1.0, green: 0.8, blue: 0.2, alpha: 1)
    static let alert = UIColor(red: 1.0, green: 0.3, blue: 0.25, alpha: 1)
    static let path = UIColor(red: 0.65, green: 0.5, blue: 1.0, alpha: 1)
    static let field = UIColor(white: 1, alpha: 1)
}

enum Materials {
    static func solid(_ c: UIColor) -> SimpleMaterial {
        SimpleMaterial(color: c, roughness: 0.55, isMetallic: false)
    }

    static func unlit(_ c: UIColor, opacity: Float = 1) -> UnlitMaterial {
        var m = UnlitMaterial(color: c)
        if opacity < 1 { m.blending = .transparent(opacity: .init(scale: opacity)) }
        return m
    }
}

extension Pose3d {
    var position: SIMD3<Float> { SIMD3(Float(x), Float(y), Float(z)) }
    var orientation: simd_quatf {
        let q = rotation
        return simd_quatf(ix: Float(q.imag.x), iy: Float(q.imag.y), iz: Float(q.imag.z), r: Float(q.real))
    }
}

/// A reusable set of thin boxes drawn between points (paths, trails, lines).
final class Polyline {
    let root = Entity()
    private var segments: [ModelEntity] = []
    private let mesh: MeshResource
    private let maxSegments: Int
    private(set) var material: any RealityKit.Material

    init(thickness: Float, material: any RealityKit.Material, maxSegments: Int = 400) {
        mesh = .generateBox(size: SIMD3(1, thickness, thickness))
        self.material = material
        self.maxSegments = maxSegments
    }

    func setMaterial(_ m: any RealityKit.Material) {
        material = m
        for s in segments { s.model?.materials = [m] }
    }

    func set(points input: [SIMD3<Float>]) {
        var points = input
        if points.count - 1 > maxSegments {
            let step = Double(points.count - 1) / Double(maxSegments)
            points = (0...maxSegments).map { input[min(Int((Double($0) * step).rounded()), input.count - 1)] }
        }
        let n = max(points.count - 1, 0)
        while segments.count < n {
            let e = ModelEntity(mesh: mesh, materials: [material])
            root.addChild(e)
            segments.append(e)
        }
        for (i, e) in segments.enumerated() {
            if i < n { Self.place(e, from: points[i], to: points[i + 1]) } else { e.isEnabled = false }
        }
    }

    static func place(_ e: Entity, from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let d = b - a
        let len = simd_length(d)
        guard len > 1e-4 else {
            e.isEnabled = false
            return
        }
        e.isEnabled = true
        e.position = (a + b) / 2
        e.orientation = simd_quatf(from: SIMD3(1, 0, 0), to: d / len)
        e.scale = SIMD3(len, 1, 1)
    }
}

/// A simple robot: bumpers, a frame plate, a see-through body and a heading arrow.
/// Built in the robot frame (x forward, y left, z up), meters.
final class RobotEntity {
    let root = Entity()
    private var bumpers: [ModelEntity] = []
    private var others: [ModelEntity] = []
    let ghost: Bool
    private(set) var bumperColor: UIColor

    init(length: Float, width: Float, height: Float, bumperColor: UIColor, ghost: Bool) {
        self.ghost = ghost
        self.bumperColor = bumperColor
        build(length: length, width: width, height: height)
    }

    func rebuild(length: Float, width: Float, height: Float) {
        for c in Array(root.children) { c.removeFromParent() }
        bumpers = []
        others = []
        build(length: length, width: width, height: height)
    }

    private func bumperMaterial() -> any RealityKit.Material {
        ghost ? Materials.unlit(Palette.ghost, opacity: 0.55) : Materials.solid(bumperColor)
    }

    func setBumperColor(_ c: UIColor) {
        guard !ghost, c != bumperColor else { return }
        bumperColor = c
        for b in bumpers { b.model?.materials = [bumperMaterial()] }
    }

    private func build(length L: Float, width W: Float, height H: Float) {
        let t: Float = 0.08, bh: Float = 0.12, bz: Float = 0.02 + bh / 2
        func box(_ size: SIMD3<Float>, _ pos: SIMD3<Float>, _ m: any RealityKit.Material) -> ModelEntity {
            let e = ModelEntity(mesh: .generateBox(size: size, cornerRadius: min(size.x, size.y, size.z) * 0.2), materials: [m])
            e.position = pos
            root.addChild(e)
            return e
        }
        let bm = bumperMaterial()
        bumpers = [
            box(SIMD3(t, W, bh), SIMD3(L / 2 - t / 2, 0, bz), bm),
            box(SIMD3(t, W, bh), SIMD3(-L / 2 + t / 2, 0, bz), bm),
            box(SIMD3(L - 2 * t, t, bh), SIMD3(0, W / 2 - t / 2, bz), bm),
            box(SIMD3(L - 2 * t, t, bh), SIMD3(0, -W / 2 + t / 2, bz), bm),
        ]
        let plate: any RealityKit.Material = ghost ? Materials.unlit(Palette.ghost, opacity: 0.18) : Materials.solid(UIColor(white: 0.22, alpha: 1))
        others.append(box(SIMD3(L - 2 * t, W - 2 * t, 0.02), SIMD3(0, 0, 0.13), plate))
        let bodyH = max(H - 0.15, 0.05)
        let body: any RealityKit.Material = ghost ? Materials.unlit(Palette.ghost, opacity: 0.12) : Materials.unlit(UIColor(white: 0.85, alpha: 1), opacity: 0.18)
        others.append(box(SIMD3(L - 0.22, W - 0.22, bodyH), SIMD3(0, 0, 0.15 + bodyH / 2), body))
        // Heading arrow on top of the plate.
        let arrow: any RealityKit.Material = ghost ? Materials.unlit(Palette.ghost, opacity: 0.9) : Materials.unlit(.white)
        others.append(box(SIMD3(L * 0.4, 0.05, 0.02), SIMD3(L * 0.1, 0, 0.16), arrow))
        let head = box(SIMD3(0.12, 0.12, 0.02), SIMD3(L * 0.3, 0, 0.16), arrow)
        head.orientation = simd_quatf(angle: .pi / 4, axis: SIMD3(0, 0, 1))
        others.append(head)
    }

    func setPose(_ p: Pose3d) {
        root.position = p.position
        root.orientation = p.orientation
    }
}

/// Small markers for extra pose topics (vision estimates, game pieces, other robots...).
final class PoseMarkers {
    let root = Entity()
    private var markers: [Entity] = []
    private let material: any RealityKit.Material
    private let mesh = MeshResource.generateBox(size: SIMD3(0.16, 0.16, 0.03), cornerRadius: 0.03)
    private let tick = MeshResource.generateBox(size: SIMD3(0.14, 0.03, 0.03))

    init(color: UIColor) {
        material = Materials.unlit(color, opacity: 0.85)
    }

    func set(_ poses: [Pose3d]) {
        while markers.count < min(poses.count, 64) {
            let m = Entity()
            m.addChild(ModelEntity(mesh: mesh, materials: [material]))
            let t = ModelEntity(mesh: tick, materials: [material])
            t.position = SIMD3(0.12, 0, 0)
            m.addChild(t)
            root.addChild(m)
            markers.append(m)
        }
        for (i, m) in markers.enumerated() {
            if i < poses.count {
                m.isEnabled = true
                var p = poses[i].position
                p.z = max(p.z, 0.03)
                m.position = p
                m.orientation = poses[i].orientation
            } else {
                m.isEnabled = false
            }
        }
    }
}
