import GalaxiaCore
import SwiftUI
import UniformTypeIdentifiers

/// Pick, import and adjust 3D robot models.
struct RobotModelsView: View {
    @EnvironmentObject var model: AppModel
    @State private var importing = false

    private static let glb = UTType(filenameExtension: "glb") ?? .data

    var body: some View {
        List {
            Section {
                modelRow(id: RobotModelStore.builtinID, name: "Galaxia swerve bot (built-in)",
                         detail: "Sized from your robot dimensions")
                ForEach(model.robotModels) { info in
                    modelRow(id: info.id, name: info.name,
                             detail: "\(info.componentCount) moving part\(info.componentCount == 1 ? "" : "s") · "
                                + ByteCountFormatter.string(fromByteCount: Int64(info.bytes), countStyle: .file))
                        .swipeActions {
                            Button("Delete", role: .destructive) { model.deleteRobotModel(info.id) }
                        }
                }
                if model.isLoadingModel {
                    HStack { ProgressView(); Text("Loading model…").foregroundStyle(.secondary) }
                }
            } header: {
                Text("Models")
            }

            Section {
                Button { importing = true } label: { Label("Import robot model…", systemImage: "square.and.arrow.down") }
            } footer: {
                Text("""
                Pick an AdvantageScope robot folder (the one with config.json and model.glb, plus model_0.glb, model_1.glb… for moving parts), \
                or a single .glb file. Copy it to the Files app first, for example with AirDrop or iCloud Drive. \
                Big CAD exports work best simplified to under about 500k triangles.
                """)
            }

            if model.settings.robotModelID != RobotModelStore.builtinID, let asset = model.robotAsset {
                Section {
                    NavigationLink { ModelAdjustView(id: model.settings.robotModelID) } label: {
                        Label("Adjust orientation and position", systemImage: "rotate.3d")
                    }
                    LabeledContent("Triangles", value: asset.triangleCount.formatted())
                    LabeledContent("Moving parts", value: "\(asset.components.count)")
                } header: {
                    Text(asset.config.name)
                } footer: {
                    if !asset.components.isEmpty {
                        Text("Moving parts follow a Pose3d[] topic (one robot-relative pose per part), set under Settings → Data → Mechanism component poses.")
                    }
                }
            }
        }
        .navigationTitle("3D robot model")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder, Self.glb]) { result in
            if case .success(let url) = result { model.importRobotModel(from: url) }
        }
        .onAppear { model.refreshRobotModels() }
    }

    func modelRow(id: String, name: String, detail: String) -> some View {
        Button {
            model.settings.robotModelID = id
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.settings.robotModelID == id { Image(systemName: "checkmark").foregroundStyle(.cyan) }
            }
        }
    }
}

/// Quick fixes for a model that comes in sideways or floating: 90° turns and offsets,
/// saved to the model's config.json (same format as AdvantageScope).
struct ModelAdjustView: View {
    @EnvironmentObject var model: AppModel
    let id: String
    @State private var config = RobotModelConfig(name: "")

    var body: some View {
        List {
            Section {
                ForEach(["x", "y", "z"], id: \.self) { axis in
                    HStack {
                        Text("Turn about \(axis.uppercased())")
                        Spacer()
                        Button("−90°") { apply { $0.rotate(axis: axis, degrees: -90) } }.buttonStyle(.bordered)
                        Button("+90°") { apply { $0.rotate(axis: axis, degrees: 90) } }.buttonStyle(.bordered)
                    }
                }
            } header: {
                Text("Rotation")
            } footer: {
                Text("Goal: the front of the robot points along the field's +x (the red axis at the origin) and the wheels sit on the floor. Current: "
                     + (config.rotations.isEmpty ? "none" : config.rotations.map { "\($0.axis) \(Int($0.degrees))°" }.joined(separator: ", ")))
            }
            Section("Position offset") {
                offsetRow("Forward (x)", index: 0)
                offsetRow("Left (y)", index: 1)
                offsetRow("Up (z)", index: 2)
            }
            Section {
                Button("Reset to defaults", role: .destructive) {
                    apply { c in
                        let name = c.name
                        let comps = c.components
                        c = RobotModelConfig.defaultFor(name: name)
                        c.components = comps
                    }
                }
            }
        }
        .navigationTitle("Adjust model")
        .onAppear { config = RobotModelStore.config(id: id) }
    }

    func offsetRow(_ title: String, index: Int) -> some View {
        let value = config.position.count == 3 ? config.position[index] : 0
        return Stepper {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%+.1f cm", value * 100)).foregroundStyle(.secondary).monospacedDigit()
            }
        } onIncrement: {
            apply { $0.setPosition(index, value + 0.01) }
        } onDecrement: {
            apply { $0.setPosition(index, value - 0.01) }
        }
    }

    func apply(_ change: @escaping (inout RobotModelConfig) -> Void) {
        model.updateRobotModelConfig(id, change)
        config = RobotModelStore.config(id: id)
    }
}

extension RobotModelConfig {
    mutating func setPosition(_ i: Int, _ v: Double) {
        if position.count != 3 { position = [0, 0, 0] }
        position[i] = (v * 1000).rounded() / 1000
    }
}
