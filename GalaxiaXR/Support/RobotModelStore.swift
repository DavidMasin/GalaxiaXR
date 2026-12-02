import Foundation
import GalaxiaCore

struct RobotModelInfo: Identifiable, Equatable {
    var id: String
    var name: String
    var componentCount: Int
    var bytes: Int
}

/// Imported robot models live in Application Support/RobotModels/<id>/, in AdvantageScope's
/// folder format (config.json + model.glb + model_N.glb).
enum RobotModelStore {
    static let builtinID = "builtin"

    static var root: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RobotModels", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

    static func exists(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(id).appendingPathComponent("model.glb").path)
    }

    static func builtin(length: Double, width: Double, height: Double) -> RobotModelAsset {
        RobotModelAsset(config: RobotModelConfig(name: "Galaxia swerve bot"),
                        base: ProceduralRobot.make(length: Float(length), width: Float(width), height: Float(height)),
                        components: [])
    }

    static func list() -> [RobotModelInfo] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.filter { exists($0.lastPathComponent) }.map { dir in
            let id = dir.lastPathComponent
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            let comps = files.filter { $0.lastPathComponent.hasPrefix("model_") && $0.pathExtension == "glb" }.count
            return RobotModelInfo(id: id, name: config(id: id).name, componentCount: comps, bytes: bytes)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func config(id: String) -> RobotModelConfig {
        let url = folder(id).appendingPathComponent("config.json")
        if let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(RobotModelConfig.self, from: data) {
            return c
        }
        return RobotModelConfig.defaultFor(name: id)
    }

    static func save(config: RobotModelConfig, id: String) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(config) {
            try? data.write(to: folder(id).appendingPathComponent("config.json"), options: .atomic)
        }
    }

    static func load(id: String) throws -> RobotModelAsset {
        try RobotModelAsset.load(folder: folder(id))
    }

    static func delete(id: String) {
        guard id != builtinID else { return }
        try? FileManager.default.removeItem(at: folder(id))
    }

    /// Imports either an AdvantageScope robot folder or a single .glb file. Returns the new id.
    static func importItem(at url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let base = url.deletingPathExtension().lastPathComponent
        let id = uniqueID(base.replacingOccurrences(of: "/", with: "-"))
        let dest = folder(id)

        if isDir.boolValue {
            guard fm.fileExists(atPath: url.appendingPathComponent("model.glb").path) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey:
                    "That folder has no model.glb. Pick an AdvantageScope robot folder (config.json + model.glb)."])
            }
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            for file in try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            where ["glb", "json"].contains(file.pathExtension.lowercased()) {
                try fm.copyItem(at: file, to: dest.appendingPathComponent(file.lastPathComponent))
            }
        } else {
            guard url.pathExtension.lowercased() == "glb" else {
                throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSLocalizedDescriptionKey: "Pick a .glb file or a robot folder."])
            }
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: dest.appendingPathComponent("model.glb"))
            save(config: .defaultFor(name: base), id: id)
        }
        // Validate now so a broken file fails at import, not later.
        do {
            _ = try load(id: id)
        } catch {
            try? fm.removeItem(at: dest)
            throw error
        }
        return id
    }

    private static func uniqueID(_ base: String) -> String {
        var id = base.isEmpty ? "Robot" : base
        if id == builtinID { id = "robot-\(id)" }
        var n = 2
        let start = id
        while FileManager.default.fileExists(atPath: folder(id).path) {
            id = "\(start) \(n)"
            n += 1
        }
        return id
    }
}
