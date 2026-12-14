import LagCaptureCore
import SwiftUI

struct ReprocessView: View {
    let run: TestRun
    let library: RunLibrary
    @State private var settings: DetectionSettings
    @State private var regions: FrameRegions
    @State private var movie: URL?
    @State private var image: CGImage?
    @State private var problem: String?
    @State private var confirming = false
    @State private var search = RegionSearch()
    @Environment(\.dismiss) private var dismiss

    init(run: TestRun, library: RunLibrary) {
        self.run = run
        self.library = library
        _regions = State(initialValue: run.analysis.regions)
        _settings = State(initialValue: run.analysis.settings)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem { Text(problem).foregroundStyle(.red) }
                NavigationLink("Place regions") {
                    Form {
                        if let movie {
                            RecordingPlacement(info: run.recording, url: movie, regions: $regions, image: $image, search: search)
                        } else {
                            ProgressView()
                        }
                    }.navigationTitle("Place regions")
                }
                .disabled(movie == nil)
                DetectionControls(settings: $settings)
                Section("Timing") {
                    Picker("Time Scale", selection: $settings.timeScale) {
                        Text("Original · 1×").tag(1.0)
                        Text("4× slowdown · 0.25×").tag(0.25)
                        Text("8× slowdown · 0.125×").tag(0.125)
                    }
                    limit("Minimum Rest", $settings.minimumRest)
                    limit("Minimum Hold", $settings.minimumHold)
                    limit("Maximum Hold", $settings.maximumHold)
                }
                Section {
                    Button("Reprocess", role: .destructive) { confirming = true }
                        .disabled(
                            movie == nil || search.searching || settings.minimumRest < 0 || settings.minimumHold <= 0
                                || settings.maximumHold < settings.minimumHold)
                } footer: {
                    Text(
                        "The saved Analysis and its \(run.corrections.count) Corrections will be replaced only if Reprocess finishes."
                    )
                }
            }
            .task {
                do { movie = try await library.store.movie(for: run) } catch { problem = error.localizedDescription }
            }
            .navigationTitle("Detection Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("Replace Analysis and discard all Corrections?", isPresented: $confirming) {
                Button("Replace Analysis", role: .destructive) {
                    dismiss()
                    library.reprocess(run, settings: settings, regions: regions)
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func limit(_ title: String, _ value: Binding<Double>) -> some View {
        LabeledContent(title) {
            TextField(title, value: value, format: .number).keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing).frame(width: 74)
            Text("s")
        }
    }
}
