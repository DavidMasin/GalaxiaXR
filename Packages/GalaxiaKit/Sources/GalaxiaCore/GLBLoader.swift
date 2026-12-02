import Foundation
import simd

/// Reads binary glTF 2.0 (`.glb`) files, the format AdvantageScope uses for robot models.
/// Supports triangle meshes, the node hierarchy, PBR base color / metallic / roughness, embedded
/// base color textures and vertex-less defaults. Compressed meshes (Draco, meshopt) are not supported.
public enum GLBLoader {
    public enum LoadError: LocalizedError, Equatable {
        case notGLB
        case badChunk
        case unsupported(String)
        case badAccessor(Int)

        public var errorDescription: String? {
            switch self {
            case .notGLB: return "Not a binary glTF (.glb) file."
            case .badChunk: return "The .glb file is damaged."
            case .unsupported(let ext): return "This model needs \(ext), which GalaxiaXR can't read yet. Export it again without compression."
            case .badAccessor(let i): return "The model has broken geometry data (accessor \(i))."
            }
        }
    }

    // MARK: glTF JSON

    struct Doc: Decodable {
        var scene: Int?
        var scenes: [Scene]?
        var nodes: [Node]?
        var meshes: [Mesh]?
        var accessors: [Accessor]?
        var bufferViews: [BufferView]?
        var materials: [Material]?
        var textures: [Texture]?
        var images: [Image]?
        var extensionsRequired: [String]?
    }

    struct Scene: Decodable { var nodes: [Int]? }

    struct Node: Decodable {
        var mesh: Int?
        var children: [Int]?
        var matrix: [Float]?
        var translation: [Float]?
        var rotation: [Float]?
        var scale: [Float]?
    }

    struct Mesh: Decodable { var primitives: [Primitive] }

    struct Primitive: Decodable {
        var attributes: [String: Int]
        var indices: Int?
        var material: Int?
        var mode: Int?
    }

    struct Accessor: Decodable {
        var bufferView: Int?
        var byteOffset: Int?
        var componentType: Int
        var normalized: Bool?
        var count: Int
        var type: String
    }

    struct BufferView: Decodable {
        var buffer: Int
        var byteOffset: Int?
        var byteLength: Int
        var byteStride: Int?
    }

    struct Material: Decodable {
        struct PBR: Decodable {
            var baseColorFactor: [Float]?
            var baseColorTexture: TextureRef?
            var metallicFactor: Float?
            var roughnessFactor: Float?
        }
        struct TextureRef: Decodable { var index: Int }
        var pbrMetallicRoughness: PBR?
        var alphaMode: String?
        var doubleSided: Bool?
    }

    struct Texture: Decodable { var source: Int? }
    struct Image: Decodable {
        var bufferView: Int?
        var mimeType: String?
    }

    // MARK: Loading

    public static func load(url: URL) throws -> ModelData {
        try load(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public static func load(data: Data) throws -> ModelData {
        let bytes = [UInt8](data)
        guard bytes.count >= 20, u32(bytes, 0) == 0x4654_6C67, u32(bytes, 4) == 2 else { throw LoadError.notGLB }
        var offset = 12
        var json: Data?
        var bin = [UInt8]()
        while offset + 8 <= bytes.count {
            let len = Int(u32(bytes, offset)), type = u32(bytes, offset + 4)
            let start = offset + 8
            guard start + len <= bytes.count else { throw LoadError.badChunk }
            if type == 0x4E4F_534A { json = Data(bytes[start..<start + len]) }
            else if type == 0x004E_4942 { bin = Array(bytes[start..<start + len]) }
            offset = start + len
        }
        guard let json else { throw LoadError.badChunk }
        let doc = try JSONDecoder().decode(Doc.self, from: json)
        for ext in doc.extensionsRequired ?? [] where ext.contains("draco") || ext.contains("meshopt") || ext.contains("quantization") {
            throw LoadError.unsupported(ext)
        }
        return try build(doc: doc, bin: bin)
    }

    static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }

    static func build(doc: Doc, bin: [UInt8]) throws -> ModelData {
        // Embedded images.
        var imageData: [Data] = []
        var imageIndexForImage: [Int: Int] = [:]
        for (i, img) in (doc.images ?? []).enumerated() {
            guard let bv = img.bufferView, let view = doc.bufferViews?[safe: bv] else { continue }
            let start = view.byteOffset ?? 0
            guard start + view.byteLength <= bin.count else { continue }
            imageIndexForImage[i] = imageData.count
            imageData.append(Data(bin[start..<start + view.byteLength]))
        }

        func material(_ index: Int?) -> PartMaterial {
            guard let index, let m = doc.materials?[safe: index] else {
                return PartMaterial(baseColor: SIMD4(0.8, 0.8, 0.8, 1), metallic: 0, roughness: 0.6)
            }
            let f = m.pbrMetallicRoughness?.baseColorFactor ?? [1, 1, 1, 1]
            let color = SIMD4(f[safe: 0] ?? 1, f[safe: 1] ?? 1, f[safe: 2] ?? 1, f[safe: 3] ?? 1)
            var tex: Int?
            if let t = m.pbrMetallicRoughness?.baseColorTexture?.index, let src = doc.textures?[safe: t]?.source {
                tex = imageIndexForImage[src]
            }
            return PartMaterial(baseColor: color,
                                metallic: m.pbrMetallicRoughness?.metallicFactor ?? 1,
                                roughness: m.pbrMetallicRoughness?.roughnessFactor ?? 1,
                                textureIndex: tex,
                                doubleSided: m.doubleSided ?? false,
                                blend: m.alphaMode == "BLEND")
        }

        var builder = MeshBuilder()
        let nodes = doc.nodes ?? []
        let roots = doc.scenes?[safe: doc.scene ?? 0]?.nodes ?? Array(nodes.indices)
        var visited = Set<Int>()

        func visit(_ i: Int, _ parent: simd_float4x4) throws {
            guard let node = nodes[safe: i], !visited.contains(i) else { return }
            visited.insert(i)
            let world = parent * localMatrix(node)
            if let mi = node.mesh, let mesh = doc.meshes?[safe: mi] {
                for prim in mesh.primitives where (prim.mode ?? 4) == 4 {
                    guard let posIdx = prim.attributes["POSITION"] else { continue }
                    let positions = try readVec3(doc, bin, posIdx)
                    let indices: [UInt32] = try prim.indices.map { try readIndices(doc, bin, $0) }
                        ?? (0..<UInt32(positions.count)).map { $0 }
                    var normals = try prim.attributes["NORMAL"].map { try readVec3(doc, bin, $0) } ?? []
                    if normals.count != positions.count {
                        normals = MeshPart.computeNormals(positions: positions, indices: indices)
                    }
                    var uvs = try prim.attributes["TEXCOORD_0"].map { try readVec2(doc, bin, $0) }
                    if uvs?.count != positions.count { uvs = nil }
                    var mat = material(prim.material)
                    if mat.textureIndex == nil { uvs = nil }
                    if mat.textureIndex != nil && uvs == nil { mat.textureIndex = nil }
                    let part = MeshPart(positions: positions, normals: normals, uvs: uvs,
                                        indices: indices.filter { Int($0) < positions.count }.count == indices.count ? indices : [],
                                        material: mat)
                    builder.add(part.transformed(by: world))
                }
            }
            for c in node.children ?? [] { try visit(c, world) }
        }
        for r in roots { try visit(r, matrix_identity_float4x4) }
        return builder.build(images: imageData)
    }

    static func localMatrix(_ n: Node) -> simd_float4x4 {
        if let m = n.matrix, m.count == 16 {
            return simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]),
                                           SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
        }
        var out = matrix_identity_float4x4
        if let s = n.scale, s.count == 3 {
            out = simd_float4x4(diagonal: SIMD4(s[0], s[1], s[2], 1))
        }
        if let r = n.rotation, r.count == 4 {
            out = simd_float4x4(simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3])) * out
        }
        if let t = n.translation, t.count == 3 {
            var tm = matrix_identity_float4x4
            tm.columns.3 = SIMD4(t[0], t[1], t[2], 1)
            out = tm * out
        }
        return out
    }

    // MARK: Accessors

    static func components(_ type: String) -> Int {
        switch type {
        case "SCALAR": return 1
        case "VEC2": return 2
        case "VEC3": return 3
        case "VEC4": return 4
        case "MAT4": return 16
        default: return 0
        }
    }

    static func componentSize(_ t: Int) -> Int {
        switch t {
        case 5120, 5121: return 1
        case 5122, 5123: return 2
        case 5125, 5126: return 4
        default: return 0
        }
    }

    /// Reads any accessor as floats (row per element).
    static func readFloats(_ doc: Doc, _ bin: [UInt8], _ index: Int) throws -> (values: [Float], n: Int) {
        guard let acc = doc.accessors?[safe: index] else { throw LoadError.badAccessor(index) }
        let n = components(acc.type), cs = componentSize(acc.componentType)
        guard n > 0, cs > 0 else { throw LoadError.badAccessor(index) }
        guard let bvIndex = acc.bufferView else { return (Array(repeating: 0, count: acc.count * n), n) }
        guard let view = doc.bufferViews?[safe: bvIndex], view.buffer == 0 else { throw LoadError.badAccessor(index) }
        let stride = view.byteStride ?? (n * cs)
        let base = (view.byteOffset ?? 0) + (acc.byteOffset ?? 0)
        let needed = acc.count > 0 ? base + stride * (acc.count - 1) + n * cs : base
        guard needed <= bin.count else { throw LoadError.badAccessor(index) }
        let normalized = acc.normalized ?? false
        var out = [Float](repeating: 0, count: acc.count * n)
        bin.withUnsafeBytes { raw in
            for i in 0..<acc.count {
                for c in 0..<n {
                    let o = base + i * stride + c * cs
                    let v: Float
                    switch acc.componentType {
                    case 5126: v = Float(bitPattern: raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian)
                    case 5121: let x = raw[o]; v = normalized ? Float(x) / 255 : Float(x)
                    case 5120: let x = Int8(bitPattern: raw[o]); v = normalized ? max(Float(x) / 127, -1) : Float(x)
                    case 5123: let x = raw.loadUnaligned(fromByteOffset: o, as: UInt16.self).littleEndian; v = normalized ? Float(x) / 65535 : Float(x)
                    case 5122: let x = raw.loadUnaligned(fromByteOffset: o, as: Int16.self).littleEndian; v = normalized ? max(Float(x) / 32767, -1) : Float(x)
                    default: let x = raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian; v = Float(x)
                    }
                    out[i * n + c] = v
                }
            }
        }
        return (out, n)
    }

    static func readVec3(_ doc: Doc, _ bin: [UInt8], _ index: Int) throws -> [SIMD3<Float>] {
        let (v, n) = try readFloats(doc, bin, index)
        guard n >= 3 else { throw LoadError.badAccessor(index) }
        return Swift.stride(from: 0, to: v.count, by: n).map { SIMD3(v[$0], v[$0 + 1], v[$0 + 2]) }
    }

    static func readVec2(_ doc: Doc, _ bin: [UInt8], _ index: Int) throws -> [SIMD2<Float>] {
        let (v, n) = try readFloats(doc, bin, index)
        guard n >= 2 else { throw LoadError.badAccessor(index) }
        return Swift.stride(from: 0, to: v.count, by: n).map { SIMD2(v[$0], v[$0 + 1]) }
    }

    static func readIndices(_ doc: Doc, _ bin: [UInt8], _ index: Int) throws -> [UInt32] {
        guard let acc = doc.accessors?[safe: index], acc.type == "SCALAR",
              let bvIndex = acc.bufferView, let view = doc.bufferViews?[safe: bvIndex] else { throw LoadError.badAccessor(index) }
        let cs = componentSize(acc.componentType)
        let stride = view.byteStride ?? cs
        let base = (view.byteOffset ?? 0) + (acc.byteOffset ?? 0)
        guard cs > 0, acc.count == 0 || base + stride * (acc.count - 1) + cs <= bin.count else { throw LoadError.badAccessor(index) }
        var out = [UInt32](repeating: 0, count: acc.count)
        bin.withUnsafeBytes { raw in
            for i in 0..<acc.count {
                let o = base + i * stride
                switch cs {
                case 1: out[i] = UInt32(raw[o])
                case 2: out[i] = UInt32(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self).littleEndian)
                default: out[i] = raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian
                }
            }
        }
        return out
    }

    // MARK: Writing (used by tests and to export the built-in robot)

    /// Writes a model as a minimal GLB with one mesh and one material per part (no textures).
    public static func write(_ model: ModelData) -> Data {
        var bin = Data()
        var accessors: [[String: Any]] = [], views: [[String: Any]] = [], prims: [[String: Any]] = [], mats: [[String: Any]] = []
        func append(_ d: Data) -> Int {
            while bin.count % 4 != 0 { bin.append(0) }
            let off = bin.count
            bin.append(d)
            views.append(["buffer": 0, "byteOffset": off, "byteLength": d.count])
            return views.count - 1
        }
        func floats(_ f: [Float]) -> Data { f.withUnsafeBufferPointer { Data(buffer: $0) } }
        for p in model.parts {
            let pv = append(floats(p.positions.flatMap { [$0.x, $0.y, $0.z] }))
            var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
            for v in p.positions { lo = simd_min(lo, v); hi = simd_max(hi, v) }
            accessors.append(["bufferView": pv, "componentType": 5126, "count": p.positions.count, "type": "VEC3",
                              "min": [lo.x, lo.y, lo.z], "max": [hi.x, hi.y, hi.z]])
            let pa = accessors.count - 1
            let nv = append(floats(p.normals.flatMap { [$0.x, $0.y, $0.z] }))
            accessors.append(["bufferView": nv, "componentType": 5126, "count": p.normals.count, "type": "VEC3"])
            let na = accessors.count - 1
            let iv = append(p.indices.withUnsafeBufferPointer { Data(buffer: $0) })
            accessors.append(["bufferView": iv, "componentType": 5125, "count": p.indices.count, "type": "SCALAR"])
            let ia = accessors.count - 1
            let c = p.material.baseColor
            mats.append(["pbrMetallicRoughness": ["baseColorFactor": [c.x, c.y, c.z, c.w],
                                                  "metallicFactor": p.material.metallic,
                                                  "roughnessFactor": p.material.roughness]])
            prims.append(["attributes": ["POSITION": pa, "NORMAL": na], "indices": ia, "material": mats.count - 1])
        }
        while bin.count % 4 != 0 { bin.append(0) }
        let json: [String: Any] = [
            "asset": ["version": "2.0", "generator": "GalaxiaXR"],
            "scene": 0, "scenes": [["nodes": [0]]], "nodes": [["mesh": 0]],
            "meshes": [["primitives": prims]], "accessors": accessors, "bufferViews": views,
            "buffers": [["byteLength": bin.count]], "materials": mats,
        ]
        var jsonData = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        while jsonData.count % 4 != 0 { jsonData.append(0x20) }
        var out = Data()
        func le(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        le(0x4654_6C67); le(2); le(UInt32(12 + 8 + jsonData.count + 8 + bin.count))
        le(UInt32(jsonData.count)); le(0x4E4F_534A); out.append(jsonData)
        le(UInt32(bin.count)); le(0x004E_4942); out.append(bin)
        return out
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}
