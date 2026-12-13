import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct LiveView: View {
    let library: RunLibrary
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = LiveSession()
    @State private var showDetails = false

    var body: some View {
        Group {
            if let saved = model.saved {
                ContentUnavailableView {
                    Label("Recording saved", systemImage: "checkmark.circle")
                } description: {
                    Text("The movie is in Files under On My iPhone › LagCapture.")
                } actions: {
                    Button("Retry Analysis") { library.finishLive(saved) }.buttonStyle(.borderedProminent)
                }
            } else if let problem = model.problem {
                ContentUnavailableView("Camera unavailable", systemImage: "video.slash", description: Text(problem))
            } else if model.phase == .starting {
                ProgressView("Starting camera…")
            } else {
                live
            }
        }
        .navigationTitle("New Live Run")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.phase == .recording || model.phase == .saving)
        .task { await model.start(previous: library.entries.first?.run) }
        .task(id: model.phase) { await model.guide() }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { model.background() } }
        .sheet(isPresented: $showDetails) {
            DetailsSheet(details: model.details) { model.details = $0 }
        }
    }

    private var live: some View {
        @Bindable var model = model
        let framing = model.phase == .framing
        return Form {
            Section {
                if framing {
                    Picker("Format", selection: Binding(get: { model.format }, set: model.reconfigure)) {
                        ForEach(model.formats, id: \.self) { option in
                            Text("\(option.height)p · \(option.fps) fps").tag(option)
                        }
                    }
                }
                RegionEditor(
                    size: CGSize(width: model.format.width, height: model.format.height),
                    orientation: .identity, regions: $model.regions
                ) {
                    if let image = model.fixtureImage {
                        Image(decorative: image, scale: 1).resizable()
                    } else {
                        CameraSurface(camera: model.camera)
                    }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .allowsHitTesting(framing)
                .onChange(of: model.regions) { _, _ in model.refreshFeed() }

                VStack(spacing: 8) {
                    meter("Input", level: model.preview.input, tint: .mint)
                    meter("Response", level: model.preview.response, tint: .orange)
                }
            } footer: {
                if framing {
                    Text("Fit the boxes to the button and screen. Pinch to zoom. Keep both still during Lock.")
                }
            }
            if model.phase == .recording || model.phase == .saving {
                feedback
            }
            if let lock = model.lock {
                Section("Setup Check") {
                    CaptureReadings(lock: lock, check: model.preview.setup)
                }
            }
            if framing || model.phase == .locked {
                Section {
                    Toggle("Rhythm guide", isOn: $model.rhythm)
                    Button("Run details", systemImage: "square.and.pencil") { showDetails = true }
                } footer: {
                    Text("Start at rest. Hold for one second, then release for one second.")
                }
            }
            if framing {
                DetectionControls(settings: $model.settings)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(
                    model.muted ? "Unmute" : "Mute",
                    systemImage: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
                ) {
                    model.muted.toggle()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                switch model.phase {
                case .framing:
                    action("Lock", symbol: "lock.fill", tint: .lagoon) { model.meter() }
                case .metering:
                    ProgressView("Metering…")
                case .locked:
                    Button("Unlock") { model.reconfigure(model.format) }.buttonStyle(.bordered)
                    action("Start recording", symbol: "record.circle", tint: .red) { model.record(library: library) }
                case .recording:
                    action("Stop recording", symbol: "stop.fill", tint: .red) { model.stop() }
                case .saving:
                    ProgressView("Saving Recording…")
                default: EmptyView()
                }
            }
            .controlSize(.large).frame(maxWidth: .infinity)
            .padding(.horizontal).padding(.vertical, 8).background(.bar)
        }
    }

    private func action(_ title: String, symbol: String, tint: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity).font(.headline)
        }.buttonStyle(.borderedProminent).tint(tint)
    }

    private func meter(_ name: String, level: Double, tint: Color) -> some View {
        HStack {
            Text(name).frame(width: 74, alignment: .leading)
            ProgressView(value: min(level / 64, 1)).tint(tint)
            Text(level.formatted(.number.precision(.fractionLength(1)))).monospacedDigit().frame(width: 48)
        }.font(.caption.weight(.medium))
    }

    private var feedback: some View {
        Section("Live Preview") {
            HStack {
                Image(systemName: "record.circle").foregroundStyle(.red)
                Text(Duration.seconds(model.elapsed).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2))))
                    .monospacedDigit()
                Spacer()
                if model.rhythm {
                    Text(model.beat.isMultiple(of: 2) ? "Release" : "Press")
                        .foregroundStyle(model.beat.isMultiple(of: 2) ? Color.secondary : .lagoon)
                        .font(.title2.bold())
                }
            }
            if let last = model.preview.last {
                let success = if case .measurement = last.outcome { true } else { false }
                Label(
                    "Press \(model.preview.count) · \(last.displayOutcome)",
                    systemImage: success ? "checkmark.circle.fill" : "xmark.circle.fill"
                )
                .foregroundStyle(success ? Color.lagoon : .orange).font(.headline)
            } else {
                Text("Waiting for the first Press").foregroundStyle(.secondary)
            }
            if model.drops > 0 { Text("Camera drops: \(model.drops)").foregroundStyle(.orange) }
        }
    }
}

struct CaptureReadings: View {
    var checking = true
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
            if check.warnings.isEmpty { Label("Ready", systemImage: "checkmark.circle").foregroundStyle(Color.lagoon) }
        } else {
            Text(checking ? "Checking resting signals…" : "No resting samples available.")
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

private struct CameraSurface: UIViewRepresentable {
    let camera: CameraCapture
    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.layer.addSublayer(camera.previewLayer())
        return view
    }

    func updateUIView(_ uiView: Preview, context: Context) {}

    final class Preview: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.sublayers?.first?.frame = bounds
        }
    }
}
