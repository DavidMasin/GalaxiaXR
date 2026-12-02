import Foundation
import simd

/// The built-in robot: a swerve drive base with bumpers, an elevator and an intake, sized to the
/// robot dimensions in Settings. Robot frame: x forward, y left, z up, origin on the floor at the center.
public enum ProceduralRobot {
    public static func make(length L: Float, width W: Float, height H: Float) -> ModelData {
        var b = MeshBuilder()
        let bumperMat = PartMaterial.color(0.2, 0.4, 1, roughness: 0.85, role: .bumper)
        let aluminum = PartMaterial.color(0.72, 0.74, 0.78, metallic: 0.6, roughness: 0.35)
        let darkAl = PartMaterial.color(0.18, 0.19, 0.22, metallic: 0.4, roughness: 0.45)
        let rubber = PartMaterial.color(0.06, 0.06, 0.06, roughness: 0.9)
        let hub = PartMaterial.color(0.85, 0.55, 0.12, metallic: 0.3, roughness: 0.4)
        let poly = PartMaterial.color(0.92, 0.92, 0.95, roughness: 0.5)
        let accent = PartMaterial.color(0.2, 0.9, 0.95, roughness: 0.35, role: .accent)
        let green = PartMaterial.color(0.2, 0.75, 0.3, roughness: 0.7)
        let orange = PartMaterial.color(0.95, 0.45, 0.1, roughness: 0.5)

        // Bumpers (with rounded-looking corner blocks).
        let t: Float = 0.085, bh: Float = 0.125, bz: Float = 0.025 + bh / 2
        b.box(size: SIMD3(t, W - 2 * t, bh), at: SIMD3(L / 2 - t / 2, 0, bz), material: bumperMat)
        b.box(size: SIMD3(t, W - 2 * t, bh), at: SIMD3(-L / 2 + t / 2, 0, bz), material: bumperMat)
        b.box(size: SIMD3(L - 2 * t, t, bh), at: SIMD3(0, W / 2 - t / 2, bz), material: bumperMat)
        b.box(size: SIMD3(L - 2 * t, t, bh), at: SIMD3(0, -W / 2 + t / 2, bz), material: bumperMat)
        for sx in [Float(-1), 1] {
            for sy in [Float(-1), 1] {
                b.cylinder(radius: t / 2, length: bh, at: SIMD3(sx * (L / 2 - t / 2), sy * (W / 2 - t / 2), bz),
                           axis: SIMD3(0, 0, 1), segments: 16, material: bumperMat)
            }
        }

        // Frame perimeter tubes and belly pan.
        let fl = L - 2 * t, fw = W - 2 * t, tube: Float = 0.05, fz: Float = 0.07
        b.box(size: SIMD3(fl, fw, 0.006), at: SIMD3(0, 0, 0.045), material: darkAl)
        b.box(size: SIMD3(tube, fw, tube / 2), at: SIMD3(fl / 2 - tube / 2, 0, fz), material: aluminum)
        b.box(size: SIMD3(tube, fw, tube / 2), at: SIMD3(-fl / 2 + tube / 2, 0, fz), material: aluminum)
        b.box(size: SIMD3(fl, tube, tube / 2), at: SIMD3(0, fw / 2 - tube / 2, fz), material: aluminum)
        b.box(size: SIMD3(fl, tube, tube / 2), at: SIMD3(0, -fw / 2 + tube / 2, fz), material: aluminum)
        b.box(size: SIMD3(tube, fw, tube / 2), at: SIMD3(0, 0, fz), material: aluminum)

        // Swerve modules.
        let inset: Float = 0.11
        for sx in [Float(-1), 1] {
            for sy in [Float(-1), 1] {
                let c = SIMD3(sx * (fl / 2 - inset), sy * (fw / 2 - inset), 0)
                b.box(size: SIMD3(0.13, 0.13, 0.03), at: c + SIMD3(0, 0, 0.11), material: darkAl)
                b.cylinder(radius: 0.05, length: 0.04, at: c + SIMD3(0, 0, 0.05), axis: SIMD3(0, 1, 0), material: rubber)
                b.cylinder(radius: 0.028, length: 0.042, at: c + SIMD3(0, 0, 0.05), axis: SIMD3(0, 1, 0), segments: 16, material: hub)
                b.cylinder(radius: 0.03, length: 0.07, at: c + SIMD3(0.025, 0.025, 0.16), axis: SIMD3(0, 0, 1), segments: 16, material: darkAl)
                b.cylinder(radius: 0.03, length: 0.07, at: c + SIMD3(-0.025, -0.025, 0.16), axis: SIMD3(0, 0, 1), segments: 16, material: darkAl)
            }
        }

        // Electronics: battery, controller, a few motor controllers.
        b.box(size: SIMD3(0.18, 0.08, 0.17), at: SIMD3(-fl / 2 + 0.16, 0, 0.135), material: rubber)
        b.box(size: SIMD3(0.14, 0.1, 0.035), at: SIMD3(-0.05, -fw / 4, 0.065), material: poly)
        for i in 0..<3 {
            b.box(size: SIMD3(0.06, 0.04, 0.025), at: SIMD3(0.05 + Float(i) * 0.08, fw / 4, 0.06), material: orange)
        }

        // Elevator: two uprights at the back, a cross bar and a carriage.
        let top = max(H, 0.35)
        let ex = -fl / 2 + 0.24, ey = fw / 2 - 0.16
        for sy in [Float(-1), 1] {
            b.box(size: SIMD3(0.05, 0.025, top - 0.08), at: SIMD3(ex, sy * ey, 0.08 + (top - 0.08) / 2), material: aluminum)
        }
        b.box(size: SIMD3(0.05, 2 * ey + 0.025, 0.025), at: SIMD3(ex, 0, top), material: aluminum)
        b.box(size: SIMD3(0.012, 2 * ey - 0.05, 0.16), at: SIMD3(ex + 0.04, 0, top * 0.55), material: poly)
        b.box(size: SIMD3(0.2, 2 * ey - 0.1, 0.012), at: SIMD3(ex + 0.13, 0, top * 0.55 - 0.07), material: darkAl)

        // Intake at the front with green rollers.
        let ix = fl / 2 - 0.06
        for sy in [Float(-1), 1] {
            b.box(size: SIMD3(0.18, 0.012, 0.12), at: SIMD3(ix - 0.03, sy * (fw / 2 - 0.07), 0.14), material: poly)
        }
        b.cylinder(radius: 0.03, length: fw - 0.16, at: SIMD3(ix + 0.02, 0, 0.17), axis: SIMD3(0, 1, 0), material: green)
        b.cylinder(radius: 0.03, length: fw - 0.16, at: SIMD3(ix - 0.08, 0, 0.12), axis: SIMD3(0, 1, 0), material: green)

        // Heading stripe on the front bumper and a status light.
        b.box(size: SIMD3(0.01, W * 0.35, 0.03), at: SIMD3(L / 2 + 0.004, 0, bz), material: accent)
        b.cylinder(radius: 0.025, length: 0.04, at: SIMD3(ex, 0, top + 0.03), axis: SIMD3(0, 0, 1), segments: 16, material: accent)

        return b.build()
    }
}
