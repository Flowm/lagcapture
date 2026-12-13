import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct LiveView: View {
    let library: RunLibrary
    @Environment(\.scenePhase) private var phase
    @State private var camera = CameraDiagnostic()
    @State private var regions = ReplaySession.initialRegions(width: 1920, height: 1080)
    @State private var ready = false
    @State private var recording = false
    @State private var saved = false
    @State private var elapsed = 0.0
    @State private var problem: String?

    var body: some View {
        Group {
            if saved {
                ContentUnavailableView(
                    "Recording saved", systemImage: "checkmark.circle",
                    description: Text("You can import this video again from Files under On My iPhone › LagCapture."))
            } else if let problem {
                ContentUnavailableView("Camera unavailable", systemImage: "video.slash", description: Text(problem))
            } else if ready {
                VStack(spacing: 20) {
                    RegionEditor(size: CGSize(width: 1920, height: 1080), orientation: .identity, regions: $regions) {
                        CameraSurface(camera: camera)
                    }
                    .allowsHitTesting(!recording)
                    Text("1080p  ·  240 fps  ·  HEVC").font(.subheadline).foregroundStyle(.secondary)
                    if recording {
                        Text(Duration.seconds(elapsed).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2))))
                            .font(.title.monospacedDigit())
                    } else {
                        Text("Drag the boxes over the button and screen. Resize with the corner dots.")
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        if recording {
                            camera.stop()
                        } else {
                            recording = true
                            Task { await record() }
                        }
                    } label: {
                        Label(
                            recording ? "Stop recording" : "Start recording",
                            systemImage: recording ? "stop.fill" : "record.circle"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large).buttonStyle(.borderedProminent).tint(.red)
                }
                .padding()
            } else {
                ProgressView("Starting camera…")
            }
        }
        .navigationTitle("New Live Run")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(recording)
        .task {
            guard CameraDiagnostic.hasCamera, await CameraDiagnostic.requestAccess() else {
                problem = "Use an iPhone with camera access enabled, or import a video from Runs."
                return
            }
            do {
                try Task.checkCancellation()
                try await camera.startPreview()
                if Task.isCancelled { camera.stop() } else { ready = true }
            } catch { problem = error.localizedDescription }
        }
        .onDisappear { camera.stop() }
        .onChange(of: phase) { _, phase in
            if phase == .background {
                camera.stop()
                if !recording { problem = "Preview stopped. Return to Runs to start again." }
            }
        }
    }

    private func record() async {
        let url = URL.documentsDirectory.appending(path: "Camera-\(UUID()).mov")
        let start = Date()
        let previous = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIApplication.shared.isIdleTimerDisabled = previous
            recording = false
        }
        do {
            for try await metrics in camera.record(to: url) { elapsed = metrics.elapsed }
            saved = true
            library.start(.camera(url, regions, start))
        } catch { problem = error.localizedDescription }
    }
}

private struct CameraSurface: UIViewRepresentable {
    let camera: CameraDiagnostic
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
