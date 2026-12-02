import GalaxiaCore
import SwiftUI

/// How good the field fit is, per tag. Doubles as a practice-field survey: it shows which tags
/// are mounted away from the official layout and can export what the phone measured.
struct AlignmentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let a = model.alignment {
                    Section {
                        row("Quality", a.quality.label)
                        row("Tags used", "\(a.inlierCount) of \(a.tags.count) seen")
                        row("Fit error (RMS)", Units.cm(a.rmsResidual))
                        row("Tag spread", Units.distance(a.spread))
                        row("Status", model.alignmentLocked ? "Locked" : "Refining")
                    } footer: {
                        Text(advice(a))
                    }

                    Section {
                        ForEach(a.tags.sorted { $0.residual > $1.residual }) { t in
                            HStack {
                                Image(systemName: t.inlier ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(t.inlier ? .green : .orange)
                                Text("Tag \(t.id)").font(.body.monospacedDigit())
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("off by \(Units.cm(t.residual))").font(.subheadline.monospacedDigit())
                                    Text("\(t.sightings) sightings").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        Text("Tags")
                    } footer: {
                        Text("“Off by” is the gap between where the phone saw the tag and where the layout says it is. Orange tags disagree with the rest and are left out. On a practice field that usually means the tag is mounted in the wrong place.")
                    }

                    Section {
                        if let url = model.measuredSurveyURL {
                            ShareLink(item: url) { Label("Export measured tag layout", systemImage: "square.and.arrow.up") }
                        }
                        Button(model.alignmentLocked ? "Unlock" : "Lock field in place") { model.toggleLock() }
                        Button("Start over", role: .destructive) { model.resetAlignment() }
                    } footer: {
                        Text("The export is a WPILib layout JSON with the positions this phone measured. Use it to check your practice field, or load it in robot code.")
                    }
                } else {
                    Section {
                        Text(model.placementMode == .tags
                             ? "No tags seen yet. Point the camera at an AprilTag on the field."
                             : "The field is placed by hand right now. Switch placement to AprilTags in the Align menu.")
                    }
                }
            }
            .navigationTitle("Field alignment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    func advice(_ a: AlignmentResult) -> String {
        switch a.quality {
        case .none, .weak: return "Look at more tags, ideally on different walls a few meters apart."
        case .good: return "Good enough to drive with. Viewing tags farther apart makes it even tighter."
        case .excellent: return "Excellent. You can lock it so it stops adjusting."
        }
    }
}
