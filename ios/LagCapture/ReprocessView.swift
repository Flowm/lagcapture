import LagCaptureCore
import SwiftUI

struct ReprocessView: View {
    let run: TestRun
    let library: RunLibrary
    @State private var settings: DetectionSettings
    @State private var minimumRest: TimingInput
    @State private var minimumHold: TimingInput
    @State private var maximumHold: TimingInput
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
        _minimumRest = State(initialValue: TimingInput(run.analysis.settings.minimumRest))
        _minimumHold = State(initialValue: TimingInput(run.analysis.settings.minimumHold))
        _maximumHold = State(initialValue: TimingInput(run.analysis.settings.maximumHold))
    }

    private var validatedSettings: DetectionSettings? {
        guard minimumRest.isValid, minimumHold.isValid, maximumHold.isValid,
            let rest = minimumRest.value, let lower = minimumHold.value, let upper = maximumHold.value,
            lower > 0, upper >= lower else { return nil }
        var result = settings
        result.minimumRest = rest
        result.minimumHold = lower
        result.maximumHold = upper
        return result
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
                    limit("Minimum Rest", $minimumRest.text)
                    limit("Minimum Hold", $minimumHold.text)
                    limit("Maximum Hold", $maximumHold.text)
                    if validatedSettings == nil {
                        Text("Enter a rest of zero or more seconds. Both holds must be positive, with the maximum at least as long as the minimum.")
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Button("Reprocess", role: .destructive) { confirming = true }
                        .disabled(movie == nil || search.searching || validatedSettings == nil)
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
                    guard let settings = validatedSettings else { return }
                    dismiss()
                    library.reprocess(run, settings: settings, regions: regions)
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func limit(_ title: String, _ value: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: value).keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing).frame(width: 74)
                .accessibilityLabel("\(title) in seconds")
                .accessibilityIdentifier(title)
            Text("s")
        }
    }
}
