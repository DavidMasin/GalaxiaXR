import Combine
import Foundation
import GalaxiaCore
import SwiftUI
import UIKit
import simd

enum PlacementMode: String, CaseIterable, Identifiable {
    case tags, manual, tabletop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tags: return "AprilTags"
        case .manual: return "Manual (full size)"
        case .tabletop: return "Tabletop (1:20)"
        }
    }
}

enum Tool: String, Equatable {
    case none, measure, sendTarget
}

struct RobotMode: Equatable {
    var raw: Int64?

    var enabled: Bool { (raw ?? 0) & 1 != 0 }
    var auto: Bool { (raw ?? 0) & 2 != 0 }
    var test: Bool { (raw ?? 0) & 4 != 0 }
    var eStop: Bool { (raw ?? 0) & 8 != 0 }
    var fmsAttached: Bool { (raw ?? 0) & 16 != 0 }

    var label: String {
        guard raw != nil else { return "No DS data" }
        if eStop { return "E-STOP" }
        if !enabled { return "Disabled" }
        if auto { return "Auto" }
        if test { return "Test" }
        return "Teleop"
    }
}

struct LiveData {
    var actual: Pose3d?
    var target: Pose3d?
    var path: [Pose3d] = []
    var pathVersion = 0
    var extras: [String: [Pose3d]] = [:]
    var components: [Pose3d] = []
    var trail: [(t: Double, p: SIMD3<Double>)] = []
    var trailVersion = 0

    mutating func clear() {
        actual = nil
        target = nil
        path = []
        pathVersion += 1
        extras = [:]
        components = []
        trail = []
        trailVersion += 1
    }
}

struct HUDState: Equatable {
    var error: PoseError?
    var forward: Double = 0
    var left: Double = 0
    var level: ErrorLevel = .ok
    var rms: Double = 0
    var maxDistance: Double = 0
    var spark: [Double] = []
    var hasActual = false
    var hasTarget = false
}

struct RecordingFile: Identifiable, Equatable {
    var url: URL
    var name: String
    var date: Date
    var bytes: Int
    var id: URL { url }
}

struct ReplayState: Equatable {
    var file: RecordingFile
    var time: Double
    var duration: Double
    var playing: Bool
    var speed: Double
}

/// The app's brain: settings, robot data, field alignment, recording and replay.
/// Everything here runs on the main thread.
final class AppModel: ObservableObject {
    @Published var settings: GalaxiaSettings {
        didSet { settingsChanged(from: oldValue) }
    }
    @Published private(set) var layout: FieldLayout
    @Published private(set) var connection: NT4ConnectionState = .disconnected
    @Published private(set) var topics: [NT4Topic] = []
    @Published private(set) var robotMode = RobotMode()
    @Published private(set) var isRedAlliance: Bool?
    @Published private(set) var alignment: AlignmentResult?
    @Published var alignmentLocked = false
    @Published var placementMode: PlacementMode = .tags {
        didSet { if placementMode != oldValue { manualTransform = nil } }
    }
    @Published private(set) var manualTransform: FieldTransform?
    @Published var tool: Tool = .none {
        didSet { if tool != oldValue { measurePoints = [] } }
    }
    @Published private(set) var measurePoints: [SIMD3<Double>] = []
    @Published private(set) var hud = HUDState()
    @Published private(set) var robotLabel: CGPoint?
    @Published private(set) var latencyMs: Double?
    @Published private(set) var tagsInView: Set<Int> = []
    @Published private(set) var isRecording = false
    @Published private(set) var recordingElapsed: Double = 0
    @Published private(set) var recordings: [RecordingFile] = []
    @Published private(set) var replay: ReplayState?
    @Published var demoMode = false {
        didSet { if demoMode != oldValue { demoChanged() } }
    }
    @Published var toast: String?
    @Published var isScreenRecording = false
    @Published var hasLiDAR = false
    /// The robot model being drawn (built-in or imported), and a counter that changes when it does.
    @Published private(set) var robotAsset: RobotModelAsset?
    @Published private(set) var robotAssetVersion = 0
    @Published private(set) var robotModels: [RobotModelInfo] = []
    @Published private(set) var isLoadingModel = false
    private var modelLoadToken = 0

    /// High-rate data read by the AR renderer every frame (not published to SwiftUI).
    var live = LiveData()

    let nt = NT4Client()
    private(set) var aligner: FieldAligner
    let errorTracker = ErrorTracker(window: 10)
    let recorder = SessionRecorder()

    private var subscriptionIDs: [Int] = []
    private var timer: Timer?
    private var tickCount = 0
    private var demoStart: Double = 0
    private var lastHaptic: Double = 0
    private var lastLevel: ErrorLevel = .ok
    private var replayIndex: ReplayIndex?
    private var lastTick: Double = 0
    private var toastWork: DispatchWorkItem?
    private let haptics = UINotificationFeedbackGenerator()

    static let settingsKey = "GalaxiaSettings.v1"

    init() {
        var s = GalaxiaSettings()
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(GalaxiaSettings.self, from: data) {
            s = saved
        }
        let layout = Self.loadLayout(id: s.layoutID) ?? FieldLayout.builtIn(id: FieldLayout.defaultID)!
        settings = s
        self.layout = layout
        aligner = FieldAligner(layout: layout)
        decodeDegreesStorage = s.doubleArrayDegrees

        nt.onState = { [weak self] state in
            DispatchQueue.main.async { self?.connection = state }
        }
        nt.onTopics = { [weak self] topics in
            DispatchQueue.main.async { self?.topics = topics }
        }
        nt.onValue = { [weak self] topic, _, value in
            guard let self else { return }
            // Decode off the main thread, then hand over.
            let degrees = self.decodeDegrees
            let poses = PoseCodec.decode(type: topic.type, value: value, doubleArrayDegrees: degrees)
            DispatchQueue.main.async { self.handleValue(topic: topic, value: value, poses: poses) }
        }

        refreshRecordings()
        refreshRobotModels()
        reloadRobotModel()
        reconnect()
        lastTick = Self.now()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private var decodeDegreesStorage = false
    private let decodeLock = NSLock()
    private var decodeDegrees: Bool {
        decodeLock.lock(); defer { decodeLock.unlock() }
        return decodeDegreesStorage
    }

    static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    var fieldTransform: FieldTransform? {
        placementMode == .tags ? alignment?.transform : manualTransform
    }

    // MARK: Settings

    private func settingsChanged(from old: GalaxiaSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.settingsKey)
        }
        decodeLock.lock(); decodeDegreesStorage = settings.doubleArrayDegrees; decodeLock.unlock()
        if old.layoutID != settings.layoutID {
            if let l = Self.loadLayout(id: settings.layoutID) { applyLayout(l) }
        }
        if old.robotModelID != settings.robotModelID ||
            (settings.robotModelID == RobotModelStore.builtinID &&
             (old.robotLength != settings.robotLength || old.robotWidth != settings.robotWidth || old.robotHeight != settings.robotHeight)) {
            reloadRobotModel()
        }
        if old.serverHost != settings.serverHost || old.port != settings.port || old.subscribedTopics != settings.subscribedTopics {
            live.clear()
            errorTracker.reset()
            reconnect()
        }
    }

    private func applyLayout(_ l: FieldLayout) {
        layout = l
        aligner = FieldAligner(layout: l)
        alignment = nil
        alignmentLocked = false
    }

    static var customLayoutURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("custom-layout.json")
    }

    static func loadLayout(id: String) -> FieldLayout? {
        if id == "custom" {
            guard let data = try? Data(contentsOf: customLayoutURL) else { return nil }
            return try? FieldLayout.decode(json: data, name: "Custom layout")
        }
        return FieldLayout.builtIn(id: id)
    }

    func importLayout(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let l = try FieldLayout.decode(json: data, name: "Custom layout")
            try data.write(to: Self.customLayoutURL, options: .atomic)
            if settings.layoutID == "custom" { applyLayout(l) } else { settings.layoutID = "custom" }
            showToast("Loaded \(l.tags.count) tags from \(url.lastPathComponent)")
        } catch {
            showToast("Couldn't read that layout: \(error.localizedDescription)")
        }
    }

    // MARK: NetworkTables

    func reconnect() {
        for id in subscriptionIDs { nt.unsubscribe(id) }
        subscriptionIDs = []
        guard !demoMode, replay == nil, let host = settings.serverHost else {
            nt.disconnect()
            return
        }
        subscriptionIDs.append(nt.subscribe(settings.subscribedTopics, periodic: 0.02))
        subscriptionIDs.append(nt.subscribe(["/FMSInfo/IsRedAlliance", "/FMSInfo/FMSControlData"], periodic: 0.1))
        subscriptionIDs.append(nt.subscribe([""], prefix: true, topicsOnly: true))
        nt.connect(host: host, port: settings.port)
    }

    private func handleValue(topic: NT4Topic, value: MsgPackValue, poses: [Pose3d]?) {
        guard replay == nil, !demoMode else { return }
        switch topic.name {
        case "/FMSInfo/IsRedAlliance":
            isRedAlliance = value.bool
            return
        case "/FMSInfo/FMSControlData":
            robotMode = RobotMode(raw: value.int64)
            return
        default:
            break
        }
        guard let poses else { return }
        let now = Self.now()
        if topic.name == settings.actualTopic { ingest(Channel.actual, poses, now: now) }
        if topic.name == settings.targetTopic { ingest(Channel.target, poses, now: now) }
        if topic.name == settings.pathTopic { ingest(Channel.path, poses, now: now) }
        if topic.name == settings.componentsTopic { ingest(Channel.components, poses, now: now) }
        if settings.extraTopics.contains(where: { $0.topic == topic.name }) {
            ingest(Channel.extra(topic.name), poses, now: now)
        }
    }

    /// Routes poses into the live state (from the robot, the demo or a replay).
    func ingest(_ channel: String, _ poses: [Pose3d], now: Double, recording: Bool = true) {
        if recording && recorder.isRecording { recorder.record(channel, poses, now: now) }
        switch channel {
        case Channel.actual:
            live.actual = poses.first
            if let p = poses.first?.translation {
                if let last = live.trail.last?.p, simd_distance(last, p) < 0.02 { break }
                live.trail.append((now, p))
                let cutoff = now - settings.trailSeconds
                if let i = live.trail.firstIndex(where: { $0.t >= cutoff }), i > 0 { live.trail.removeFirst(i) }
                live.trailVersion += 1
            }
        case Channel.target:
            live.target = poses.first
        case Channel.path:
            live.path = poses
            live.pathVersion += 1
        case Channel.components:
            live.components = poses
        default:
            if channel.hasPrefix("extra:") { live.extras[String(channel.dropFirst(6))] = poses }
        }
    }

    // MARK: Alignment

    func handleSightings(_ sightings: [TagSighting], visible: Set<Int>, now: Double) {
        if tagsInView != visible { tagsInView = visible }
        guard placementMode == .tags else { return }
        aligner.add(sightings)
        aligner.prune(now: now)
        let shouldSolve = !alignmentLocked && (settings.continuousAlignment || alignment == nil || (alignment?.quality ?? .none) < .good)
        if shouldSolve, !sightings.isEmpty, let r = aligner.solve() {
            let wasAligned = alignment != nil
            alignment = r
            if !wasAligned { showToast("Field found from tag \(r.tags.map { String($0.id) }.joined(separator: ", "))") }
        }
    }

    func resetAlignment() {
        aligner.reset()
        alignment = nil
        alignmentLocked = false
        manualTransform = nil
        showToast("Alignment cleared. Point at AprilTags to start again.")
    }

    func toggleLock() {
        alignmentLocked.toggle()
        showToast(alignmentLocked ? "Field locked in place" : "Field will keep refining")
    }

    /// Places the field by hand: its center goes where the user tapped, with the field's +x
    /// running away from the camera.
    func placeManually(at hit: SIMD3<Double>, cameraForward: SIMD3<Double>) {
        let scale = placementMode == .tabletop ? 0.05 : 1
        let yaw = atan2(-cameraForward.z, cameraForward.x)
        var t = FieldTransform(yaw: yaw, translation: .zero, scale: scale)
        t.translation = hit - t.rotation * (layout.center * scale)
        manualTransform = t
    }

    func adjustManual(scaleBy factor: Double, rotateBy angle: Double) {
        guard var t = manualTransform else { return }
        let pivot = t.arPoint(fromField: layout.center)
        t.yaw -= angle
        t.scale = min(max(t.scale * factor, 0.01), 1.5)
        t.translation = pivot - t.rotation * (layout.center * t.scale)
        manualTransform = t
    }

    var measuredSurveyURL: URL? {
        guard let r = alignment else { return nil }
        let measured = aligner.measuredLayout(from: r, name: "Measured layout")
        guard let data = try? measured.encodeJSON() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("measured-tag-layout.json")
        try? data.write(to: url, options: .atomic)
        return url
    }

    // MARK: Taps on the field

    func handleFieldTap(_ p: SIMD3<Double>) {
        switch tool {
        case .measure:
            if measurePoints.count >= 2 { measurePoints = [] }
            measurePoints.append(SIMD3(p.x, p.y, 0))
        case .sendTarget:
            let heading = live.actual?.yaw ?? 0
            let pose = Pose2d(x: p.x, y: p.y, theta: heading)
            nt.publish(topic: settings.tapTargetTopic, type: "struct:Pose2d", value: PoseCodec.encodePose2d(pose))
            measurePoints = [SIMD3(p.x, p.y, 0)]
            showToast(String(format: "Sent (%.2f, %.2f) to %@", p.x, p.y, settings.tapTargetTopic))
        case .none:
            break
        }
    }

    // MARK: Recording

    static var recordingsDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Recordings")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func startRecording() {
        recorder.begin(now: Self.now())
        // Seed the file with the current state so playback starts with a full picture.
        let now = Self.now()
        if let a = live.actual { recorder.record(Channel.actual, [a], now: now) }
        if let t = live.target { recorder.record(Channel.target, [t], now: now) }
        if !live.path.isEmpty { recorder.record(Channel.path, live.path, now: now) }
        if !live.components.isEmpty { recorder.record(Channel.components, live.components, now: now) }
        isRecording = true
    }

    func stopRecording() {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Session \(df.string(from: Date()))"
        let rec = recorder.finish(now: Self.now(), name: name, layoutID: settings.layoutID)
        isRecording = false
        do {
            let url = Self.recordingsDir.appendingPathComponent(name + ".json")
            try rec.jsonData().write(to: url, options: .atomic)
            showToast("Saved \(name)")
        } catch {
            showToast("Couldn't save the recording: \(error.localizedDescription)")
        }
        refreshRecordings()
    }

    func refreshRecordings() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: Self.recordingsDir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        recordings = urls.filter { $0.pathExtension == "json" }.map { url in
            let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return RecordingFile(url: url, name: url.deletingPathExtension().lastPathComponent,
                                 date: v?.contentModificationDate ?? .distantPast, bytes: v?.fileSize ?? 0)
        }
        .sorted { $0.date > $1.date }
    }

    func delete(_ file: RecordingFile) {
        try? FileManager.default.removeItem(at: file.url)
        refreshRecordings()
    }

    func csvURL(for file: RecordingFile) -> URL? {
        guard let data = try? Data(contentsOf: file.url), let rec = try? SessionRecording.load(data) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.name + ".csv")
        try? rec.csv().data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }

    // MARK: Replay

    func startReplay(_ file: RecordingFile) {
        guard let data = try? Data(contentsOf: file.url), let rec = try? SessionRecording.load(data) else {
            showToast("Couldn't open \(file.name)")
            return
        }
        if isRecording { stopRecording() }
        demoMode = false
        let index = ReplayIndex(rec)
        replayIndex = index
        replay = ReplayState(file: file, time: 0, duration: index.duration, playing: true, speed: 1)
        live.clear()
        errorTracker.reset()
        reconnect()
        applyReplayFrame()
    }

    func stopReplay() {
        replay = nil
        replayIndex = nil
        live.clear()
        errorTracker.reset()
        reconnect()
    }

    func seekReplay(to t: Double) {
        guard var r = replay else { return }
        r.time = min(max(t, 0), r.duration)
        replay = r
        errorTracker.reset()
        applyReplayFrame()
    }

    func setReplayPlaying(_ playing: Bool) { replay?.playing = playing }
    func setReplaySpeed(_ speed: Double) { replay?.speed = speed }

    private func applyReplayFrame() {
        guard let r = replay, let index = replayIndex else { return }
        let t = r.time
        live.actual = index.poses(Channel.actual, at: t)?.first
        live.target = index.poses(Channel.target, at: t)?.first
        live.components = index.poses(Channel.components, at: t) ?? []
        let path = index.poses(Channel.path, at: t) ?? []
        if path != live.path { live.path = path; live.pathVersion += 1 }
        for ch in index.channels where ch.hasPrefix("extra:") {
            live.extras[String(ch.dropFirst(6))] = index.poses(ch, at: t) ?? []
        }
        live.trail = index.history(Channel.actual, from: t - settings.trailSeconds, to: t).map { (t, $0.translation) }
        live.trailVersion += 1
    }

    // MARK: Demo

    private func demoChanged() {
        live.clear()
        errorTracker.reset()
        if demoMode {
            if replay != nil { replay = nil; replayIndex = nil }
            demoStart = Self.now()
            let demo = DemoGenerator(layout: layout)
            ingest(Channel.path, demo.path().map(\.pose3d), now: demoStart)
            robotMode = RobotMode(raw: 3)
            isRedAlliance = false
            if fieldTransform == nil { showToast("Demo running. Align with tags, or use Manual / Tabletop placement.") }
        } else {
            robotMode = RobotMode()
            isRedAlliance = nil
        }
        reconnect()
    }

    // MARK: Ticking

    private func tick() {
        let now = Self.now()
        let dt = now - lastTick
        lastTick = now
        tickCount += 1

        if demoMode {
            let t = now - demoStart
            let demo = DemoGenerator(layout: layout)
            ingest(Channel.actual, [demo.actual(at: t).pose3d], now: now)
            ingest(Channel.target, [demo.target(at: t).pose3d], now: now)
            ingest(Channel.extra("demo/vision"), [demo.vision(at: t).pose3d], now: now)
        }

        if var r = replay, r.playing {
            r.time += dt * r.speed
            if r.time >= r.duration { r.time = r.duration; r.playing = false }
            replay = r
            applyReplayFrame()
        }

        if let a = live.actual?.pose2d, let t = live.target?.pose2d {
            errorTracker.add(actual: a, target: t, time: now)
        }

        // Publish to SwiftUI at 15 Hz.
        guard tickCount % 2 == 0 else { return }
        var h = HUDState()
        h.hasActual = live.actual != nil
        h.hasTarget = live.target != nil
        if h.hasActual && h.hasTarget, let e = errorTracker.latest {
            h.error = e
            let rel = e.robotRelative(actualHeading: live.actual!.yaw)
            h.forward = rel.forward
            h.left = rel.left
            h.level = ErrorTracker.level(e, threshold: settings.errorThreshold,
                                         headingThreshold: Angle.radians(settings.headingThresholdDegrees))
            h.rms = errorTracker.rms
            h.maxDistance = errorTracker.maxDistance
            h.spark = errorTracker.samples.suffix(150).map(\.distance)
        }
        if h != hud { hud = h }
        if h.level == .alert && lastLevel != .alert && settings.hapticsEnabled && now - lastHaptic > 1 {
            haptics.notificationOccurred(.warning)
            lastHaptic = now
        }
        lastLevel = h.level

        if isRecording { recordingElapsed = recorder.elapsed }
        if tickCount % 30 == 0 { latencyMs = nt.currentRoundTripMillis }
    }

    func updateRobotLabel(_ p: CGPoint?) {
        if let p, let old = robotLabel, abs(p.x - old.x) < 2, abs(p.y - old.y) < 2 { return }
        if p == nil && robotLabel == nil { return }
        robotLabel = p
    }

    // MARK: Robot models

    func refreshRobotModels() {
        robotModels = RobotModelStore.list()
    }

    func reloadRobotModel() {
        modelLoadToken += 1
        let token = modelLoadToken
        let s = settings
        if s.robotModelID == RobotModelStore.builtinID || !RobotModelStore.exists(s.robotModelID) {
            robotAsset = RobotModelStore.builtin(length: s.robotLength, width: s.robotWidth, height: s.robotHeight)
            robotAssetVersion += 1
            isLoadingModel = false
            return
        }
        isLoadingModel = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try RobotModelStore.load(id: s.robotModelID) }
            DispatchQueue.main.async {
                guard token == self.modelLoadToken else { return }
                self.isLoadingModel = false
                switch result {
                case .success(let asset):
                    self.robotAsset = asset
                    self.showToast("Loaded \(asset.config.name) (\(asset.triangleCount.formatted()) triangles)")
                case .failure(let error):
                    self.robotAsset = RobotModelStore.builtin(length: s.robotLength, width: s.robotWidth, height: s.robotHeight)
                    self.showToast("Couldn't load the robot model: \(error.localizedDescription)")
                }
                self.robotAssetVersion += 1
            }
        }
    }

    func importRobotModel(from url: URL) {
        do {
            let id = try RobotModelStore.importItem(at: url)
            refreshRobotModels()
            settings.robotModelID = id
            if settings.robotModelID == id { reloadRobotModel() }
        } catch {
            showToast("Couldn't import: \(error.localizedDescription)")
        }
    }

    func deleteRobotModel(_ id: String) {
        RobotModelStore.delete(id: id)
        if settings.robotModelID == id { settings.robotModelID = RobotModelStore.builtinID }
        refreshRobotModels()
    }

    func updateRobotModelConfig(_ id: String, _ change: (inout RobotModelConfig) -> Void) {
        var config = RobotModelStore.config(id: id)
        change(&config)
        RobotModelStore.save(config: config, id: id)
        refreshRobotModels()
        if settings.robotModelID == id { reloadRobotModel() }
    }

    /// Top of the robot model, for placing the floating label.
    var robotTopZ: Double {
        if let z = robotAsset?.base.bounds?.max.z { return Double(z) }
        return settings.robotHeight
    }

    // MARK: Toasts

    func showToast(_ text: String) {
        toast = text
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    var connectionLabel: String {
        if demoMode { return "Demo" }
        if replay != nil { return "Replay" }
        switch connection {
        case .connected(let h): return "Robot \(h)"
        case .connecting: return settings.serverHost == nil ? "Set team #" : "Connecting…"
        case .disconnected: return settings.serverHost == nil ? "Set team #" : "Offline"
        }
    }
}
