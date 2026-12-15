import LagCaptureCore
import SwiftUI

struct ReviewView: View {
    let entry: LibraryEntry
    let library: RunLibrary
    @State private var editing = false
    @State private var settings = false
    @State private var deleting = false

    private var run: TestRun { entry.run }

    var body: some View {
        let analysis = run.analysis
        let summary = analysis.summary
        let metrics = ReviewMetrics(analysis: analysis, expectedLatency: run.details.expectedLatency)
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(run.displayTitle).font(.headline)
                    if run.details.isDemo == true {
                        Text("Simulated recording · \(run.recording.fps.formatted()) fps").foregroundStyle(.secondary)
                    }
                    if !run.details.description.isEmpty {
                        Text(run.details.description).foregroundStyle(.secondary)
                    }
                    Text(run.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let stats = summary.statistics {
                        Text(milliseconds(stats.median))
                            .font(.system(size: 44, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.lagoon).minimumScaleFactor(0.6)
                            .accessibilityIdentifier("Median latency")
                        Text(
                            "Median latency · estimated from actuation at \(analysis.settings.actuationPoint.formatted(.percent))"
                        )
                        .font(.subheadline)
                    } else {
                        Text("No included Measurements").font(.headline)
                    }
                }.padding(.vertical, 6)
                NavigationLink(value: Route.player(run.id)) {
                    Label("Frame review", systemImage: "film")
                }
            }
            if analysis.algorithmVersion != Analysis.currentVersion {
                Text("This run uses earlier timing rules. Reprocess to update the measurements.")
                    .foregroundStyle(.orange)
            }
            if let check = analysis.initialCheck {
                Section("Setup Check · Initial rest") {
                    ForEach(check.warnings, id: \.self) { Text($0).foregroundStyle(.orange) }
                    NoiseGuidance(
                        check: check, inputThreshold: analysis.regions.input.threshold(analysis.settings.inputThreshold),
                        responseThreshold: analysis.responseThreshold)
                    LabeledContent("Input noise", value: check.input.noise.formatted(.number.precision(.fractionLength(1))))
                    LabeledContent("Response noise", value: check.response.noise.formatted(.number.precision(.fractionLength(1))))
                }
            } else if analysis.regions.heightWarning(frameHeight: run.recording.height) {
                Text("The regions are at different heights. Rolling shutter may affect latency.")
                    .foregroundStyle(.orange)
            }
            if summary.responseWarning || analysis.unstableResponse || run.recording.fps < 60 {
                Section {
                    if summary.responseWarning {
                        Text("Early and Missed Responses exceed 5% of Presses. Statistics may be biased.")
                    }
                    if analysis.unstableResponse { Text("The Response Region changed during Rest.") }
                    if run.recording.fps < 60 { Text("Recording below 60 fps. Check timing accuracy.") }
                }.foregroundStyle(.orange)
            }
            if let stats = summary.statistics {
                Section("Latency") {
                    LabeledContent("P95", value: milliseconds(stats.p95))
                    LabeledContent(
                        "Min / max", value: "\(milliseconds(stats.minimum)) / \(milliseconds(stats.maximum))")
                    LabeledContent("Mean", value: milliseconds(stats.mean))
                    if let jitter = stats.jitter { LabeledContent("Jitter (σ)", value: milliseconds(jitter)) }
                    if let interval = metrics.typicalInterval {
                        LabeledContent(
                            "Typical interval",
                            value: "\(milliseconds(interval.lowerBound)) – \(milliseconds(interval.upperBound))")
                    }
                    if let clean = summary.unflagged {
                        LabeledContent("Unflagged median", value: milliseconds(clean.median))
                        LabeledContent("Unflagged P95", value: milliseconds(clean.p95))
                    }
                }
            }
            if let expected = run.details.expectedLatency {
                Section("Accuracy") {
                    LabeledContent("Expected Latency", value: milliseconds(expected))
                    if let bias = metrics.bias, let coverage = metrics.coverage, let worst = metrics.worstError {
                        LabeledContent("Bias", value: milliseconds(bias))
                        LabeledContent(
                            "Interval coverage", value: coverage.formatted(.percent.precision(.fractionLength(0...1))))
                        LabeledContent("Worst absolute error", value: milliseconds(worst))
                    }
                }
            }
            Section {
                LabeledContent("Measurements", value: summary.measurements.formatted())
                LabeledContent("Rejected Presses", value: summary.rejected.formatted())
                LabeledContent("Early Responses", value: summary.early.formatted())
                LabeledContent("Missed Responses", value: summary.missed.formatted())
                LabeledContent("Flagged Measurements", value: summary.flagged.formatted())
                if summary.excluded > 0 { LabeledContent("Excluded", value: summary.excluded.formatted()) }
            } header: {
                Text("Press Outcomes")
            } footer: {
                if summary.flagged > 0 {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(
                            "A flag marks a gap in the recorded frames between the start of a press and the screen response. This can make timing less precise."
                        )
                        Text(
                            "Latency statistics include flagged measurements unless you exclude them. The unflagged median and P95 always leave them out."
                        )
                        if summary.excluded > 0 {
                            Text("Excluding a measurement doesn’t change the flagged count.")
                        }
                    }
                }
            }
            if !analysis.presses.isEmpty {
                Section("Presses") {
                    ForEach(Array(analysis.presses.enumerated()), id: \.offset) { index, press in
                        DisclosureGroup {
                            NavigationLink("Review this press", value: Route.player(run.id, press: index))
                            if case .measurement(let measurement) = press.outcome, measurement.flagged {
                                frameGapDetails(interval: measurement.uncertainty, excluded: press.excluded)
                            }
                            if press.recoveredRest == true { Text("Scene changed. A new resting reference was used.") }
                            if press.noisyResponse == true { Text("Response changed before this press.") }
                            if let input = press.input { eventRow("Input", event: input) }
                            if let response = press.response { eventRow("Response", event: response) }
                            if press.manualInput != true { LabeledContent("Hold", value: milliseconds(press.hold)) }
                        } label: {
                            HStack {
                                LabeledContent("Press \(index + 1)", value: press.displayOutcome)
                                if press.noisyResponse == true || press.recoveredRest == true {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
            }
            if let capture = run.recording.liveCapture {
                Section("Setup Check · At capture") {
                    if capture.incomplete == true {
                        Text("Recovered interrupted capture. Final camera counters are unavailable.")
                            .foregroundStyle(.orange)
                    }
                    CaptureReadings(lock: capture.lock, check: capture.setup)
                    LabeledContent("Device", value: run.recording.device ?? "iPhone")
                    if capture.incomplete != true {
                        LabeledContent("Camera drops", value: capture.cameraDrops.formatted())
                        LabeledContent("Writer stalls", value: capture.writerStalls.formatted())
                        LabeledContent("Live Preview drops", value: capture.previewDrops.formatted())
                        LabeledContent("Slowest callback", value: milliseconds(capture.maxCallbackMS / 1000))
                    }
                }
            }
            Section("Recording") {
                LabeledContent("Algorithm", value: String(analysis.algorithmVersion))
                LabeledContent("Timing Source", value: run.recording.source.label)
                if analysis.settings.flickerCompensation { LabeledContent("Flicker reduction", value: "On") }
                LabeledContent("Time Scale", value: scaleText(analysis.settings.timeScale))
                if let date = run.recording.recordedAt { LabeledContent("Recorded", value: date.formatted()) }
                LabeledContent(
                    "Format", value: "\(run.recording.width) × \(run.recording.height) · \(run.recording.codec)")
                LabeledContent("Frame rate", value: "\(run.recording.fps.formatted()) fps")
                LabeledContent("Frames", value: analysis.frameCount.formatted())
                LabeledContent("Gaps", value: analysis.gapCount.formatted())
                LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
            }
            ReviewCharts(analysis: analysis) { index in
                library.path.append(.player(run.id, press: index))
            }
            Button("Delete Run", role: .destructive) { deleting = true }
        }
        .monospacedDigit()
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Edit") { editing = true }
                Button("Detection Settings", systemImage: "slider.horizontal.3") { settings = true }
                ExportButton(entries: [entry])
            }
        }
        .sheet(isPresented: $settings) { ReprocessView(run: run, library: library) }
        .sheet(isPresented: $editing) {
            DetailsSheet(details: run.details) { details in
                var edited = run
                edited.details = details
                try await library.save(edited)
            }
        }
        .confirmationDialog("Delete this run and its Recording?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Run", role: .destructive) { library.delete([run.id]) }
        }
    }

    private func frameGapDetails(interval: ClosedRange<Double>, excluded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Flagged for a frame gap").font(.headline)
            Text(
                "Two frames in the recording were more than 1.5 times the expected interval apart. This can make timing less precise."
            )
            Text(
                "Based on the surrounding frames, latency could be between \(milliseconds(interval.lowerBound)) and \(milliseconds(interval.upperBound))."
            )
            Text(excluded ? "Excluded from latency statistics." : "Included in latency statistics.")
                .fontWeight(.medium)
        }
        .font(.subheadline)
    }

    private func eventRow(_ name: String, event: Event) -> some View {
        LabeledContent {
            Text(milliseconds(event.time)).accessibilityIdentifier("\(name) Event time")
        } label: {
            Text("\(name) · frame \(event.frame)")
        }
    }

}

extension Press {
    var displayOutcome: String {
        return switch outcome {
        case .measurement(let measurement):
            (excluded ? "Excluded" : milliseconds(measurement.latency)) + (measurement.flagged ? " · flagged" : "")
        case .earlyResponse: "Early Response"
        case .missedResponse: "Missed Response"
        case .rejected(let reason): reason.rawValue
        }
    }
}

private struct CaptureReadings: View {
    let lock: CameraLock
    let check: SetupCheck?

    var body: some View {
        if let check {
            ForEach(check.warnings, id: \.self) { warning in
                Label {
                    Text(warning).font(.subheadline)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        } else {
            Text("No resting samples available.")
        }
        DisclosureGroup("Camera lock · \(milliseconds(lock.exposureSeconds))") {
            LabeledContent("ISO", value: lock.iso.formatted())
            if let aperture = lock.lensAperture { LabeledContent("Aperture", value: "ƒ/\(aperture.formatted())") }
            LabeledContent("Lens position", value: lock.lensPosition.formatted())
            LabeledContent(
                "White balance (RGB)",
                value: [lock.redGain, lock.greenGain, lock.blueGain]
                    .map { $0.formatted(.number.precision(.fractionLength(2))) }.joined(separator: " / "))
            if let check {
                readings("Input", check.input)
                readings("Response", check.response)
            }
        }
    }

    private func readings(_ name: String, _ check: RegionCheck) -> some View {
        VStack(alignment: .leading) {
            Text(name).font(.headline)
            LabeledContent("Noise", value: check.noise.formatted(.number.precision(.fractionLength(2))))
            LabeledContent("Flicker", value: check.flicker.formatted(.number.precision(.fractionLength(2))))
            LabeledContent("Contrast", value: check.contrast.formatted(.number.precision(.fractionLength(2))))
            LabeledContent("Clipped", value: check.clippedFraction.formatted(.percent.precision(.fractionLength(1))))
        }.font(.subheadline)
    }
}
