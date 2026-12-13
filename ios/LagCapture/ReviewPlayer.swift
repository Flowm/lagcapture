import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct ReviewPlayer: View {
    let run: TestRun
    let library: RunLibrary
    @State private var movie: ReviewMovie?
    @State private var player: AVPlayer?
    @State private var frame = 0
    @State private var selected = 0
    @State private var playing = false
    @State private var still: CGImage?
    @State private var problem: String?
    @State private var saving = false
    @State private var loadedFrame: Int?

    private var presses: [Press] { run.analysis.presses }
    private var events: [Int] {
        Array(Set(presses.compactMap { $0.input?.frame } + run.responses.map(\.frame))).sorted()
    }

    var body: some View {
        Group {
            if let movie, let player {
                ScrollView {
                    VStack(spacing: 14) {
                        video(player)
                        transport(movie, player)
                        SignalCharts(run: run, trace: movie.trace, frame: frame)
                        if !playing { corrections(movie.trace) }
                    }.padding(.horizontal)
                }
                .task(id: playing ? -1 : frame) {
                    if playing {
                        await play(movie, player)
                    } else {
                        let requested = frame
                        do {
                            let image = try await movie.image(at: requested)
                            try Task.checkCancellation()
                            still = image
                            loadedFrame = requested
                        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
                    }
                }
            } else if let problem {
                ContentUnavailableView("Cannot open movie", systemImage: "film", description: Text(problem))
            } else {
                ProgressView("Reading frame signals…")
            }
        }
        .navigationTitle("Frame review")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { player?.pause() }
        .task {
            do {
                let url = try await library.store.movie(for: run)
                let movie = try await ReviewMovie(url: url, run: run)
                try Task.checkCancellation()
                let player = AVPlayer(url: url)
                player.isMuted = true
                self.player = player
                self.movie = movie
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
        .alert(
            "Frame review",
            isPresented: Binding(
                get: { problem != nil && movie != nil },
                set: { if !$0 { problem = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func play(_ movie: ReviewMovie, _ player: AVPlayer) async {
        let points = movie.trace.points
        let first = frame == points.count - 1 ? 0 : frame
        let time = CMTime(seconds: points[first].stamp.presentationTime, preferredTimescale: 1_000_000_000)
        await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        guard !Task.isCancelled else { return }
        player.play()
        defer { player.pause() }
        while !Task.isCancelled {
            if player.status == .failed {
                problem = player.error?.localizedDescription ?? "Playback failed."
                playing = false
                return
            }
            frame = movie.trace.frame(atPresentationTime: player.currentTime().seconds)
            if frame == points.count - 1 {
                playing = false
                return
            }
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
        }
    }

    private func video(_ player: AVPlayer) -> some View {
        let info = run.recording
        let size = CGSize(width: info.width, height: info.height)
        let projected = CGRect(origin: .zero, size: size).applying(info.transform)
        return GeometryReader { proxy in
            let map = VideoGeometry(size: size, orientation: info.transform, viewport: proxy.size)
            ZStack(alignment: .topLeading) {
                Color.black
                PlayerSurface(player: player).opacity(playing ? 1 : 0)
                if !playing {
                    if let still, loadedFrame == frame {
                        Image(decorative: still, scale: 1).resizable().scaledToFit()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    } else {
                        ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                ForEach(run.regions, id: \.role) { region in
                    let rect = map.display(region.rect)
                    Rectangle().strokeBorder(region.role == .input ? Color.mint : .orange, lineWidth: 2)
                        .frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
                }
                HStack {
                    if presses.contains(where: { $0.input?.frame == frame }) { badge("Input", .mint) }
                    if run.responses.contains(where: { $0.frame == frame }) { badge("Response", .orange) }
                }.padding(8)
            }.clipShape(RoundedRectangle(cornerRadius: 12))
        }.aspectRatio(projected.width / projected.height, contentMode: .fit).frame(maxHeight: 340)
    }

    private func badge(_ name: String, _ color: Color) -> some View {
        Text(name).font(.caption.bold()).foregroundStyle(.black).padding(5).background(color, in: Capsule())
    }

    private func seek(_ index: Int) {
        playing = false
        player?.pause()
        frame = index
        if let match = presses.firstIndex(where: { $0.input?.frame == index || $0.response?.frame == index }) {
            selected = match
        }
    }

    private func transport(_ movie: ReviewMovie, _ player: AVPlayer) -> some View {
        let last = movie.trace.points.count - 1
        let previous = events.last { $0 < frame }
        let next = events.first { $0 > frame }
        return VStack(spacing: 4) {
            HStack {
                Text("Frame \(frame) / \(last)").accessibilityIdentifier("Current frame")
                Spacer()
                Text(milliseconds(movie.trace.points[frame].stamp.measurementTime))
            }.font(.caption.monospacedDigit())
            if last > 0 {
                Slider(
                    value: Binding(get: { Double(frame) }, set: { seek(Int($0)) }),
                    in: 0...Double(last), step: 1
                ).accessibilityLabel("Frame")
            }
            HStack {
                control("Previous event", "backward.end.fill") { if let previous { seek(previous) } }.disabled(
                    previous == nil)
                control("Previous frame", "backward.frame.fill") { seek(max(0, frame - 1)) }.disabled(frame == 0)
                control(playing ? "Pause" : "Play", playing ? "pause.fill" : "play.fill") {
                    if playing { player.pause() }
                    playing.toggle()
                }.buttonStyle(.borderedProminent)
                control("Next frame", "forward.frame.fill") { seek(min(last, frame + 1)) }.disabled(frame == last)
                control("Next event", "forward.end.fill") { if let next { seek(next) } }.disabled(next == nil)
            }.buttonStyle(.bordered)
        }
    }

    private func control(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(maxWidth: .infinity) }.accessibilityLabel(name)
    }

    private func corrections(_ trace: ReviewTrace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Corrections").font(.headline)
                Spacer()
                if !presses.isEmpty {
                    Picker("Press", selection: $selected) {
                        ForEach(presses.indices, id: \.self) { i in Text("Press \(i+1)").tag(i) }
                    }
                }
            }
            if presses.indices.contains(selected) {
                let press = presses[selected]
                let number = selected + 1
                Text(press.displayOutcome).font(.subheadline)
                if case .measurement = press.outcome {
                    Button(press.excluded ? "Include Measurement" : "Exclude Measurement") {
                        apply([press.excluded ? .include(press: number) : .exclude(press: number)], trace)
                    }
                }
                if case .rejected = press.outcome {
                    if let crossing = trace.suggestedInput(for: press) {
                        Button("Accept at estimated frame \(crossing.frame)") {
                            apply([.accept(press: number, inputFrame: nil)], trace)
                        }
                    } else {
                        Text("No usable Hold. Step to the Input Event to accept this Press.").font(.caption)
                    }
                    Button("Accept using frame \(frame)") { apply([.accept(press: number, inputFrame: frame)], trace) }
                }
                if let input = press.input {
                    eventControls("Input", event: input, kind: .input, trace: trace)
                    if let response = press.response {
                        eventControls("Response", event: response, kind: .response, trace: trace)
                    } else {
                        Button("Set Response here") {
                            apply(
                                [
                                    .add(event: .response, frame: frame),
                                    .pair(inputFrame: input.frame, responseFrame: frame),
                                ], trace)
                        }
                    }
                    Menu("Change pairing") {
                        ForEach(run.responses, id: \.frame) { event in
                            Button("Response · frame \(event.frame)") {
                                apply([.pair(inputFrame: input.frame, responseFrame: event.frame)], trace)
                            }.disabled(press.response?.frame == event.frame)
                        }
                    }.disabled(run.responses.isEmpty)
                }
            }
            Menu("Add event at frame \(frame)") {
                Button("Input") { apply([.add(event: .input, frame: frame)], trace) }
                Button("Response") { apply([.add(event: .response, frame: frame)], trace) }
            }
            ForEach(run.unpairedResponses ?? [], id: \.frame) { event in
                Menu("Unpaired Response · frame \(event.frame)") {
                    Button("Go to event") { seek(event.frame) }
                    Button("Move here") { apply([.moveResponse(from: event.frame, to: frame)], trace) }
                    Button("Delete", role: .destructive) { apply([.removeResponse(frame: event.frame)], trace) }
                }
            }
            Text(
                "Select a Press, step to a frame, then choose an event to move or delete. Pair added Responses using Change pairing."
            )
            .font(.caption).foregroundStyle(.secondary)
        }.buttonStyle(.bordered).padding().background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
            .disabled(saving || loadedFrame != frame)
    }

    private func eventControls(_ label: String, event: Event, kind: Correction.Kind, trace: ReviewTrace) -> some View {
        HStack {
            Button("\(label) · \(event.frame)") { seek(event.frame) }
            Spacer()
            Menu("Edit \(label)") {
                Button("Move to frame \(frame)") {
                    apply([.move(press: selected + 1, event: kind, frame: frame)], trace)
                }
                Button("Delete \(label)", role: .destructive) {
                    apply([.delete(press: selected + 1, event: kind)], trace)
                }
            }
        }
    }

    private func apply(_ changes: [Correction], _ trace: ReviewTrace) {
        saving = true
        Task {
            defer { saving = false }
            do {
                let updated = try changes.reduce(run) { try $0.applying($1, trace: trace) }
                try await library.save(updated)
                selected =
                    updated.analysis.presses.firstIndex { $0.input?.frame == frame || $0.response?.frame == frame }
                    ?? min(selected, max(0, updated.analysis.presses.count - 1))
            } catch { problem = error.localizedDescription }
        }
    }
}

private struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        (surface.layer as? AVPlayerLayer)?.player = player
        return surface
    }
    func updateUIView(_ uiView: Surface, context: Context) {}
}
