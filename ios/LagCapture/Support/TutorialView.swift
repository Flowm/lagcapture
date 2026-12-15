import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct TutorialView: View {
    let openDemo: () -> Void

    // The first press of the bundled Game Mode recording, checked by bundledDemoTiming.
    private struct Step {
        let frame: Int
        let title: LocalizedStringKey
        let explanation: LocalizedStringKey
        let action: LocalizedStringKey
        let icon: String
    }

    private static let steps = [
        Step(
            frame: 0, title: "At rest",
            explanation: "Keep the key and screen in one shot. Try moving the Input box over the key and Response over the target. Drag the bottom corner to resize.",
            action: "Press the key", icon: "keyboard"),
        Step(
            frame: 126, title: "Key press",
            explanation: "The key is halfway down. This demo assumes the switch registers here. In Settings, choose the actuation point that fits your button.",
            action: "Show the flash", icon: "display"),
        Step(
            frame: 134, title: "Screen flash",
            explanation: "The screen lights up eight frames later. At 240 fps that’s about 33 ms. LagCapture estimates the timing between frames for each press.",
            action: "Open Game Mode demo", icon: "play.fill"),
    ]

    @State private var index = 0
    private var step: Step { Self.steps[index] }
    private var isLastStep: Bool { index == Self.steps.count - 1 }
    @State private var regions = DemoRecording.regions
    @State private var images: [Int: CGImage] = [:]
    @State private var loadFailed = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    preview
                    Picker("Stage of the press", selection: $index) {
                        ForEach(Self.steps.indices, id: \.self) { Text(Self.steps[$0].title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Text(step.explanation)
                    if regions != DemoRecording.regions {
                        Button("Reset boxes") { regions = DemoRecording.regions }
                            .buttonStyle(.borderless)
                    }
                    Button {
                        if isLastStep { openDemo() } else { index += 1 }
                    } label: {
                        Label(step.action, systemImage: step.icon).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(images[step.frame] == nil && !loadFailed)
                }
                .padding(.vertical, 6)
            } header: {
                Text("One press at 240 fps")
            } footer: {
                if isLastStep {
                    Text("The demo opens with the original boxes. Tap Analyze to save all 12 presses, then open Frame review.")
                }
            }

            Section("How to") {
                DisclosureGroup("Record your setup") {
                    Text("Choose New Live Run. Steady the phone and keep your hand clear of the moving edge. Use a screen area that lights up on every press.")
                    Text("Tap Auto-detect and press a few times at your own pace, or let the test pattern run. Check both boxes, tap Lock and hold still for Setup Check.")
                    Text("Start recording with the button released. Guide plays a high tone to press and a low tone to release. Stop recording to see the final results.")
                }
                DisclosureGroup("Import a video") {
                    Text(
                        "Choose Import Video, then Photos or Files. Use the original high-speed recording. Scrub to just before several presses and try Auto-detect. Adjust the boxes and tap Analyze."
                    )
                    Text("If the export was slowed down, choose the known slowdown factor. Choose Keep file timing if you’re unsure.")
                }
                DisclosureGroup("Read the results") {
                    Text("The median is the middle latency. P95 shows the time within which about 95% of responses occurred. Lower jitter means more consistent timing.")
                    Text("An orange warning triangle on the latency chart marks a frame gap. Check the flagged press in Frame review and compare the unflagged median.")
                }
                DisclosureGroup("Check or correct a press") {
                    Text("Tap a point on the latency chart. Drag the signal timeline to scrub, then pinch to zoom in to individual frames.")
                    Text(
                        "Use Add Input or Add Response for a missed event. Open the press below the chart to move an event or exclude the measurement. Undo reverses the last change."
                    )
                    Text("Detection Settings lets you adjust the boxes or timing. Reprocess replaces the results and clears corrections after confirmation.")
                }
                DisclosureGroup("Compare and share") {
                    Text(
                        "Try Standard and Game Mode under Import Video. Analyze both. In Runs, tap Select, choose Standard first, then Game Mode and tap Compare. The first run is the baseline."
                    )
                    Text("Compare two to six runs. Export CSV includes one row per press. Check original videos for audio and location information before sharing.")
                }
            }
        }
        .navigationTitle("Tutorial")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let movie = try DemoRecording.gameMode.movieURL()
                for stage in Self.steps where images[stage.frame] == nil {
                    let image = try await Replay.image(for: movie, at: Double(stage.frame) / 240)
                    try Task.checkCancellation()
                    images[stage.frame] = image
                }
            } catch {
                if !Task.isCancelled { loadFailed = true }
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let frame = images[step.frame] {
            RegionEditor(
                size: CGSize(width: frame.width, height: frame.height), orientation: .identity,
                regions: $regions
            ) {
                Image(decorative: frame, scale: 1).resizable()
            }
            .aspectRatio(CGFloat(frame.width) / CGFloat(frame.height), contentMode: .fit)
        } else if loadFailed {
            Text("Couldn’t load the example frames.").foregroundStyle(.secondary)
        } else {
            ProgressView().frame(maxWidth: .infinity).aspectRatio(16.0 / 9, contentMode: .fit)
        }
    }
}
