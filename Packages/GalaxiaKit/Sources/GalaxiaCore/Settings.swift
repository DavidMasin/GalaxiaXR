import Foundation

public struct ExtraTopic: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var topic: String
    public var label: String
    /// Hex color like "#FFAA00".
    public var color: String

    public init(id: UUID = UUID(), topic: String, label: String, color: String) {
        self.id = id
        self.topic = topic
        self.label = label
        self.color = color
    }
}

public struct LayerVisibility: Codable, Equatable, Sendable {
    public var fieldOutline = true
    public var grid = false
    public var tags = true
    public var robot = true
    public var ghost = true
    public var errorLine = true
    public var plannedPath = true
    public var trail = true
    public var extras = true
    public var occlusion = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LayerVisibility()
        fieldOutline = try c.decodeIfPresent(Bool.self, forKey: .fieldOutline) ?? d.fieldOutline
        grid = try c.decodeIfPresent(Bool.self, forKey: .grid) ?? d.grid
        tags = try c.decodeIfPresent(Bool.self, forKey: .tags) ?? d.tags
        robot = try c.decodeIfPresent(Bool.self, forKey: .robot) ?? d.robot
        ghost = try c.decodeIfPresent(Bool.self, forKey: .ghost) ?? d.ghost
        errorLine = try c.decodeIfPresent(Bool.self, forKey: .errorLine) ?? d.errorLine
        plannedPath = try c.decodeIfPresent(Bool.self, forKey: .plannedPath) ?? d.plannedPath
        trail = try c.decodeIfPresent(Bool.self, forKey: .trail) ?? d.trail
        extras = try c.decodeIfPresent(Bool.self, forKey: .extras) ?? d.extras
        occlusion = try c.decodeIfPresent(Bool.self, forKey: .occlusion) ?? d.occlusion
    }
}

/// Everything the user can configure. Unknown or missing keys fall back to defaults,
/// so older saved settings keep working after updates.
public struct GalaxiaSettings: Codable, Equatable, Sendable {
    public enum ServerMode: String, Codable, CaseIterable, Sendable {
        case team, address
    }

    // Connection
    public var serverMode: ServerMode = .team
    public var teamNumber: Int = 0
    public var address: String = "127.0.0.1"
    public var port: Int = 5810

    // Field
    public var layoutID: String = FieldLayout.defaultID
    public var tagSizeMeters: Double = 0.1651
    public var ignoredTagIDs: [Int] = []
    public var maxTagDistance: Double = 6
    public var lidarRefinement = true
    public var continuousAlignment = true

    // Robot
    public var robotLength: Double = 0.84
    public var robotWidth: Double = 0.84
    public var robotHeight: Double = 0.5
    /// "builtin" or the folder name of an imported model.
    public var robotModelID: String = "builtin"
    /// Robot-relative Pose3d[] that moves the model's articulated components (AdvantageScope style).
    public var componentsTopic: String = ""

    // Topics
    public var actualTopic = "/AdvantageKit/RealOutputs/Odometry/Robot"
    public var targetTopic = "/PathPlanner/targetPose"
    public var pathTopic = "/PathPlanner/activePath"
    public var extraTopics: [ExtraTopic] = []
    public var doubleArrayDegrees = false
    public var tapTargetTopic = "/GalaxiaXR/TapTarget"

    // Alerts
    public var errorThreshold: Double = 0.15
    public var headingThresholdDegrees: Double = 10
    public var hapticsEnabled = true

    // Display
    public var trailSeconds: Double = 8
    public var layers = LayerVisibility()

    public init() {}

    /// Host to connect to, or nil when nothing usable is configured.
    public var serverHost: String? {
        switch serverMode {
        case .team: return teamNumber > 0 ? NT4Client.roboRIOAddress(team: teamNumber) : nil
        case .address:
            let a = address.trimmingCharacters(in: .whitespaces)
            return a.isEmpty ? nil : a
        }
    }

    public var subscribedTopics: [String] {
        ([actualTopic, targetTopic, pathTopic, componentsTopic] + extraTopics.map(\.topic)).filter { !$0.isEmpty }
    }

    enum CodingKeys: String, CodingKey {
        case serverMode, teamNumber, address, port, layoutID, tagSizeMeters, ignoredTagIDs, maxTagDistance,
             lidarRefinement, continuousAlignment, robotLength, robotWidth, robotHeight, robotModelID, componentsTopic, actualTopic, targetTopic,
             pathTopic, extraTopics, doubleArrayDegrees, tapTargetTopic, errorThreshold, headingThresholdDegrees,
             hapticsEnabled, trailSeconds, layers
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ current: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? current
        }
        serverMode = v(.serverMode, serverMode)
        teamNumber = v(.teamNumber, teamNumber)
        address = v(.address, address)
        port = v(.port, port)
        layoutID = v(.layoutID, layoutID)
        tagSizeMeters = v(.tagSizeMeters, tagSizeMeters)
        ignoredTagIDs = v(.ignoredTagIDs, ignoredTagIDs)
        maxTagDistance = v(.maxTagDistance, maxTagDistance)
        lidarRefinement = v(.lidarRefinement, lidarRefinement)
        continuousAlignment = v(.continuousAlignment, continuousAlignment)
        robotLength = v(.robotLength, robotLength)
        robotWidth = v(.robotWidth, robotWidth)
        robotHeight = v(.robotHeight, robotHeight)
        robotModelID = v(.robotModelID, robotModelID)
        componentsTopic = v(.componentsTopic, componentsTopic)
        actualTopic = v(.actualTopic, actualTopic)
        targetTopic = v(.targetTopic, targetTopic)
        pathTopic = v(.pathTopic, pathTopic)
        extraTopics = v(.extraTopics, extraTopics)
        doubleArrayDegrees = v(.doubleArrayDegrees, doubleArrayDegrees)
        tapTargetTopic = v(.tapTargetTopic, tapTargetTopic)
        errorThreshold = v(.errorThreshold, errorThreshold)
        headingThresholdDegrees = v(.headingThresholdDegrees, headingThresholdDegrees)
        hapticsEnabled = v(.hapticsEnabled, hapticsEnabled)
        trailSeconds = v(.trailSeconds, trailSeconds)
        layers = v(.layers, layers)
    }
}
