import GalaxiaCore
import SwiftUI

enum Sheet: String, Identifiable {
    case settings, alignment, recordings
    var id: String { rawValue }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var sheet: Sheet?

    var body: some View {
        ZStack {
            ARFieldView(model: model)
                .ignoresSafeArea()

            if let p = model.robotLabel, model.hud.hasActual, model.hud.hasTarget, let e = model.hud.error {
                RobotLabel(error: e, level: model.hud.level)
                    .position(p)
                    .allowsHitTesting(false)
            }

            VStack(spacing: 10) {
                StatusBar(sheet: $sheet)
                AlignmentHint()
                if let toast = model.toast {
                    Text(toast)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer()
                if model.tool != .none { ToolBanner() }
                if model.hud.hasActual || model.hud.hasTarget { ErrorCard() }
                if model.replay != nil { ReplayBar() } else { BottomToolbar(sheet: $sheet) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .animation(.easeInOut(duration: 0.25), value: model.toast)
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .settings: SettingsView()
            case .alignment: AlignmentView()
            case .recordings: RecordingsView()
            }
        }
    }
}

struct RobotLabel: View {
    var error: PoseError
    var level: ErrorLevel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
            Text(Units.distance(error.distance))
            Text(Units.degrees(error.heading)).foregroundStyle(.secondary)
        }
        .font(.subheadline.monospacedDigit().weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(level.color.opacity(0.85), in: Capsule())
        .foregroundStyle(.black)
    }
}

extension ErrorLevel {
    var color: Color {
        switch self {
        case .ok: return Color(red: 0.25, green: 0.9, blue: 0.45)
        case .warning: return Color(red: 1, green: 0.8, blue: 0.2)
        case .alert: return Color(red: 1, green: 0.35, blue: 0.3)
        }
    }
}
