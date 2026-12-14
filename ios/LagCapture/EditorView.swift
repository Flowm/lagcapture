import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct EditorView: View {
    @Bindable var session: ReplaySession
    let library: RunLibrary
    @State private var image: CGImage?
    @State private var showDetails = false
    @State private var showSettings = false
    @State private var search = RegionSearch()

    var body: some View {
        let info = session.info
        Form {
            if session.details.isDemo == true {
                Text("Demo · The screen responds 50 ms after the bar crosses halfway. Tap Analyze to save the demo and check the result.")
                    .font(.subheadline)
            }
            RecordingPlacement(info: info, url: session.draft.movie, regions: $session.regions, image: $image, search: search)
            if info.source == .photosResource {
                Text("Imported the original Photos resource. Check the playback speed before trusting its timing.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if info.fps < 60 {
                Label("Below 60 fps. Frame sampling limits timing accuracy.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.orange)
            }
        }
        .navigationTitle("Place regions")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { library.discard() } }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                RunSetupActions(actuationPoint: session.settings.actuationPoint,
                    editDetails: { showDetails = true }, openSettings: { showSettings = true })
                Button {
                    library.analyze(session)
                } label: {
                    Label("Analyze", systemImage: "waveform.path.ecg").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(image == nil)
            }
            .disabled(library.activity != nil || search.searching)
            .padding(.horizontal).padding(.bottom, 8).background(.bar)
        }
        .sheet(isPresented: $showSettings) {
            RunSettingsSheet(settings: $session.settings, source: info.source)
        }
        .sheet(isPresented: $showDetails) {
            DetailsSheet(details: session.details) { session.details = $0 }
        }
        .alert(
            "Was this video slowed down?",
            isPresented: Binding(
                get: { session.slowMotionHint != nil }, set: { if !$0 { session.slowMotionHint = nil } }
            ), presenting: session.slowMotionHint
        ) { hint in
            Button("Keep file timing", role: .cancel) { library.analyze(session, keepOriginal: true) }
            ForEach(hint.slowdownFactors, id: \.self) { factor in
                let hold = hint.rawValue * 1000 / factor
                Button("\(factor)× slowdown · \(hold) ms Hold") {
                    session.settings.timeScale = 1 / Double(factor)
                    library.analyze(session)
                }
            }
        } message: { hint in
            Text("Most Holds last about \(hint.rawValue) seconds in this file. Only correct a known slow-motion export. The live guide uses a 500 ms Hold and calibration uses about 1 second.")
        }
    }

}

struct RecordingPlacement: View {
    let info: RecordingInfo
    let url: URL
    @Binding var regions: FrameRegions
    @Binding var image: CGImage?
    let search: RegionSearch
    @State private var seconds = 0.0
    @State private var error: String?

    var body: some View {
        Section {
            VStack(spacing: 10) {
                RegionEditor(
                    size: CGSize(width: info.width, height: info.height), orientation: info.transform,
                    regions: $regions
                ) {
                    if let image {
                        Image(decorative: image, scale: 1).resizable()
                    } else if let error {
                        Text(error).font(.caption).foregroundStyle(.white)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .aspectRatio(previewAspect, contentMode: .fit).frame(maxHeight: 540)
                .accessibilityIdentifier("Video frame")
                .task(id: seconds) {
                    do {
                        if image != nil { try await Task.sleep(for: .milliseconds(50)) }
                        let frame = try await Replay.image(for: url, at: seconds)
                        try Task.checkCancellation()
                        image = frame
                        error = nil
                    } catch {
                        if !Task.isCancelled { self.error = error.localizedDescription }
                    }
                }
                HStack {
                    Text("\(seconds.formatted(.number.precision(.fractionLength(2)))) s").monospacedDigit()
                    Slider(value: $seconds, in: 0...max(0.001, info.duration - 1 / info.fps))
                        .accessibilityLabel("Scrub Recording")
                    Text("\(info.fps.formatted(.number.precision(.fractionLength(0...2)))) fps")
                }
                .font(.caption.weight(.medium)).padding(.horizontal, 12)
                if let error, image != nil { Text(error).font(.caption).foregroundStyle(.red) }
            }
            .disabled(search.searching)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 10, trailing: 0))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if search.searching {
                        ProgressView().controlSize(.small)
                        Text("Finding regions…")
                        Spacer()
                        Button("Cancel scan") { search.cancel() }
                    } else {
                        Button("Auto-detect", systemImage: "viewfinder", action: search.start)
                        Spacer()
                        if search.previous != nil {
                            Button("Undo", systemImage: "arrow.uturn.backward") { search.undo($regions) }
                        }
                    }
                }
                Text(search.message ?? "Scan up to 8 seconds from here. Include several presses with a bright screen response.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .task(id: search.request) {
                _ = await search.run($regions) { try await Replay.discoverRegions(url, from: seconds) }
            }
        } footer: {
            Text(
                "Drag the boxes over the button and screen. Drag a corner dot to resize. Pinch to zoom and double-tap to reset."
            )
        }
    }

    private var previewAspect: CGFloat {
        let size = CGRect(x: 0, y: 0, width: info.width, height: info.height).applying(
            info.transform)
        return size.width / size.height
    }

}

struct RunSetupActions: View {
    let actuationPoint: Double
    var locked = false
    let editDetails: () -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: editDetails) {
                Label("Run details", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            Divider().frame(height: 20)
            Button(action: openSettings) {
                Group {
                    if locked {
                        Label("Setup Check", systemImage: "checklist")
                    } else {
                        Label("Settings · \(actuationPoint.formatted(.percent))", systemImage: "slider.horizontal.3")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier(locked ? "Setup Check" : "Settings")
        }
        .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.72)
        .buttonStyle(.plain)
    }
}

struct RunSettingsSheet: View {
    @Binding var settings: DetectionSettings
    let source: TimingSource
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                DetectionControls(settings: $settings)
                if source == .liveCamera {
                    Text("Drag the boxes into place. Pinch to zoom. Keep the camera still during Lock.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Section {
                        LabeledContent("Timing Source", value: source.label)
                        LabeledContent("Time Scale", value: scaleText(settings.timeScale))
                    }
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct DetectionControls: View {
    @Binding var settings: DetectionSettings
    @State private var customSelected = false

    private var custom: Bool {
        customSelected || (settings.actuationPoint != 0.5 && settings.actuationPoint != 0.9)
    }

    var body: some View {
        Section("Actuation Point") {
            Picker(
                "Actuation Point",
                selection: Binding(
                    get: { custom ? 2 : settings.actuationPoint == 0.5 ? 0 : 1 },
                    set: { choice in
                        customSelected = choice == 2
                        if choice != 2 { settings.actuationPoint = choice == 0 ? 0.5 : 0.9 }
                    }
                )
            ) {
                Text("Key · 50%").tag(0)
                Text("Button · 90%").tag(1)
                Text("Custom").tag(2)
            }.pickerStyle(.segmented)
            if custom {
                Slider(value: $settings.actuationPoint, in: 0.01...1, step: 0.01) {
                    Text("Actuation Point")
                } minimumValueLabel: {
                    Text("1%")
                } maximumValueLabel: {
                    Text(settings.actuationPoint.formatted(.percent)).monospacedDigit()
                }
            }
        }
        Section {
            sensitivity("Input", color: .mint, value: $settings.inputSensitivity)
            sensitivity("Response", color: .orange, value: $settings.responseSensitivity)
            Toggle("Reduce lighting flicker", isOn: $settings.flickerCompensation)
        } header: {
            Text("Sensitivity")
        } footer: {
            Text("For pulsing room lights, keep some still background outside both boxes. Screen bands may remain.")
        }
    }

    private func sensitivity(_ label: String, color: Color, value: Binding<Double>) -> some View {
        HStack {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(label).font(.subheadline).frame(width: 78, alignment: .leading)
            Slider(value: value, in: 0...1, step: 0.01).accessibilityLabel(label + " Sensitivity")
            Text(value.wrappedValue.formatted(.percent)).font(.caption.monospacedDigit()).frame(width: 41)
        }
    }
}

/// A formatted TextField can accept just the numeric prefix of a malformed entry.
/// Keep the draft visible for correction and preserve untouched values at full precision.
struct TimingInput {
    private static let format = FloatingPointFormatStyle<Double>.number.grouping(.never)
    private(set) var value: Double?
    var text: String {
        didSet {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            value = trimmed.wholeMatch(of: Self.format)?.output
        }
    }

    init(_ value: Double?) {
        self.value = value
        text = value?.formatted(Self.format) ?? ""
    }

    var isValid: Bool {
        guard let value else { return false }
        return value.isFinite && value >= 0
    }
}

struct DetailsSheet: View {
    private enum Field { case title, description, latency }

    @State private var details: RunDetails
    @State private var latency: TimingInput
    let focusTitleOnAppear: Bool
    let save: (RunDetails) async throws -> Void
    @FocusState private var focusedField: Field?
    @State private var problem: String?
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    init(details: RunDetails, focusTitleOnAppear: Bool = true, save: @escaping (RunDetails) async throws -> Void) {
        _details = State(initialValue: details)
        _latency = State(initialValue: TimingInput(details.expectedLatency.map { $0 * 1000 }))
        self.focusTitleOnAppear = focusTitleOnAppear
        self.save = save
    }

    private var invalidLatency: Bool { !latency.text.isEmpty && !latency.isValid }

    var body: some View {
        NavigationStack {
            Form {
                fieldRow(.title) {
                    TextField("Title", text: $details.title)
                        .focused($focusedField, equals: .title)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .description }
                }
                fieldRow(.description) {
                    TextField("Description", text: $details.description, axis: .vertical)
                        .lineLimit(3...6)
                        .focused($focusedField, equals: .description)
                        .accessibilityIdentifier("Description")
                }
                Section("Expected Latency") {
                    fieldRow(.latency) {
                        TextField("Optional", text: $latency.text)
                            .keyboardType(.decimalPad)
                            .focused($focusedField, equals: .latency)
                            .accessibilityLabel("Expected latency in milliseconds")
                            .accessibilityIdentifier("Optional")
                        Text("ms").foregroundStyle(.secondary)
                    }
                    if invalidLatency {
                        Text("Enter zero or a positive number of milliseconds, or leave this field empty.")
                            .foregroundStyle(.red)
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .onAppear { if focusTitleOnAppear { focusedField = .title } }
            .navigationTitle("Run details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        details.expectedLatency = latency.value.map { $0 / 1000 }
                        saving = true
                        Task {
                            do {
                                try await save(details)
                                dismiss()
                            } catch { problem = error.localizedDescription }
                            saving = false
                        }
                    }.disabled(saving || invalidLatency)
                }
            }
        }
    }

    private func fieldRow(_ field: Field, @ViewBuilder content: () -> some View) -> some View {
        HStack(content: content)
            .padding(.horizontal, 20)
            .padding(.vertical, 15)
            .contentShape(Rectangle())
            .onTapGesture { focusedField = field }
            .listRowInsets(EdgeInsets())
    }
}

extension TimingSource {
    var label: String {
        switch self {
        case .photosResource: "Photos · timing unverified"
        case .file: "File"
        case .liveCamera: "Live camera"
        }
    }
}

func scaleText(_ scale: Double) -> String {
    scale.formatted(.number.precision(.fractionLength(0...3))) + "×"
}
