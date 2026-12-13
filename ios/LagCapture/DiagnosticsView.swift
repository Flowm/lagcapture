import LagCaptureCore
import LagCaptureMedia
import PhotosUI
import SwiftUI

struct DiagnosticsView: View {
    @State private var model = Diagnostics()
    @State private var selection: PhotosPickerItem?
    @State private var showFiles = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 12) {
                            Image(systemName: "video.fill")
                                .font(.title2)
                                .foregroundStyle(.teal)
                            VStack(alignment: .leading) {
                                Text("Camera test").font(.headline)
                                Text("1080p  ·  240 fps  ·  HEVC")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button {
                            if model.phase == .recording {
                                model.stop()
                            } else {
                                Task { await model.record() }
                            }
                        } label: {
                            Label(
                                model.phase == .recording ? "Stop recording" : "Start recording",
                                systemImage: model.phase == .recording ? "stop.fill" : "record.circle"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(model.phase == .recording ? .red : .accentColor)
                        .disabled(model.phase != .idle && model.phase != .recording)
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text("Frame timing")
                } footer: {
                    Text(
                        "Record for several minutes on an iPhone. Stop to compare camera drops with gaps in the saved video."
                    )
                }

                Section {
                    PhotosPicker(selection: $selection, matching: .videos, photoLibrary: .shared()) {
                        Label("Choose video", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showFiles = true
                    } label: {
                        Label("Open file", systemImage: "folder")
                    }
                } header: {
                    Text("Inspect a video")
                } footer: {
                    Text(
                        "Photos loads the original video, including from iCloud. Camera and Photos copies stay in Files under On My iPhone › LagCapture."
                    )
                }
                .disabled(model.phase != .idle)

                if model.phase != .idle && model.phase != .recording {
                    HStack {
                        ProgressView()
                        Text(model.phase.message)
                    }
                }
                if let timing = model.timing { results(timing) }
                if let metrics = model.metrics { capture(metrics) }
            }
            .navigationTitle("LagCapture")
            .onChange(of: selection) { _, item in
                guard let item else { return }
                selection = nil
                Task { await model.readPhoto(item.itemIdentifier) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.stop() }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie]) { result in
                switch result {
                case .success(let url): Task { await model.readFile(url) }
                case .failure(let error): model.problem = error.localizedDescription
                }
            }
            .alert(
                "Check incomplete",
                isPresented: Binding(
                    get: { model.problem != nil }, set: { if !$0 { model.problem = nil } }
                )
            ) {
                Button("OK") { model.problem = nil }
            } message: {
                Text(model.problem ?? "")
            }
        }
    }

    private func results(_ timing: FrameTiming) -> some View {
        Section {
            LabeledContent("Frames", value: timing.frameCount.formatted())
            LabeledContent("First to last frame", value: "\(number(timing.span)) s")
            LabeledContent("Measured rate", value: "\(number(timing.measuredFPS)) fps")
            LabeledContent("Median interval", value: "\(number(timing.medianInterval * 1000)) ms")
            LabeledContent("Longest interval", value: "\(number(timing.longestInterval * 1000)) ms")
            LabeledContent("Gaps in video", value: timing.gapCount.formatted())
        } header: {
            Text(model.source)
        } footer: {
            Text(
                "A gap exceeds 1.5 frame periods at \(number(timing.nominalFPS)) fps. Compare a known 240 fps original against a 4.17 ms interval."
            )
        }
        .monospacedDigit()
    }

    private func capture(_ metrics: CaptureMetrics) -> some View {
        Section("Camera") {
            LabeledContent("Duration", value: "\(number(metrics.elapsed)) s")
            LabeledContent("Frames received", value: metrics.frames.formatted())
            LabeledContent("Camera drops", value: metrics.cameraDrops.formatted())
            LabeledContent("Writer stalls", value: metrics.writerStalls.formatted())
            LabeledContent("Slowest callback", value: "\(number(metrics.maxCallbackMS)) ms")
            LabeledContent("Peak thermal state", value: thermalName(metrics.peakThermal))
            LabeledContent(
                "Pixel change · left / right", value: "\(number(metrics.leftChange)) / \(number(metrics.rightChange))")
        }
        .monospacedDigit()
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)))
    }

    private func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }
}
