import LagCaptureCore
import LagCaptureMedia
import SwiftUI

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
