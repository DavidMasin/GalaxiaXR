import GalaxiaCore
import SwiftUI
import simd

struct StatusBar: View {
    @EnvironmentObject var model: AppModel
    @Binding var sheet: Sheet?

    var body: some View {
        HStack(spacing: 8) {
            Button { sheet = .settings } label: {
                Pill(icon: connectionIcon, text: model.connectionLabel, color: connectionColor)
            }
            if model.robotMode.raw != nil {
                Pill(icon: model.robotMode.enabled ? "bolt.fill" : "pause.fill", text: model.robotMode.label,
                     color: model.robotMode.eStop ? .red : (model.robotMode.enabled ? .green : .gray))
            }
            Spacer(minLength: 0)
            Button { sheet = .alignment } label: {
                Pill(icon: alignIcon, text: alignText, color: alignColor)
            }
            if model.isRecording {
                Pill(icon: "record.circle.fill", text: String(format: "%.0fs", model.recordingElapsed), color: .red)
            }
        }
        .buttonStyle(.plain)
    }

    var connectionIcon: String {
        if model.demoMode { return "sparkles" }
        if model.replay != nil { return "play.rectangle.fill" }
        return model.connection.isConnected ? "antenna.radiowaves.left.and.right" : "wifi.slash"
    }

    var connectionColor: Color {
        if model.demoMode || model.replay != nil { return .purple }
        return model.connection.isConnected ? .green : .orange
    }

    var alignIcon: String {
        if model.placementMode != .tags { return model.placementMode == .tabletop ? "cube" : "hand.point.up.left" }
        return model.alignmentLocked ? "lock.fill" : "viewfinder"
    }

    var alignText: String {
        if model.placementMode != .tags { return model.manualTransform == nil ? "Tap the floor" : model.placementMode.title }
        guard let a = model.alignment else { return "Find tags" }
        return "\(a.inlierCount) tag\(a.inlierCount == 1 ? "" : "s") · ±\(Units.cm(a.estimatedAccuracy))"
    }

    var alignColor: Color {
        if model.placementMode != .tags { return .purple }
        switch model.alignment?.quality ?? .none {
        case .none: return .gray
        case .weak: return .orange
        case .good: return .green
        case .excellent: return .mint
        }
    }
}

struct Pill: View {
    var icon: String
    var text: String
    var color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text).lineLimit(1)
        }
        .font(.footnote.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

struct AlignmentHint: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if model.placementMode == .tags && model.alignment == nil {
                hint(icon: "qrcode.viewfinder", title: "Point the camera at an AprilTag",
                     detail: "Walk around and look at a few tags. More tags, further apart, gives a better fit.")
            } else if model.placementMode == .tags, let a = model.alignment, a.quality == .weak, !model.alignmentLocked {
                hint(icon: "arrow.left.and.right", title: "Look at another tag",
                     detail: "A second tag a few meters away locks in the field's rotation.")
            } else if model.placementMode != .tags && model.manualTransform == nil {
                hint(icon: "hand.tap", title: "Tap the floor to place the field",
                     detail: "Pinch to resize and twist to rotate.")
            }
        }
    }

    func hint(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct ToolBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack {
            Image(systemName: model.tool == .measure ? "ruler" : "scope")
            Text(text).font(.footnote)
            Spacer()
            Button("Done") { model.tool = .none }.font(.footnote.weight(.semibold))
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    var text: String {
        let pts = model.measurePoints
        switch model.tool {
        case .measure:
            if pts.count == 2 {
                let d = simd_distance(pts[0], pts[1])
                return "\(Units.distance(d))   Δx \(Units.distance(abs(pts[1].x - pts[0].x)))  Δy \(Units.distance(abs(pts[1].y - pts[0].y)))"
            }
            if let p = pts.first { return String(format: "(%.2f, %.2f) m. Tap a second point.", p.x, p.y) }
            return "Tap the floor to get field coordinates, tap again to measure."
        case .sendTarget:
            if let p = pts.first { return String(format: "Sent (%.2f, %.2f). Tap again to move it.", p.x, p.y) }
            return "Tap the floor to publish a target pose to \(model.settings.tapTargetTopic)."
        case .none:
            return ""
        }
    }
}

struct ErrorCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let h = model.hud
        VStack(alignment: .leading, spacing: 8) {
            if let e = h.error {
                HStack(alignment: .firstTextBaseline) {
                    Text(Units.distance(e.distance))
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(h.level.color)
                    Text(Units.degrees(e.heading))
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("RMS \(Units.cm(h.rms))")
                        Text("max \(Units.cm(h.maxDistance))")
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                HStack(spacing: 14) {
                    Label(String(format: "%+.1f cm fwd", h.forward * 100), systemImage: "arrow.up")
                    Label(String(format: "%+.1f cm left", h.left * 100), systemImage: "arrow.left")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                Sparkline(values: h.spark, threshold: model.settings.errorThreshold)
                    .frame(height: 34)
            } else {
                Text(h.hasActual ? "Robot pose received. Waiting for a target pose…" : "Target received. Waiting for the robot pose…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct Sparkline: View {
    var values: [Double]
    var threshold: Double

    var body: some View {
        GeometryReader { geo in
            let maxV = max(values.max() ?? 0, threshold * 1.2, 0.05)
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Path { p in
                    let y = h - CGFloat(threshold / maxV) * h
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: w, y: y))
                }
                .stroke(Color.red.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Path { p in
                    guard values.count > 1 else { return }
                    for (i, v) in values.enumerated() {
                        let pt = CGPoint(x: w * CGFloat(i) / CGFloat(values.count - 1), y: h - CGFloat(v / maxV) * h)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                }
                .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
        }
    }
}

struct BottomToolbar: View {
    @EnvironmentObject var model: AppModel
    @Binding var sheet: Sheet?

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                Section("Placement") {
                    Picker("Placement", selection: $model.placementMode) {
                        ForEach(PlacementMode.allCases) { Text($0.title).tag($0) }
                    }
                }
                if model.placementMode == .tags {
                    Button(model.alignmentLocked ? "Unlock (keep refining)" : "Lock field in place",
                           systemImage: model.alignmentLocked ? "lock.open" : "lock") { model.toggleLock() }
                }
                Button("Start alignment over", systemImage: "arrow.counterclockwise") { model.resetAlignment() }
                Button("Alignment details", systemImage: "list.bullet.rectangle") { sheet = .alignment }
            } label: {
                ToolbarIcon(icon: "viewfinder", title: "Align")
            }

            ToolbarButton(icon: "ruler", title: "Measure", active: model.tool == .measure) {
                model.tool = model.tool == .measure ? .none : .measure
            }
            ToolbarButton(icon: "scope", title: "Send", active: model.tool == .sendTarget) {
                model.tool = model.tool == .sendTarget ? .none : .sendTarget
            }
            ToolbarButton(icon: model.isRecording ? "stop.circle.fill" : "record.circle", title: model.isRecording ? "Stop" : "Record",
                          active: model.isRecording) {
                model.isRecording ? model.stopRecording() : model.startRecording()
            }

            Menu {
                Toggle("Field outline", isOn: $model.settings.layers.fieldOutline)
                Toggle("1 m grid", isOn: $model.settings.layers.grid)
                Toggle("AprilTags", isOn: $model.settings.layers.tags)
                Toggle("Robot", isOn: $model.settings.layers.robot)
                Toggle("Target ghost", isOn: $model.settings.layers.ghost)
                Toggle("Error line", isOn: $model.settings.layers.errorLine)
                Toggle("Planned path", isOn: $model.settings.layers.plannedPath)
                Toggle("Driven trail", isOn: $model.settings.layers.trail)
                Toggle("Extra topics", isOn: $model.settings.layers.extras)
                if model.hasLiDAR { Toggle("Hide behind real objects", isOn: $model.settings.layers.occlusion) }
                Divider()
                Button(model.isScreenRecording ? "Stop screen recording" : "Record screen",
                       systemImage: model.isScreenRecording ? "stop.circle" : "video") { toggleScreenRecording() }
                Button("Sessions", systemImage: "film.stack") { sheet = .recordings }
                Toggle("Demo robot", isOn: $model.demoMode)
            } label: {
                ToolbarIcon(icon: "square.3.layers.3d", title: "More")
            }

            ToolbarButton(icon: "gearshape", title: "Settings", active: false) { sheet = .settings }
        }
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    func toggleScreenRecording() {
        if model.isScreenRecording {
            ScreenRecorder.shared.stop { model.isScreenRecording = false }
        } else {
            ScreenRecorder.shared.start { ok in
                model.isScreenRecording = ok
                if !ok { model.showToast("Screen recording isn't available right now.") }
            }
        }
    }
}

struct ToolbarIcon: View {
    var icon: String
    var title: String
    var active = false

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold))
            Text(title).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(active ? Color.cyan : Color.primary)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
}

struct ToolbarButton: View {
    var icon: String
    var title: String
    var active: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) { ToolbarIcon(icon: icon, title: title, active: active) }
            .buttonStyle(.plain)
    }
}

struct ReplayBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let r = model.replay {
            VStack(spacing: 8) {
                HStack {
                    Text(r.file.name).font(.footnote.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Text(String(format: "%.1f / %.1f s", r.time, r.duration)).font(.caption.monospacedDigit())
                }
                Slider(value: Binding(get: { r.time }, set: { model.seekReplay(to: $0) }), in: 0...max(r.duration, 0.1))
                HStack(spacing: 18) {
                    Button { model.seekReplay(to: r.time - 5) } label: { Image(systemName: "gobackward.5") }
                    Button { model.setReplayPlaying(!r.playing) } label: {
                        Image(systemName: r.playing ? "pause.fill" : "play.fill").font(.title2)
                    }
                    Button { model.seekReplay(to: r.time + 5) } label: { Image(systemName: "goforward.5") }
                    Picker("Speed", selection: Binding(get: { r.speed }, set: { model.setReplaySpeed($0) })) {
                        Text("0.25×").tag(0.25)
                        Text("0.5×").tag(0.5)
                        Text("1×").tag(1.0)
                        Text("2×").tag(2.0)
                    }
                    .pickerStyle(.segmented)
                    Button { model.stopReplay() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                }
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}
