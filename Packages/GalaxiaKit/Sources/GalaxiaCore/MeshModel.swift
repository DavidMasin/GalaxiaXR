import Foundation
import simd

/// Renderer-agnostic 3D model data: triangle meshes grouped by material, plus embedded images.
/// Built from glTF files or procedurally, and turned into RealityKit entities by the app.
public struct ModelData: Sendable {
    public var parts: [MeshPart]
    /// Encoded images (PNG/JPEG) referenced by `PartMaterial.textureIndex`.
    public var images: [Data]

    public init(parts: [MeshPart] = [], images: [Data] = []) {
        self.parts = parts
        self.images = images
    }

    public var triangleCount: Int { parts.reduce(0) { $0 + $1.indices.count / 3 } }

    public var bounds: (min: SIMD3<Float>, max: SIMD3<Float>)? {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
        var any = false
        for p in parts { for v in p.positions { lo = simd_min(lo, v); hi = simd_max(hi, v); any = true } }
        return any ? (lo, hi) : nil
    }

    /// Applies a transform to every vertex (and normal).
    public func transformed(by m: simd_float4x4) -> ModelData {
        var out = self
        out.parts = parts.map { $0.transformed(by: m) }
        return out
    }
}

public struct PartMaterial: Hashable, Sendable {
    public enum Role: String, Sendable { case normal, bumper, accent }

    public var baseColor: SIMD4<Float>
    public var metallic: Float
    public var roughness: Float
    public var textureIndex: Int?
    public var doubleSided: Bool
    public var blend: Bool
    public var role: Role

    public init(baseColor: SIMD4<Float>, metallic: Float = 0, roughness: Float = 0.6, textureIndex: Int? = nil,
                doubleSided: Bool = false, blend: Bool = false, role: Role = .normal) {
        self.baseColor = baseColor
        self.metallic = metallic
        self.roughness = roughness
        self.textureIndex = textureIndex
        self.doubleSided = doubleSided
        self.blend = blend
        self.role = role
    }

    public static func color(_ r: Float, _ g: Float, _ b: Float, metallic: Float = 0, roughness: Float = 0.6,
                             role: Role = .normal) -> PartMaterial {
        PartMaterial(baseColor: SIMD4(r, g, b, 1), metallic: metallic, roughness: roughness, role: role)
    }
}

public struct MeshPart: Sendable {
    public var positions: [SIMD3<Float>]
    public var normals: [SIMD3<Float>]
    public var uvs: [SIMD2<Float>]?
    public var indices: [UInt32]
    public var material: PartMaterial

    public init(positions: [SIMD3<Float>], normals: [SIMD3<Float>], uvs: [SIMD2<Float>]? = nil,
                indices: [UInt32], material: PartMaterial) {
        self.positions = positions
        self.normals = normals
        self.uvs = uvs
        self.indices = indices
        self.material = material
    }

    public func transformed(by m: simd_float4x4) -> MeshPart {
        let r = simd_float3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                              SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                              SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z))
        let nm = r.inverse.transpose
        var out = self
        out.positions = positions.map { v in
            let p = m * SIMD4(v, 1)
            return SIMD3(p.x, p.y, p.z)
        }
        out.normals = normals.map { simd_normalize(nm * $0) }
        if r.determinant < 0 { out.indices = Self.flipWinding(indices) }
        return out
    }

    static func flipWinding(_ idx: [UInt32]) -> [UInt32] {
        var out = idx
        var i = 0
        while i + 2 < out.count {
            out.swapAt(i + 1, i + 2)
            i += 3
        }
        return out
    }

    /// Smooth vertex normals from triangle faces (for meshes that ship without normals).
    public static func computeNormals(positions: [SIMD3<Float>], indices: [UInt32]) -> [SIMD3<Float>] {
        var n = [SIMD3<Float>](repeating: .zero, count: positions.count)
        var i = 0
        while i + 2 < indices.count {
            let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
            if a < positions.count, b < positions.count, c < positions.count {
                let f = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
                n[a] += f
                n[b] += f
                n[c] += f
            }
            i += 3
        }
        return n.map { simd_length($0) > 1e-12 ? simd_normalize($0) : SIMD3(0, 0, 1) }
    }
}

/// Collects geometry and merges everything that shares a material into one part.
public struct MeshBuilder {
    private var order: [PartMaterial] = []
    private var parts: [PartMaterial: MeshPart] = [:]

    public init() {}

    public mutating func add(_ part: MeshPart) {
        guard !part.indices.isEmpty else { return }
        if var existing = parts[part.material] {
            let offset = UInt32(existing.positions.count)
            let hadUV = existing.uvs != nil, hasUV = part.uvs != nil
            existing.positions += part.positions
            existing.normals += part.normals
            if hadUV || hasUV {
                var uv = existing.uvs ?? Array(repeating: .zero, count: existing.positions.count - part.positions.count)
                uv += part.uvs ?? Array(repeating: .zero, count: part.positions.count)
                existing.uvs = uv
            }
            existing.indices += part.indices.map { $0 + offset }
            parts[part.material] = existing
        } else {
            order.append(part.material)
            parts[part.material] = part
        }
    }

    public mutating func box(size s: SIMD3<Float>, at c: SIMD3<Float>, rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3(0, 0, 1)),
                             material: PartMaterial) {
        add(Shapes.box(size: s, center: c, rotation: rotation, material: material))
    }

    public mutating func cylinder(radius: Float, length: Float, at c: SIMD3<Float>, axis: SIMD3<Float>, segments: Int = 24,
                                  material: PartMaterial) {
        add(Shapes.cylinder(radius: radius, length: length, center: c, axis: axis, segments: segments, material: material))
    }

    public func build(images: [Data] = []) -> ModelData {
        ModelData(parts: order.compactMap { parts[$0] }, images: images)
    }
}

public enum Shapes {
    public static func box(size s: SIMD3<Float>, center c: SIMD3<Float>, rotation q: simd_quatf, material: PartMaterial) -> MeshPart {
        let h = s / 2
        // (normal, u axis, v axis) for each face
        let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)),
            (SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0)),
            (SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 0)),
            (SIMD3(0, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)),
            (SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 1, 0)),
            (SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0)),
        ]
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = []
        for (n, u, v) in faces {
            let base = UInt32(pos.count)
            for (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                let p = n * h + u * h * a + v * h * b
                pos.append(c + q.act(p))
                nrm.append(q.act(n))
            }
            idx += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        return MeshPart(positions: pos, normals: nrm, indices: idx, material: material)
    }

    public static func cylinder(radius r: Float, length l: Float, center c: SIMD3<Float>, axis: SIMD3<Float>,
                                segments n: Int, material: PartMaterial) -> MeshPart {
        let a = simd_normalize(axis)
        let q = simd_quatf(from: SIMD3(0, 0, 1), to: a)
        var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], idx: [UInt32] = []
        // Side
        for i in 0...n {
            let t = Float(i) / Float(n) * 2 * .pi
            let d = SIMD3(cos(t), sin(t), 0)
            for z in [-l / 2, l / 2] {
                pos.append(c + q.act(d * r + SIMD3(0, 0, z)))
                nrm.append(q.act(d))
            }
        }
        for i in 0..<n {
            let b = UInt32(i * 2)
            idx += [b, b + 2, b + 1, b + 1, b + 2, b + 3]
        }
        // Caps
        for (z, s) in [(-l / 2, Float(-1)), (l / 2, Float(1))] {
            let center = UInt32(pos.count)
            pos.append(c + q.act(SIMD3(0, 0, z)))
            nrm.append(q.act(SIMD3(0, 0, s)))
            for i in 0...n {
                let t = Float(i) / Float(n) * 2 * .pi
                pos.append(c + q.act(SIMD3(cos(t) * r, sin(t) * r, z)))
                nrm.append(q.act(SIMD3(0, 0, s)))
            }
            for i in 0..<n {
                let p0 = center + 1 + UInt32(i), p1 = p0 + 1
                idx += s > 0 ? [center, p0, p1] : [center, p1, p0]
            }
        }
        return MeshPart(positions: pos, normals: nrm, indices: idx, material: material)
    }
}
