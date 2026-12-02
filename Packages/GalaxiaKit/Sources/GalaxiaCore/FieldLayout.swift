import Foundation

/// AprilTag positions on the field, in the WPILib JSON layout format.
public struct FieldLayout: Equatable, Sendable {
    public struct Tag: Equatable, Sendable, Identifiable {
        public var id: Int
        /// Tag center and orientation. The tag's +x axis points out of the printed face.
        public var pose: Pose3d

        public init(id: Int, pose: Pose3d) {
            self.id = id
            self.pose = pose
        }

        public var normal: SIMD3<Double> { pose.rotationMatrix.columns.0 }
    }

    public var name: String
    public var length: Double
    public var width: Double
    public var tags: [Int: Tag]

    public init(name: String, length: Double, width: Double, tags: [Tag]) {
        self.name = name
        self.length = length
        self.width = width
        self.tags = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
    }

    public var sortedTags: [Tag] { tags.values.sorted { $0.id < $1.id } }
    public var center: SIMD3<Double> { SIMD3(length / 2, width / 2, 0) }

    // MARK: Built-in layouts

    public struct BuiltIn: Identifiable, Hashable, Sendable {
        public var id: String
        public var title: String
    }

    public static let builtIns: [BuiltIn] = [
        BuiltIn(id: "2026-rebuilt-welded", title: "2026 REBUILT (welded field)"),
        BuiltIn(id: "2026-rebuilt-andymark", title: "2026 REBUILT (AndyMark field)"),
    ]

    public static let defaultID = "2026-rebuilt-welded"

    public static func builtIn(id: String) -> FieldLayout? {
        guard let entry = builtIns.first(where: { $0.id == id }),
              let url = Bundle.module.url(forResource: id, withExtension: "json", subdirectory: "Layouts"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? decode(json: data, name: entry.title)
    }

    // MARK: JSON

    private struct RawLayout: Codable {
        struct Translation: Codable { var x, y, z: Double }
        struct Quaternion: Codable {
            var W, X, Y, Z: Double
        }
        struct Rotation: Codable { var quaternion: Quaternion }
        struct Pose: Codable {
            var translation: Translation
            var rotation: Rotation
        }
        struct RawTag: Codable {
            var ID: Int
            var pose: Pose
        }
        struct Field: Codable { var length, width: Double }

        var tags: [RawTag]
        var field: Field
    }

    public enum LayoutError: LocalizedError {
        case noTags
        public var errorDescription: String? { "The layout file has no AprilTags." }
    }

    /// Reads a WPILib AprilTag layout JSON (the same file used by `AprilTagFieldLayout`).
    public static func decode(json: Data, name: String) throws -> FieldLayout {
        let raw = try JSONDecoder().decode(RawLayout.self, from: json)
        guard !raw.tags.isEmpty else { throw LayoutError.noTags }
        let tags = raw.tags.map { t in
            Tag(id: t.ID, pose: Pose3d(x: t.pose.translation.x, y: t.pose.translation.y, z: t.pose.translation.z,
                                       qw: t.pose.rotation.quaternion.W, qx: t.pose.rotation.quaternion.X,
                                       qy: t.pose.rotation.quaternion.Y, qz: t.pose.rotation.quaternion.Z))
        }
        return FieldLayout(name: name, length: raw.field.length, width: raw.field.width, tags: tags)
    }

    public func encodeJSON() throws -> Data {
        let raw = RawLayout(
            tags: sortedTags.map { t in
                RawLayout.RawTag(ID: t.id, pose: .init(
                    translation: .init(x: t.pose.x, y: t.pose.y, z: t.pose.z),
                    rotation: .init(quaternion: .init(W: t.pose.qw, X: t.pose.qx, Y: t.pose.qy, Z: t.pose.qz))))
            },
            field: .init(length: length, width: width))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(raw)
    }
}
