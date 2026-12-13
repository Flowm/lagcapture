import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct LiveView: View {
    let library: RunLibrary
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = LiveSession()
    @State private var showDetails = false
    @State private var cameraStopped = false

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
            } else if showDetails {
                Color.clear
            } else if model.phase == .starting || model.phase == .suspended {
                ProgressView("Starting camera…")
            } else {
                live
            }
        }
        .navigationTitle("New Live Run")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.phase == .recording || model.phase == .saving)
        .task(id: model.phase == .recording && model.rhythm) { await model.guide() }
        .onDisappear { model.stop() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background { model.suspend() }
            if phase == .active && !showDetails { model.resume(previous: library.entries.first(where: { $0.run.details.isDemo != true })?.run) }
        }
        .sheet(isPresented: $showDetails, onDismiss: {
            cameraStopped = false
            if scenePhase == .active { model.resume(previous: library.entries.first(where: { $0.run.details.isDemo != true })?.run) }
        }) {
            if cameraStopped {
                DetailsSheet(details: model.details) { model.details = $0 }
            } else {
                // Wait for the capture queue to stop before the form requests keyboard focus.
                ProgressView().task {
                    await model.camera.shutdown()
                    if !Task.isCancelled { cameraStopped = true }
                }
            }
        }
    }

    private func editDetails() {
        guard model.phase == .framing || model.phase == .locked else { return }
        model.suspend()
        showDetails = true
    }

    private var live: some View {
        @Bindable var model = model
        let framing = model.phase == .framing
        return GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height
            HStack(spacing: 0) {
                if wide {
                    preview.padding(.leading, 8)
                }
                ScrollViewReader { scroll in
                    Form {
                        Section {
                            if !wide {
                                let aspect = model.fixtureImage == nil ? 16.0 / 9 : 9.0 / 16
                                let height = (proxy.size.width - 24) * aspect
                                let limit = proxy.size.height - (model.phase == .recording ? 160 : 90)
                                preview.frame(height: min(height, max(180, limit)))
                                    .id("preview")
                                    .listRowInsets(EdgeInsets())
                                    .listRowSeparator(.hidden)
                            }
                            if model.phase == .recording || model.phase == .saving {
                                feedback.id("feedback")
                            }
                            VStack(spacing: 8) {
                                meter("Input", level: model.preview.input, threshold: model.settings.inputThreshold, tint: .mint)
                                meter("Response", level: model.preview.response, threshold: model.settings.responseThreshold, tint: .orange)
                            }
                            if framing {
                                Picker("Format", selection: Binding(get: { model.format }, set: model.reconfigure)) {
                                    ForEach(model.formats, id: \.self) { option in
                                        Text("\(option.height)p · \(option.fps) fps").tag(option)
                                    }
                                }
                            }
                        } footer: {
                            if framing {
                                Text("Drag the boxes into place. Pinch to zoom. Keep the camera still during Lock.")
                            }
                        }
                        if let lock = model.lock {
                            Section("Setup Check") {
                                CaptureReadings(lock: lock, check: model.preview.setup)
                                if let check = model.preview.setup { NoiseGuidance(check: check, settings: model.settings) }
                                if let check = model.preview.setup, max(check.input.flicker, check.response.flicker) > 8
                                {
                                    Text(
                                        model.settings.flickerCompensation
                                            ? "Flicker reduction is on. Setup Check shows the original light levels."
                                            : "Unlock and try Reduce lighting flicker under Sensitivity."
                                    )
                                    .font(.subheadline).foregroundStyle(.secondary)
                                }
                                if model.phase == .locked {
                                    Button("Run details", systemImage: "square.and.pencil", action: editDetails)
                                }
                            }
                        }
                        if framing {
                            DetectionControls(settings: $model.settings, editDetails: editDetails)
                                .onChange(of: model.settings.flickerCompensation) { _, _ in model.refreshFeed() }
                        }
                    }
                    .contentMargins(.horizontal, 12, for: .scrollContent)
                    .contentMargins(.top, 8, for: .scrollContent)
                    .listSectionSpacing(.compact)
                    .onChange(of: model.phase) { _, phase in
                        if phase == .recording { scroll.scrollTo(wide ? "feedback" : "preview", anchor: .top) }
                    }
                }
                .frame(width: wide ? min(340, proxy.size.width * 0.43) : nil)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: model.toggleGuide) {
                    HStack(spacing: 5) {
                        Image(systemName: model.rhythm ? "metronome.fill" : "metronome")
                        Text(model.rhythm ? "Guide on" : "Guide off")
                    }.font(.subheadline.weight(.medium)).fixedSize()
                }
                .tint(model.rhythm ? .lagoon : .secondary)
                .accessibilityIdentifier("Rhythm guide")
                .accessibilityLabel(model.rhythm ? "Rhythm guide on" : "Rhythm guide off")
                .accessibilityHint("Turns on visual press and release prompts, timing tones and result sounds.")
                .disabled(model.phase == .saving)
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

    private var preview: some View {
        @Bindable var model = model
        let rotation: CameraRotation = model.fixtureImage == nil ? model.rotation : .landscapeRight
        let size = CGSize(width: model.format.width, height: model.format.height)
        let transform = rotation.transform(for: model.format)
        return RegionEditor(size: size, orientation: transform, regions: $model.regions) {
            if let image = model.fixtureImage {
                Image(decorative: image, scale: 1).resizable()
            } else {
                CameraSurface(camera: model.camera, rotation: $model.rotation)
            }
        }
        .allowsHitTesting(model.phase == .framing)
        .onChange(of: model.regions) { _, _ in model.refreshFeed() }
    }

    private func action(_ title: String, symbol: String, tint: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity).font(.headline)
        }.buttonStyle(.borderedProminent).tint(tint)
    }

    private func meter(_ name: String, level: Double, threshold: Float, tint: Color) -> some View {
        HStack {
            Text(name).frame(width: 74, alignment: .leading)
            ProgressView(value: min(level / 64, 1)).tint(tint)
                .overlay {
                    GeometryReader { proxy in
                        Rectangle().frame(width: 2, height: 12)
                            .position(x: proxy.size.width * CGFloat(threshold) / 64, y: proxy.size.height / 2)
                    }
                }
                .accessibilityValue("Level \(level.formatted()), threshold \(Double(threshold).formatted())")
            Text(level.formatted(.number.precision(.fractionLength(1)))).monospacedDigit().frame(width: 48)
        }.font(.caption.weight(.medium))
    }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 6) {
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

struct NoiseGuidance: View {
    let check: SetupCheck
    let settings: DetectionSettings

    var body: some View {
        advice("Input", noise: check.input.noise, threshold: settings.inputThreshold)
        advice("Response", noise: check.response.noise, threshold: settings.responseThreshold)
    }

    @ViewBuilder private func advice(_ name: String, noise: Double, threshold: Float) -> some View {
        if noise >= Double(threshold) * 0.75 {
            let value = noise.formatted(.number.precision(.fractionLength(1)))
            Text("\(name) noise \(value) is close to or above the threshold of \(Double(threshold).formatted()). Add light or lower sensitivity.")
                .font(.subheadline).foregroundStyle(.orange)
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
    @Binding var rotation: CameraRotation

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.preview = camera.previewLayer(rotation: rotation)
        view.layer.addSublayer(view.preview)
        view.changed = { rotation = $0 }
        return view
    }

    func updateUIView(_ uiView: Preview, context: Context) {
        let angle = CGFloat(rotation.rawValue)
        if let connection = uiView.preview.connection, connection.videoRotationAngle != angle,
            connection.isVideoRotationAngleSupported(angle)
        {
            connection.videoRotationAngle = angle
        }
    }

    final class Preview: UIView {
        var preview: AVCaptureVideoPreviewLayer!
        var changed: ((CameraRotation) -> Void)?
        private var last: CameraRotation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if window != nil {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(refresh),
                    name: UIDevice.orientationDidChangeNotification, object: nil)
                refresh()
            }
        }

        @objc private func refresh() {
            guard let orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation else { return }
            let rotation: CameraRotation
            switch orientation {
            case .landscapeLeft: rotation = .landscapeLeft
            case .landscapeRight: rotation = .landscapeRight
            case .portraitUpsideDown: rotation = .upsideDown
            default: rotation = .portrait
            }
            guard last != rotation else { return }
            last = rotation
            Task { @MainActor [weak self] in self?.changed?(rotation) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            refresh()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            preview.frame = bounds
            CATransaction.commit()
        }
    }
}
