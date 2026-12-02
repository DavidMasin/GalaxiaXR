import GalaxiaCore
import SwiftUI

struct RecordingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        model.isRecording ? model.stopRecording() : model.startRecording()
                    } label: {
                        Label(model.isRecording ? "Stop recording" : "Start recording",
                              systemImage: model.isRecording ? "stop.circle.fill" : "record.circle")
                    }
                } footer: {
                    Text("A session saves every robot, target and path update so you can replay it on the field later and scrub through it.")
                }

                Section("Saved sessions") {
                    if model.recordings.isEmpty {
                        Text("No sessions yet.").foregroundStyle(.secondary)
                    }
                    ForEach(model.recordings) { file in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.name).font(.subheadline)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(file.bytes), countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                model.startReplay(file)
                                dismiss()
                            } label: {
                                Image(systemName: "play.circle.fill").font(.title2)
                            }
                            .buttonStyle(.borderless)
                            Menu {
                                ShareLink(item: file.url) { Label("Share session (.json)", systemImage: "square.and.arrow.up") }
                                if let csv = model.csvURL(for: file) {
                                    ShareLink(item: csv) { Label("Export error table (.csv)", systemImage: "tablecells") }
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) { model.delete(file) }
                            } label: {
                                Image(systemName: "ellipsis.circle").font(.title2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { model.refreshRecordings() }
        }
    }
}
