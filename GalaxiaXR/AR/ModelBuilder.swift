import GalaxiaCore
import RealityKit
import UIKit

/// Turns renderer-agnostic `ModelData` into RealityKit entities.
enum ModelBuilder {
    struct Built {
        var root: Entity
        var bumpers: [ModelEntity]
    }

    enum Style {
        case solid(bumperColor: UIColor)
        case ghost(UIColor)
    }

    static func build(_ model: ModelData, style: Style) -> Built {
        let root = Entity()
        var bumpers: [ModelEntity] = []
        var textures: [Int: TextureResource] = [:]

        for (i, part) in model.parts.enumerated() {
            var d = MeshDescriptor(name: "part\(i)")
            d.positions = MeshBuffers.Positions(part.positions)
            d.normals = MeshBuffers.Normals(part.normals)
            if let uv = part.uvs {
                // glTF puts v = 0 at the top of the image; RealityKit at the bottom.
                d.textureCoordinates = MeshBuffers.TextureCoordinates(uv.map { SIMD2($0.x, 1 - $0.y) })
            }
            d.primitives = .triangles(part.indices)
            guard let mesh = try? MeshResource.generate(from: [d]) else { continue }

            let material: any RealityKit.Material
            switch style {
            case .ghost(let color):
                let opacity: Float = part.material.role == .accent ? 0.7 : (part.material.role == .bumper ? 0.45 : 0.22)
                material = Materials.unlit(color, opacity: opacity)
            case .solid(let bumperColor):
                if part.material.role == .bumper {
                    material = Materials.solid(bumperColor)
                } else if part.material.role == .accent {
                    material = Materials.unlit(Palette.ghost)
                } else {
                    material = pbr(part.material, texture: texture(part.material.textureIndex, model, &textures))
                }
            }
            let e = ModelEntity(mesh: mesh, materials: [material])
            root.addChild(e)
            if part.material.role == .bumper { bumpers.append(e) }
        }
        return Built(root: root, bumpers: bumpers)
    }

    private static func texture(_ index: Int?, _ model: ModelData, _ cache: inout [Int: TextureResource]) -> TextureResource? {
        guard let index, index < model.images.count else { return nil }
        if let t = cache[index] { return t }
        guard let cg = UIImage(data: model.images[index])?.cgImage,
              let t = try? TextureResource.generate(from: cg, options: .init(semantic: .color)) else { return nil }
        cache[index] = t
        return t
    }

    private static func pbr(_ m: PartMaterial, texture: TextureResource?) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        let c = m.baseColor
        let tint = UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        if let texture {
            mat.baseColor = .init(tint: tint, texture: .init(texture))
        } else {
            mat.baseColor = .init(tint: tint)
        }
        // CAD exports often default to fully metallic, which looks black without reflections.
        mat.metallic = .init(floatLiteral: min(m.metallic, 0.6))
        mat.roughness = .init(floatLiteral: max(m.roughness, 0.25))
        if m.blend || c.w < 0.99 {
            mat.blending = .transparent(opacity: .init(floatLiteral: c.w))
        }
        if m.doubleSided { mat.faceCulling = .none }
        return mat
    }
}
