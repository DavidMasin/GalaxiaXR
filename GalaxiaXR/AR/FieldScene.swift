import ARKit
import GalaxiaCore
import RealityKit
import UIKit
import simd

/// Everything drawn in AR. Children of `fieldRoot` use WPILib field coordinates (meters, z up);
/// `fieldRoot` carries the field-to-AR transform from the alignment.
final class FieldScene {
    let anchor = AnchorEntity(world: matrix_identity_float4x4)
    let fieldRoot = Entity()

    private let outlineRoot = Entity()
    private let gridRoot = Entity()
    private let tagsRoot = Entity()
    private var tagEntities: [Int: ModelEntity] = [:]
    private var tagStatus: [Int: TagStatus] = [:]
    private var robot: RobotEntity
    private var ghost: RobotEntity
    private let errorLine = Polyline(thickness: 0.025, material: Materials.unlit(Palette.ok))
    private var errorLevel: ErrorLevel = .ok
    private let pathLine = Polyline(thickness: 0.03, material: Materials.unlit(Palette.path, opacity: 0.85), maxSegments: 300)
    private let trailLine: Polyline
    private let measureLine = Polyline(thickness: 0.02, material: Materials.unlit(.white))
    private let measureDots = Entity()
    private var extras: [String: PoseMarkers] = [:]
    private let extrasRoot = Entity()

    private var displayed: FieldTransform?
    private var layoutKey = ""
    private var robotSize = SIMD3<Float>(repeating: 0)
    private var pathVersion = -1
    private var trailVersion = -1
    private var trailColorRed: Bool?

    enum TagStatus: Equatable { case unseen, inView, inlier, outlier, ignored }

    init() {
        robot = RobotEntity(length: 0.84, width: 0.84, height: 0.5, bumperColor: Palette.blueAlliance, ghost: false)
        ghost = RobotEntity(length: 0.84, width: 0.84, height: 0.5, bumperColor: Palette.ghost, ghost: true)
        trailLine = Polyline(thickness: 0.035, material: Materials.unlit(Palette.blueAlliance, opacity: 0.6), maxSegments: 400)
        anchor.addChild(fieldRoot)
        for e in [outlineRoot, gridRoot, tagsRoot, pathLine.root, trailLine.root, extrasRoot, ghost.root, robot.root,
                  errorLine.root, measureLine.root, measureDots] {
            fieldRoot.addChild(e)
        }
        fieldRoot.isEnabled = false
    }

    // MARK: Static field content

    private func rebuildField(_ layout: FieldLayout) {
        for root in [outlineRoot, gridRoot, tagsRoot] {
            for c in Array(root.children) { c.removeFromParent() }
        }
        tagEntities = [:]
        tagStatus = [:]
        let L = Float(layout.length), W = Float(layout.width), z: Float = 0.006

        func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ color: UIColor, _ t: Float, _ opacity: Float, into root: Entity) {
            let p = Polyline(thickness: t, material: Materials.unlit(color, opacity: opacity), maxSegments: 1)
            p.set(points: [SIMD3(a, z), SIMD3(b, z)])
            root.addChild(p.root)
        }
        // Perimeter, with the alliance walls in their colors, and the center line.
        line(SIMD2(0, 0), SIMD2(L, 0), Palette.field, 0.05, 0.8, into: outlineRoot)
        line(SIMD2(0, W), SIMD2(L, W), Palette.field, 0.05, 0.8, into: outlineRoot)
        line(SIMD2(0, 0), SIMD2(0, W), Palette.blueAlliance, 0.07, 0.9, into: outlineRoot)
        line(SIMD2(L, 0), SIMD2(L, W), Palette.redAlliance, 0.07, 0.9, into: outlineRoot)
        line(SIMD2(L / 2, 0), SIMD2(L / 2, W), Palette.field, 0.03, 0.5, into: outlineRoot)
        // Origin marker: short x (red) and y (green) axes at the blue corner.
        line(SIMD2(0, 0), SIMD2(0.6, 0), .systemRed, 0.04, 1, into: outlineRoot)
        line(SIMD2(0, 0), SIMD2(0, 0.6), .systemGreen, 0.04, 1, into: outlineRoot)

        // 1 m grid.
        var x: Float = 1
        while x < L { line(SIMD2(x, 0), SIMD2(x, W), Palette.field, 0.01, 0.25, into: gridRoot); x += 1 }
        var y: Float = 1
        while y < W { line(SIMD2(0, y), SIMD2(L, y), Palette.field, 0.01, 0.25, into: gridRoot); y += 1 }

        // Tags: a thin slab where each tag should be, plus a short stick out of its face.
        let slab = MeshResource.generateBox(size: SIMD3(0.012, 0.1651, 0.1651))
        let stick = MeshResource.generateBox(size: SIMD3(0.12, 0.012, 0.012))
        for tag in layout.sortedTags {
            let e = ModelEntity(mesh: slab, materials: [Self.tagMaterial(.unseen)])
            let s = ModelEntity(mesh: stick, materials: [Materials.unlit(.white, opacity: 0.7)])
            s.position = SIMD3(0.06, 0, 0)
            e.addChild(s)
            e.position = tag.pose.position
            e.orientation = tag.pose.orientation
            tagsRoot.addChild(e)
            tagEntities[tag.id] = e
            tagStatus[tag.id] = .unseen
        }
    }

    private static func tagMaterial(_ s: TagStatus) -> any RealityKit.Material {
        switch s {
        case .unseen: return Materials.unlit(UIColor(white: 0.7, alpha: 1), opacity: 0.45)
        case .inView: return Materials.unlit(.systemTeal, opacity: 0.9)
        case .inlier: return Materials.unlit(Palette.ok, opacity: 0.9)
        case .outlier: return Materials.unlit(.systemOrange, opacity: 0.95)
        case .ignored: return Materials.unlit(UIColor(white: 0.3, alpha: 1), opacity: 0.6)
        }
    }

    // MARK: Per-frame update

    func update(model: AppModel, arView: ARView, dt: Double) {
        let layout = model.layout
        let key = "\(layout.name)-\(layout.tags.count)-\(layout.length)"
        if key != layoutKey {
            layoutKey = key
            rebuildField(layout)
        }

        // Ease the field toward the latest alignment so refinements don't jump.
        guard let target = model.fieldTransform else {
            fieldRoot.isEnabled = false
            displayed = nil
            model.updateRobotLabel(nil)
            return
        }
        if let d = displayed, simd_distance(d.translation, target.translation) < 1, abs(Angle.wrap(d.yaw - target.yaw)) < 0.5 {
            displayed = d.blended(toward: target, k: 1 - exp(-dt * 6))
        } else {
            displayed = target
        }
        let ft = displayed!
        fieldRoot.isEnabled = true
        fieldRoot.transform = Transform(matrix: ft.matrix.floatMatrix)

        let s = model.settings
        let layers = s.layers
        outlineRoot.isEnabled = layers.fieldOutline
        gridRoot.isEnabled = layers.grid
        tagsRoot.isEnabled = layers.tags

        // Tag colors.
        if layers.tags {
            let fit = Dictionary(uniqueKeysWithValues: (model.alignment?.tags ?? []).map { ($0.id, $0.inlier) })
            let ignored = Set(s.ignoredTagIDs)
            for (id, e) in tagEntities {
                let st: TagStatus
                if ignored.contains(id) { st = .ignored }
                else if model.tagsInView.contains(id) { st = fit[id] == false ? .outlier : .inView }
                else if let inl = fit[id] { st = inl ? .inlier : .outlier }
                else { st = .unseen }
                if tagStatus[id] != st {
                    tagStatus[id] = st
                    e.model?.materials = [Self.tagMaterial(st)]
                }
            }
        }

        // Robot size and alliance color.
        let size = SIMD3(Float(s.robotLength), Float(s.robotWidth), Float(s.robotHeight))
        if size != robotSize {
            robotSize = size
            robot.rebuild(length: size.x, width: size.y, height: size.z)
            ghost.rebuild(length: size.x, width: size.y, height: size.z)
        }
        let red = model.isRedAlliance ?? false
        robot.setBumperColor(model.isRedAlliance == nil ? Palette.neutral : (red ? Palette.redAlliance : Palette.blueAlliance))

        let live = model.live
        if let a = live.actual, layers.robot {
            robot.root.isEnabled = true
            robot.setPose(a)
        } else {
            robot.root.isEnabled = false
        }
        if let t = live.target, layers.ghost {
            ghost.root.isEnabled = true
            ghost.setPose(t)
        } else {
            ghost.root.isEnabled = false
        }

        // Error line between the robot and where it should be.
        if layers.errorLine, let a = live.actual, let t = live.target {
            errorLine.root.isEnabled = true
            if model.hud.level != errorLevel {
                errorLevel = model.hud.level
                let c = errorLevel == .ok ? Palette.ok : (errorLevel == .warning ? Palette.warning : Palette.alert)
                errorLine.setMaterial(Materials.unlit(c))
            }
            errorLine.set(points: [SIMD3(Float(a.x), Float(a.y), 0.22), SIMD3(Float(t.x), Float(t.y), 0.22)])
        } else {
            errorLine.root.isEnabled = false
        }

        // Planned path.
        pathLine.root.isEnabled = layers.plannedPath
        if live.pathVersion != pathVersion {
            pathVersion = live.pathVersion
            pathLine.set(points: live.path.map { SIMD3(Float($0.x), Float($0.y), 0.03) })
        }

        // Where the robot actually drove.
        trailLine.root.isEnabled = layers.trail
        if trailColorRed != red {
            trailColorRed = red
            trailLine.setMaterial(Materials.unlit(red ? Palette.redAlliance : Palette.blueAlliance, opacity: 0.6))
        }
        if live.trailVersion != trailVersion {
            trailVersion = live.trailVersion
            trailLine.set(points: live.trail.map { SIMD3(Float($0.p.x), Float($0.p.y), 0.02) })
        }

        // Extra topics.
        extrasRoot.isEnabled = layers.extras
        let colors = Dictionary(uniqueKeysWithValues: s.extraTopics.map { ($0.topic, $0.color) })
        for (topic, poses) in live.extras {
            let markers: PoseMarkers
            if let m = extras[topic] { markers = m } else {
                markers = PoseMarkers(color: UIColor(hex: colors[topic] ?? "#FFB020") ?? .systemOrange)
                extras[topic] = markers
                extrasRoot.addChild(markers.root)
            }
            markers.set(poses)
        }
        for (topic, m) in extras where live.extras[topic] == nil { m.set([]) }

        // Measurement / tap marker.
        let pts = model.measurePoints.map { SIMD3(Float($0.x), Float($0.y), 0.02) }
        measureLine.set(points: pts.count == 2 ? pts : [])
        while measureDots.children.count < pts.count {
            measureDots.addChild(ModelEntity(mesh: .generateSphere(radius: 0.05), materials: [Materials.unlit(.white)]))
        }
        for (i, c) in measureDots.children.enumerated() {
            c.isEnabled = i < pts.count
            if i < pts.count { c.position = pts[i] }
        }

        // Screen position for the floating error label above the robot.
        if let a = live.actual, let frame = arView.session.currentFrame {
            let p = ft.arPoint(fromField: SIMD3(a.x, a.y, s.robotHeight + 0.25))
            let cam = frame.camera.transform.doubleMatrix
            let forward = -SIMD3(cam.columns.2.x, cam.columns.2.y, cam.columns.2.z)
            if simd_dot(p - cam.translation, forward) > 0.1, let sp = arView.project(SIMD3<Float>(p)) {
                model.updateRobotLabel(sp)
            } else {
                model.updateRobotLabel(nil)
            }
        } else {
            model.updateRobotLabel(nil)
        }
    }
}
