import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct LiveView: View {
    let library: RunLibrary
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var model = LiveSession()
    @State private var search = RegionSearch()
    @State private var showDetails = false
    @State private var showSettings = false
    @State private var confirmReset = false
    @State private var fit = false
    @State private var panelHeight: CGFloat = 0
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
        .navigationBarBackButtonHidden(capturing)
        .task(id: model.phase == .recording && model.rhythm ? model.recordingStart : nil) { await model.guide() }
        .onDisappear {
            if !showSettings && !showDetails { model.stop() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .background {
                search.clear()
                confirmReset = false
                showSettings = false
                model.suspend()
            }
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

    private var capturing: Bool {
        model.phase == .recording || model.phase == .resetting || model.phase == .saving
    }

    private var live: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height
            ZStack {
                preview(wide: wide)
                    .ignoresSafeArea(edges: fit ? [] : .all)
                    .padding(.top, fit ? 60 : 0)
                    .padding(.bottom, fit ? panelHeight + 10 : 0)
                VStack(spacing: 0) {
                    cameraBar
                    Spacer(minLength: 0)
                    panel(wide: wide)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .environment(\.colorScheme, .dark)
            }
        }
        .background(.black)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: model.format) { _, _ in search.clear() }
        .task(id: search.request) {
            @Bindable var model = model
            if await search.run($model.regions, find: model.discoverRegions) { fit = true }
        }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .alert("Restart recording?", isPresented: $confirmReset) {
            Button("Discard and restart", role: .destructive) { model.resetRecording() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Discard this take and immediately start a new one with the same settings and camera lock.")
        }
    }

    private var cameraBar: some View {
        HStack(spacing: 8) {
            if !capturing {
                Button("Back", systemImage: "chevron.left") { dismiss() }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    .background(.black.opacity(0.65), in: Circle())
            }
            if model.phase == .framing {
                Menu {
                    Picker("Format", selection: Binding(get: { model.format }, set: model.reconfigure)) {
                        ForEach(model.formats, id: \.self) { option in
                            Text("\(option.height, format: .number.grouping(.never))p · \(option.fps) fps").tag(option)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        formatLabel
                        Image(systemName: "chevron.down").font(.caption2.bold())
                    }.padding(.horizontal, 12).frame(height: 44)
                }
                .background(.black.opacity(0.65), in: Capsule())
                .accessibilityLabel("Format")
                .disabled(search.searching)
            } else if capturing {
                HStack(spacing: 7) {
                    Circle().fill(.red).frame(width: 10, height: 10)
                    Text(Duration.seconds(model.elapsed).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2))))
                        .monospacedDigit().accessibilityIdentifier("Recording time")
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(.black.opacity(0.7), in: Capsule())
            } else {
                formatLabel.padding(.horizontal, 12).frame(height: 44)
                    .background(.black.opacity(0.65), in: Capsule())
            }
            Spacer(minLength: 0)
            Button(fit ? "Fill screen" : "Fit whole frame",
                systemImage: fit ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") {
                fit.toggle()
            }
            .labelStyle(.iconOnly).frame(width: 44, height: 44)
            .background(.black.opacity(0.65), in: Circle())
            Button(action: model.toggleGuide) {
                HStack(spacing: 5) {
                    Image(systemName: model.rhythm ? "metronome.fill" : "metronome")
                    Text("Guide")
                }.padding(.horizontal, 12).frame(height: 44)
            }
            .foregroundStyle(model.rhythm ? Color.black : .white)
            .background(model.rhythm ? Color.lagoon : .black.opacity(0.65), in: Capsule())
            .accessibilityIdentifier("Rhythm guide")
            .accessibilityLabel(model.rhythm ? "Rhythm guide on" : "Rhythm guide off")
            .accessibilityHint("Turns on visual press and release prompts, timing tones and result sounds.")
            .disabled(model.phase == .saving || model.phase == .resetting)
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
        .buttonStyle(.plain).lineLimit(1).minimumScaleFactor(0.7)
    }

    private var formatLabel: some View {
        Text("\(model.format.height, format: .number.grouping(.never))p · \(model.format.fps) fps")
    }

    private func panel(wide: Bool) -> some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 10))
        return layout {
            VStack(spacing: 6) {
                meter("Input", level: model.preview.input, threshold: model.regions.input.threshold(model.settings.inputThreshold), tint: .mint)
                meter("Response", level: model.preview.response, threshold: model.regions.response.threshold(model.settings.responseThreshold), tint: .orange)
            }
            if capturing {
                feedback
            } else if search.searching {
                VStack(spacing: 6) {
                    ProgressView(timerInterval: search.started...search.started.addingTimeInterval(RegionDiscovery.duration),
                        countsDown: false) { Text("Press and release twice. Keep the camera still.") }
                        .font(.caption).tint(.lagoon)
                }
            } else if model.phase == .framing || model.phase == .locked {
                setupControls
            }
            actions(wide: wide)
        }
        .padding(12)
        .frame(maxWidth: wide ? 910 : 480)
        .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .foregroundStyle(.white)
    }

    private var setupControls: some View {
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                Button(action: editDetails) {
                    Label("Run details", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                Divider().frame(height: 20)
                Button { showSettings = true } label: {
                    Group {
                        if model.phase == .locked {
                            Label("Setup Check", systemImage: "checklist")
                        } else {
                            Label("Settings · \(model.settings.actuationPoint.formatted(.percent))", systemImage: "slider.horizontal.3")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier(model.phase == .locked ? "Setup Check" : "Live settings")
            }
            .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.72)
            .buttonStyle(.plain)
            if model.phase == .framing, let message = search.message {
                HStack {
                    Text(message).multilineTextAlignment(.leading)
                    if search.previous != nil {
                        Button("Undo") {
                            @Bindable var model = model
                            search.undo($model.regions)
                        }.foregroundStyle(Color.lagoon)
                    }
                }
            }
            if model.phase == .locked {
                if let check = model.preview.setup {
                    if let first = check.warnings.first {
                        Text(first).foregroundStyle(.orange).lineLimit(2)
                    } else {
                        Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(Color.lagoon)
                    }
                } else {
                    Text("Checking resting signals…")
                }
            }
        }.font(.caption)
    }

    private func actions(wide: Bool) -> some View {
        HStack(spacing: 8) {
            switch model.phase {
            case .framing:
                if search.searching {
                    Button("Cancel scan", action: search.cancel).buttonStyle(.bordered)
                } else {
                    Button("Auto-detect", systemImage: "viewfinder", action: search.start)
                        .labelStyle(.titleAndIcon).buttonStyle(.bordered)
                    action("Lock", symbol: "lock.fill", tint: .lagoon) { model.meter() }
                        .foregroundStyle(.black)
                }
            case .metering:
                ProgressView("Metering…")
            case .locked:
                Button("Unlock") { model.reconfigure(model.format) }.buttonStyle(.bordered)
                action(wide ? "Start" : "Start recording", symbol: "record.circle", tint: .red) {
                    model.record(library: library)
                }
                .accessibilityLabel("Start recording")
            case .recording:
                Button("Reset", systemImage: "arrow.counterclockwise") { confirmReset = true }
                    .buttonStyle(.bordered)
                action(wide ? "Stop" : "Stop recording", symbol: "stop.fill", tint: .red) { model.stop() }
                    .accessibilityLabel("Stop recording")
            case .resetting:
                ProgressView("Restarting…")
            case .saving:
                ProgressView("Saving recording…")
            default: EmptyView()
            }
        }
        .controlSize(wide ? .regular : .large).lineLimit(1).minimumScaleFactor(0.72)
    }

    private var settingsSheet: some View {
        @Bindable var model = model
        return NavigationStack {
            Form {
                if let lock = model.lock {
                    Section {
                        CaptureReadings(lock: lock, check: model.preview.setup)
                        if let check = model.preview.setup {
                            NoiseGuidance(check: check, settings: model.settings, regions: model.regions)
                            if max(check.input.flicker, check.response.flicker) > 8 {
                                Text(model.settings.flickerCompensation
                                    ? "Flicker reduction is on. Setup Check shows the original light levels."
                                    : "Unlock and try Reduce lighting flicker under Settings.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    DetectionControls(settings: $model.settings)
                        .onChange(of: model.settings.flickerCompensation) { _, _ in model.refreshFeed() }
                    Text("Drag the boxes into place. Pinch to zoom. Keep the camera still during Lock.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(model.lock == nil ? "Live settings" : "Setup Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showSettings = false } }
        }
        .presentationDetents([.medium, .large])
    }

    private func preview(wide: Bool) -> some View {
        @Bindable var model = model
        let rotation: CameraRotation = model.fixtureImage == nil ? model.rotation : (wide ? .landscapeRight : .portrait)
        let size = CGSize(width: model.format.width, height: model.format.height)
        let transform = rotation.transform(for: model.format)
        return RegionEditor(size: size, orientation: transform, regions: $model.regions, fullScreen: true, fill: !fit) {
            if let image = model.fixtureImage {
                Image(decorative: image, scale: 1, orientation: wide ? .up : .right).resizable()
            } else {
                CameraSurface(camera: model.camera, rotation: $model.rotation)
            }
        }
        .allowsHitTesting(model.phase == .framing && !search.searching)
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
            ProgressView(value: min(level / Double(max(64, threshold * 1.25)), 1)).tint(tint)
                .overlay {
                    GeometryReader { proxy in
                        Rectangle().frame(width: 2, height: 12)
                            .position(x: proxy.size.width * CGFloat(threshold / max(64, threshold * 1.25)), y: proxy.size.height / 2)
                    }
                }
                .accessibilityValue("Level \(level.formatted()), threshold \(Double(threshold).formatted())")
            Text(level.formatted(.number.precision(.fractionLength(1)))).monospacedDigit().frame(width: 48)
        }.font(.caption.weight(.medium))
    }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.rhythm {
                Text(model.beat.isMultiple(of: 2) ? "Release" : "Press")
                    .foregroundStyle(model.beat.isMultiple(of: 2) ? Color.white : .lagoon)
                    .font(.title2.bold())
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
        }.frame(maxWidth: .infinity).lineLimit(2).minimumScaleFactor(0.75)
    }
}

struct NoiseGuidance: View {
    let check: SetupCheck
    let settings: DetectionSettings
    let regions: FrameRegions

    var body: some View {
        advice("Input", noise: check.input.noise, threshold: regions.input.threshold(settings.inputThreshold))
        advice("Response", noise: check.response.noise, threshold: regions.response.threshold(settings.responseThreshold))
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
