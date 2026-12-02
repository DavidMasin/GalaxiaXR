import Foundation
import simd

/// A robot model folder in AdvantageScope's custom asset format:
/// `config.json`, `model.glb` (the robot without moving parts) and `model_0.glb`, `model_1.glb`, ...
/// for articulated components. See AdvantageScope's "Custom Assets" docs.
public struct RobotModelConfig: Codable, Equatable, Sendable {
    public struct Rotation: Codable, Equatable, Sendable {
        public var axis: String
        public var degrees: Double

        public init(axis: String, degrees: Double) {
            self.axis = axis
            self.degrees = degrees
        }
    }

    public struct Component: Codable, Equatable, Sendable {
        public var zeroedRotations: [Rotation]
        public var zeroedPosition: [Double]

        public init(zeroedRotations: [Rotation] = [], zeroedPosition: [Double] = [0, 0, 0]) {
            self.zeroedRotations = zeroedRotations
            self.zeroedPosition = zeroedPosition
        }
    }

    public var name: String
    public var sourceUrl: String?
    public var rotations: [Rotation]
    public var position: [Double]
    public var components: [Component]

    public init(name: String, sourceUrl: String? = nil, rotations: [Rotation] = [], position: [Double] = [0, 0, 0],
                components: [Component] = []) {
        self.name = name
        self.sourceUrl = sourceUrl
        self.rotations = rotations
        self.position = position
        self.components = components
    }

    enum CodingKeys: String, CodingKey { case name, sourceUrl, rotations, position, components }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Robot"
        sourceUrl = try? c.decode(String.self, forKey: .sourceUrl)
        rotations = (try? c.decode([Rotation].self, forKey: .rotations)) ?? []
        position = (try? c.decode([Double].self, forKey: .position)) ?? [0, 0, 0]
        components = (try? c.decode([Component].self, forKey: .components)) ?? []
    }

    /// glTF is y-up; robots are z-up. This is the usual starting point for a fresh CAD export.
    public static func defaultFor(name: String) -> RobotModelConfig {
        RobotModelConfig(name: name, rotations: [Rotation(axis: "x", degrees: 90)])
    }

    /// AdvantageScope applies the rotations in order about the fixed robot axes.
    public static func quaternion(_ rotations: [Rotation]) -> simd_quatd {
        var q = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        for r in rotations {
            let axis: SIMD3<Double>
            switch r.axis.lowercased() {
            case "x": axis = SIMD3(1, 0, 0)
            case "y": axis = SIMD3(0, 1, 0)
            default: axis = SIMD3(0, 0, 1)
            }
            q = simd_quatd(angle: r.degrees * .pi / 180, axis: axis) * q
        }
        return q
    }

    static func transform(_ rotations: [Rotation], _ position: [Double]) -> simd_double4x4 {
        let p = position.count == 3 ? SIMD3(position[0], position[1], position[2]) : .zero
        return simd_double4x4(rotation: simd_double3x3(quaternion(rotations)), translation: p)
    }

    /// Model file coordinates to robot coordinates (x forward, y left, z up, origin on the floor).
    public var baseTransform: simd_double4x4 { Self.transform(rotations, position) }

    /// Model file coordinates to the component's own zeroed frame. The robot then publishes each
    /// component's robot-relative Pose3d to move it.
    public func zeroedTransform(component i: Int) -> simd_double4x4 {
        guard i < components.count else { return baseTransform }
        return Self.transform(components[i].zeroedRotations, components[i].zeroedPosition)
    }

    // MARK: Small edits for the in-app adjust controls

    public mutating func rotate(axis: String, degrees: Double) {
        rotations.append(Rotation(axis: axis, degrees: degrees))
        rotations = Self.simplify(rotations)
    }

    /// Merges consecutive rotations about the same axis and drops full turns.
    static func simplify(_ r: [Rotation]) -> [Rotation] {
        var out: [Rotation] = []
        for x in r {
            if let last = out.last, last.axis == x.axis {
                out[out.count - 1].degrees += x.degrees
            } else {
                out.append(x)
            }
            if let last = out.last {
                let d = last.degrees.truncatingRemainder(dividingBy: 360)
                if abs(d) < 1e-9 { out.removeLast() } else { out[out.count - 1].degrees = d }
            }
        }
        return out
    }
}

/// A loaded robot model ready to render.
public struct RobotModelAsset: Sendable {
    public var config: RobotModelConfig
    /// The base model, already moved into robot coordinates.
    public var base: ModelData
    /// Component models in raw file coordinates.
    public var components: [ModelData]

    public init(config: RobotModelConfig, base: ModelData, components: [ModelData]) {
        self.config = config
        self.base = base
        self.components = components
    }

    public var triangleCount: Int { base.triangleCount + components.reduce(0) { $0 + $1.triangleCount } }

    /// Loads a model folder (config.json is optional; a lone model.glb gets sensible defaults).
    public static func load(folder: URL) throws -> RobotModelAsset {
        let fm = FileManager.default
        var config = RobotModelConfig.defaultFor(name: folder.lastPathComponent)
        if let data = try? Data(contentsOf: folder.appendingPathComponent("config.json")) {
            config = try JSONDecoder().decode(RobotModelConfig.self, from: data)
        }
        let baseURL = folder.appendingPathComponent("model.glb")
        guard fm.fileExists(atPath: baseURL.path) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "No model.glb in \(folder.lastPathComponent)."])
        }
        let base = try GLBLoader.load(url: baseURL).transformed(by: config.baseTransform.floatMatrix)
        var comps: [ModelData] = []
        var i = 0
        while fm.fileExists(atPath: folder.appendingPathComponent("model_\(i).glb").path) {
            comps.append(try GLBLoader.load(url: folder.appendingPathComponent("model_\(i).glb")))
            i += 1
        }
        while config.components.count < comps.count { config.components.append(.init()) }
        return RobotModelAsset(config: config, base: base, components: comps)
    }
}
