import GalaxiaCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var ignoredText = ""

    var body: some View {
        NavigationStack {
            Form {
                connectionSection
                topicsSection
                fieldSection
                robotSection
                alertsSection
                aboutSection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { model.importLayout(from: url) }
            }
            .onAppear { ignoredText = model.settings.ignoredTagIDs.map(String.init).joined(separator: ", ") }
        }
    }

    private var connectionSection: some View {
        Section {
            Picker("Connect by", selection: $model.settings.serverMode) {
                Text("Team number").tag(GalaxiaSettings.ServerMode.team)
                Text("Address").tag(GalaxiaSettings.ServerMode.address)
            }
            .pickerStyle(.segmented)
            if model.settings.serverMode == .team {
                HStack {
                    Text("Team")
                    Spacer()
                    TextField("e.g. 6328", value: $model.settings.teamNumber, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
            } else {
                HStack {
                    Text("Host")
                    Spacer()
                    TextField("10.TE.AM.2 or laptop IP", text: $model.settings.address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                }
            }
            HStack {
                Text("Status")
                Spacer()
                Text(statusText).foregroundStyle(.secondary)
            }
            if let ms = model.latencyMs, model.connection.isConnected {
                HStack {
                    Text("Round trip")
                    Spacer()
                    Text(String(format: "%.0f ms", ms)).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Robot connection")
        } footer: {
            Text("Connects straight to NetworkTables on port \(model.settings.port). Join the robot's Wi-Fi, or use your laptop's IP to watch a simulator.")
        }
    }

    private var statusText: String {
        switch model.connection {
        case .connected(let h): return "Connected to \(h)"
        case .connecting(let h): return h.isEmpty ? "Connecting…" : "Trying \(h)…"
        case .disconnected: return model.settings.serverHost == nil ? "Not set up" : "Disconnected"
        }
    }

    private var topicsSection: some View {
        Section {
            NavigationLink { TopicPicker(title: "Robot pose", selection: $model.settings.actualTopic) } label: {
                TopicRow(title: "Robot pose (actual)", topic: model.settings.actualTopic)
            }
            NavigationLink { TopicPicker(title: "Target pose", selection: $model.settings.targetTopic) } label: {
                TopicRow(title: "Target pose", topic: model.settings.targetTopic)
            }
            NavigationLink { TopicPicker(title: "Planned path", selection: $model.settings.pathTopic) } label: {
                TopicRow(title: "Planned path", topic: model.settings.pathTopic)
            }
            NavigationLink { TopicPicker(title: "Component poses", selection: $model.settings.componentsTopic) } label: {
                TopicRow(title: "Mechanism component poses", topic: model.settings.componentsTopic)
            }
            NavigationLink { ExtraTopicsView() } label: {
                HStack {
                    Text("Extra topics")
                    Spacer()
                    Text("\(model.settings.extraTopics.count)").foregroundStyle(.secondary)
                }
            }
            Toggle("double[] angles in degrees", isOn: $model.settings.doubleArrayDegrees)
            HStack {
                Text("Tap target topic")
                Spacer()
                TextField("", text: $model.settings.tapTargetTopic)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
                    .font(.footnote.monospaced())
            }
        } header: {
            Text("Data")
        } footer: {
            Text("Works with WPILib Pose2d / Pose3d structs (AdvantageKit, PathPlanner, Choreo) and older double[] poses. The Send tool publishes a struct:Pose2d to the tap target topic.")
        }
    }

    private var fieldSection: some View {
        Section {
            Picker("Layout", selection: $model.settings.layoutID) {
                ForEach(FieldLayout.builtIns) { Text($0.title).tag($0.id) }
                if FileManager.default.fileExists(atPath: AppModel.customLayoutURL.path) {
                    Text("Custom (imported)").tag("custom")
                }
            }
            Button("Import layout JSON…") { importing = true }
            Stepper(value: $model.settings.tagSizeMeters, in: 0.05...0.4, step: 0.0005) {
                HStack {
                    Text("Tag size")
                    Spacer()
                    Text(String(format: "%.2f in", Units.inches(model.settings.tagSizeMeters))).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Ignore tags")
                Spacer()
                TextField("e.g. 13, 14", text: $ignoredText)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
                    .onSubmit(saveIgnored)
                    .onChange(of: ignoredText) { _, _ in saveIgnored() }
            }
            Stepper(value: $model.settings.maxTagDistance, in: 2...10, step: 0.5) {
                HStack {
                    Text("Max tag distance")
                    Spacer()
                    Text(String(format: "%.1f m", model.settings.maxTagDistance)).foregroundStyle(.secondary)
                }
            }
            if model.hasLiDAR { Toggle("Sharpen with LiDAR", isOn: $model.settings.lidarRefinement) }
            Toggle("Keep refining while viewing", isOn: $model.settings.continuousAlignment)
        } header: {
            Text("Field & AprilTags")
        } footer: {
            Text("FRC tags are 6.5 in (0.1651 m). Ignore a tag that's missing or moved on your practice field.")
        }
    }

    private func saveIgnored() {
        let ids = ignoredText.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        if ids != model.settings.ignoredTagIDs { model.settings.ignoredTagIDs = ids }
    }

    private var robotSection: some View {
        Section {
            NavigationLink { RobotModelsView() } label: {
                HStack {
                    Text("3D model")
                    Spacer()
                    Text(model.settings.robotModelID == RobotModelStore.builtinID ? "Built-in" : (model.robotAsset?.config.name ?? model.settings.robotModelID))
                        .foregroundStyle(.secondary)
                }
            }
            if model.settings.robotModelID == RobotModelStore.builtinID {
                InchStepper(title: "Length", meters: $model.settings.robotLength)
                InchStepper(title: "Width", meters: $model.settings.robotWidth)
                InchStepper(title: "Height", meters: $model.settings.robotHeight)
            }
        } header: {
            Text("Robot")
        } footer: {
            Text("Use the built-in swerve bot sized to your robot (with bumpers), or import your team's model in AdvantageScope's format.")
        }
    }

    private var alertsSection: some View {
        Section {
            Stepper(value: $model.settings.errorThreshold, in: 0.02...1, step: 0.01) {
                HStack {
                    Text("Position limit")
                    Spacer()
                    Text(Units.cm(model.settings.errorThreshold)).foregroundStyle(.secondary)
                }
            }
            Stepper(value: $model.settings.headingThresholdDegrees, in: 1...45, step: 1) {
                HStack {
                    Text("Heading limit")
                    Spacer()
                    Text(String(format: "%.0f°", model.settings.headingThresholdDegrees)).foregroundStyle(.secondary)
                }
            }
            Toggle("Vibrate when over the limit", isOn: $model.settings.hapticsEnabled)
            Stepper(value: $model.settings.trailSeconds, in: 2...60, step: 1) {
                HStack {
                    Text("Trail length")
                    Spacer()
                    Text(String(format: "%.0f s", model.settings.trailSeconds)).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Alerts & display")
        }
    }

    private var aboutSection: some View {
        Section {
            Toggle("Demo robot (no robot needed)", isOn: $model.demoMode)
        } footer: {
            Text("GalaxiaXR \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
        }
    }
}

struct TopicRow: View {
    var title: String
    var topic: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(topic.isEmpty ? "Off" : topic).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct InchStepper: View {
    var title: String
    @Binding var meters: Double

    var body: some View {
        Stepper(value: Binding(get: { Units.inches(meters) }, set: { meters = Units.meters(inches: $0) }), in: 6...80, step: 0.5) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.1f in", Units.inches(meters))).foregroundStyle(.secondary)
            }
        }
    }
}

/// Pick a topic from what the robot is publishing (pose-compatible types first), or type one.
struct TopicPicker: View {
    @EnvironmentObject var model: AppModel
    var title: String
    @Binding var selection: String
    @State private var search = ""
    @State private var custom = ""

    var body: some View {
        List {
            Section("Type a topic") {
                HStack {
                    TextField("/AdvantageKit/RealOutputs/...", text: $custom)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    Button("Use") { selection = custom }.disabled(custom.isEmpty)
                }
                Button("Turn off", role: .destructive) { selection = "" }
            }
            Section {
                if model.topics.isEmpty {
                    Text(model.connection.isConnected ? "No topics yet." : "Connect to the robot to browse its topics.")
                        .foregroundStyle(.secondary)
                }
                ForEach(filtered) { t in
                    Button {
                        selection = t.name
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.name).font(.footnote.monospaced()).foregroundStyle(.primary)
                                Text(t.type).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if t.name == selection { Image(systemName: "checkmark").foregroundStyle(.cyan) }
                        }
                    }
                }
            } header: {
                Text("Pose topics on the robot")
            }
        }
        .searchable(text: $search)
        .navigationTitle(title)
        .onAppear { custom = selection }
    }

    var filtered: [NT4Topic] {
        model.topics
            .filter { PoseCodec.isPoseType($0.type) }
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }
}

struct ExtraTopicsView: View {
    @EnvironmentObject var model: AppModel
    @State private var newTopic = ""
    private let colors = ["#FFB020", "#FF5AD2", "#7CFF6B", "#FFFFFF", "#FF7A45", "#4DD8FF"]

    var body: some View {
        List {
            Section {
                ForEach($model.settings.extraTopics) { $t in
                    HStack {
                        Circle().fill(Color(hex: t.color)).frame(width: 14, height: 14)
                        VStack(alignment: .leading) {
                            TextField("Label", text: $t.label)
                            Text(t.topic).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu {
                            ForEach(colors, id: \.self) { c in Button(c) { t.color = c } }
                        } label: { Image(systemName: "paintpalette") }
                    }
                }
                .onDelete { model.settings.extraTopics.remove(atOffsets: $0) }
            } footer: {
                Text("Show more poses on the field: vision estimates, other robots, game pieces, auto start points.")
            }
            Section("Add") {
                HStack {
                    TextField("/AdvantageKit/RealOutputs/Vision/...", text: $newTopic)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                    Button("Add") { add(newTopic) }.disabled(newTopic.isEmpty)
                }
                ForEach(model.topics.filter { PoseCodec.isPoseType($0.type) && !model.settings.subscribedTopics.contains($0.name) }) { t in
                    Button { add(t.name) } label: {
                        Text(t.name).font(.footnote.monospaced())
                    }
                }
            }
        }
        .navigationTitle("Extra topics")
    }

    func add(_ topic: String) {
        let label = topic.split(separator: "/").last.map(String.init) ?? topic
        model.settings.extraTopics.append(ExtraTopic(topic: topic, label: label,
                                                     color: colors[model.settings.extraTopics.count % colors.count]))
        newTopic = ""
    }
}
