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

/// The robot drawn on the field: the built-in model or an imported AdvantageScope-style model,
/// with articulated components. Lives in the robot frame (x forward, y left, z up).
final class RobotEntity {
    let root = Entity()
    let ghost: Bool
    private var built: ModelBuilder.Built?
    private var componentRoots: [Entity] = []
    private var asset: RobotModelAsset?
    private(set) var bumperColor: UIColor
    private var lastComponentCount = -1

    init(bumperColor: UIColor, ghost: Bool) {
        self.ghost = ghost
        self.bumperColor = bumperColor
    }

    private var style: ModelBuilder.Style {
        ghost ? .ghost(Palette.ghost) : .solid(bumperColor: bumperColor)
    }

    func setModel(_ asset: RobotModelAsset) {
        for c in Array(root.children) { c.removeFromParent() }
        self.asset = asset
        let b = ModelBuilder.build(asset.base, style: style)
        root.addChild(b.root)
        built = b
        componentRoots = asset.components.map { comp in
            let holder = Entity()
            holder.addChild(ModelBuilder.build(comp, style: style).root)
            root.addChild(holder)
            return holder
        }
        lastComponentCount = -1
        setComponents([])
    }

    func setBumperColor(_ c: UIColor) {
        guard !ghost, c != bumperColor else { return }
        bumperColor = c
        for b in built?.bumpers ?? [] { b.model?.materials = [Materials.solid(c)] }
    }

    func setPose(_ p: Pose3d) {
        root.position = p.position
        root.orientation = p.orientation
    }

    /// Robot-relative component poses. With none, components sit in their default spots.
    func setComponents(_ poses: [Pose3d]) {
        guard let asset else { return }
        if poses.isEmpty {
            guard lastComponentCount != 0 else { return }
            lastComponentCount = 0
            let m = asset.config.baseTransform.floatMatrix
            for c in componentRoots { c.transform = Transform(matrix: m) }
            return
        }
        lastComponentCount = poses.count
        for (i, c) in componentRoots.enumerated() {
            let zeroed = asset.config.zeroedTransform(component: i)
            let pose = i < poses.count ? poses[i].matrix : asset.config.baseTransform * zeroed.inverse
            c.transform = Transform(matrix: (pose * zeroed).floatMatrix)
        }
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
