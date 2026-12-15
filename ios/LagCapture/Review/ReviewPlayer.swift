import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

struct ReviewPlayer: View {
    let run: TestRun
    let library: RunLibrary
    @State private var movie: ReviewMovie?
    @State private var overview: SignalOverview?
    @State private var player: AVPlayer?
    @State private var frame = 0
    @State private var selected = 0
    private static let speeds: [Float] = [0.125, 0.25, 0.5, 1, 1.5, 2]
    @State private var speedIndex = 3
    @State private var playing = false
    @State private var startingPlayback = false
    @State private var scrubbing = false
    @State private var still: CGImage?
    @State private var problem: String?
    @State private var saving = false
    @State private var edit: FrameEdit?
    @State private var expanded = false
    let initialPress: Int?
    @State private var confirmingReset = false
    @State private var loadedFrame: Int?

    private enum Display: Equatable {
        case playback
        case scrub
        case still(Int)
    }

    private var display: Display {
        if playing { return .playback }
        return scrubbing ? .scrub : .still(frame)
    }

    private var presses: [Press] { run.analysis.presses }

    var body: some View {
        Group {
            if let movie, let player, let overview {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 10) {
                            video(player).id("video")
                            transport(player)
                            SignalChart(
                                run: run, trace: movie.trace, overview: overview, frame: frame, seek: seek,
                                scrubbing: $scrubbing)
                            if let edit {
                                frameChoice(edit, movie.trace)
                            } else {
                                quickActions(movie.trace)
                                pressNavigation(movie.trace)
                            }
                            if expanded && !playing && edit == nil {
                                CorrectionPanel(
                                    run: run, trace: movie.trace, selected: $selected,
                                    seek: { index in
                                        seek(index)
                                        withAnimation { proxy.scrollTo("video", anchor: .top) }
                                    },
                                    begin: { change, index in
                                        expanded = false
                                        edit = change
                                        seek(index)
                                        withAnimation { proxy.scrollTo("video", anchor: .top) }
                                    },
                                    apply: { apply($0, movie.trace) }
                                )
                                .id("corrections")
                                .disabled(saving)
                                .onAppear { withAnimation { proxy.scrollTo("corrections", anchor: .bottom) } }
                            }
                        }.padding(.horizontal)
                    }
                }
                .task(id: display) { [display] in
                    switch display {
                    case .scrub:
                        // Let each seek finish before requesting the latest frame.
                        // Cancelling on every pan event can starve the decoder.
                        var shown: Int?
                        while !Task.isCancelled {
                            if shown == frame {
                                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                                continue
                            }
                            shown = frame
                            let time = movie.trace.points[frame].stamp.presentationTime
                            await player.seek(
                                to: CMTime(seconds: time, preferredTimescale: 1_000_000_000),
                                toleranceBefore: .zero, toleranceAfter: .zero)
                        }
                    case .playback:
                        expanded = false
                        await play(movie, player)
                    case .still(let requested):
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
        .toolbar {
            if let movie, run.canUndo || run.canRedo {
                Menu("Edit history", systemImage: "clock.arrow.circlepath") {
                    Button("Undo") { history(false, movie.trace) }.disabled(!run.canUndo)
                    Button("Redo") { history(true, movie.trace) }.disabled(!run.canRedo)
                    Button("Reset corrections", role: .destructive) { confirmingReset = true }
                }.disabled(saving || playing || edit != nil)
            }
        }
        .confirmationDialog(
            "Restore the run to before your edits and clear undo history?",
            isPresented: $confirmingReset, titleVisibility: .visible
        ) {
            Button("Reset corrections", role: .destructive) { save(run.restoringBaseline()) }
        }
        .task {
            guard movie == nil else { return }
            do {
                let url = try await library.store.movie(for: run)
                let movie = try await ReviewMovie(url: url, run: run)
                try Task.checkCancellation()
                let player = AVPlayer(url: url)
                player.isMuted = true
                self.player = player
                self.overview = SignalOverview(movie.trace, settings: run.analysis.settings)
                if let initialPress, presses.indices.contains(initialPress) {
                    let press = presses[initialPress]
                    let target = movie.trace.start(of: press)
                    if movie.trace.points.indices.contains(target) {
                        frame = target
                        selected = initialPress
                    }
                }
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
        guard !Task.isCancelled, playing else { return }
        startingPlayback = false
        player.playImmediately(atRate: Self.speeds[speedIndex])
        defer { player.pause() }
        while playing && !Task.isCancelled {
            if player.status == .failed {
                problem = player.error?.localizedDescription ?? "Playback failed."
                playing = false
                return
            }
            frame = movie.trace.frame(atPresentationTime: player.currentTime().seconds)
            selectPress(at: frame)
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
                PlayerSurface(player: player).opacity(playing || scrubbing ? 1 : 0)
                if !playing && !scrubbing {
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
        }.aspectRatio(projected.width / projected.height, contentMode: .fit).frame(maxHeight: 360)
    }

    private func badge(_ name: String, _ color: Color) -> some View {
        Text(name).font(.caption.bold()).foregroundStyle(.black).padding(5).background(color, in: Capsule())
    }

    private func seek(_ index: Int) {
        if playing {
            playing = false
            player?.pause()
        }
        frame = index
        if edit == nil { selectPress(at: index) }
    }

    private func pauseAtCurrentFrame() {
        guard playing, let player, let movie else { return }
        player.pause()
        let seconds = player.currentTime().seconds
        seek(!startingPlayback && seconds.isFinite ? movie.trace.frame(atPresentationTime: seconds) : frame)
    }

    private func selectPress(at index: Int) {
        guard let movie else { return }
        selected = presses.lastIndex { movie.trace.start(of: $0) <= index } ?? 0
    }

    private func transport(_ player: AVPlayer) -> some View {
        let speed = Self.speeds[speedIndex].formatted() + "×"
        return HStack {
            Button("Slower", systemImage: "tortoise.fill") { speedIndex -= 1 }
                .labelStyle(.iconOnly).disabled(speedIndex == 0)
            Button {
                if playing {
                    pauseAtCurrentFrame()
                } else {
                    startingPlayback = true
                    playing = true
                }
            } label: {
                HStack {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                    Text(speed).monospacedDigit()
                }.frame(maxWidth: .infinity)
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            .accessibilityValue(speed)
            .buttonStyle(.borderedProminent)
            Button("Faster", systemImage: "hare.fill") { speedIndex += 1 }
                .labelStyle(.iconOnly).disabled(speedIndex == Self.speeds.count - 1)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(edit != nil || scrubbing)
        .onChange(of: speedIndex) { _, index in
            if playing && player.rate != 0 { player.rate = Self.speeds[index] }
        }
    }

    @ViewBuilder private func pressNavigation(_ trace: ReviewTrace) -> some View {
        if !presses.isEmpty || run.unpairedResponses != nil {
            let previous = presses.last { trace.start(of: $0) < frame }
            let next = presses.first { trace.start(of: $0) > frame }
            HStack {
                if !presses.isEmpty {
                    Button("Previous Press", systemImage: "backward.end.fill") {
                        if let previous { seek(trace.start(of: previous)) }
                    }.labelStyle(.iconOnly).disabled(previous == nil)
                }
                Button {
                    withAnimation { expanded.toggle() }
                } label: {
                    HStack {
                        Image(systemName: "slider.horizontal.3")
                        VStack(spacing: 2) {
                            if presses.indices.contains(selected) {
                                Text("Press \(selected + 1)")
                                Text(presses[selected].displayOutcome).font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Unpaired responses")
                            }
                        }.frame(maxWidth: .infinity)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium)).contentShape(Rectangle())
                }
                .accessibilityIdentifier("Correct events")
                .accessibilityHint("Show or hide event corrections")
                .buttonStyle(.borderless)
                .disabled(playing)
                if !presses.isEmpty {
                    Button("Next Press", systemImage: "forward.end.fill") {
                        if let next { seek(trace.start(of: next)) }
                    }.labelStyle(.iconOnly).disabled(next == nil)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(scrubbing || saving)
        }
    }

    private func quickActions(_ trace: ReviewTrace) -> some View {
        HStack(spacing: 8) {
            Button {
                add(.input, trace)
            } label: {
                Label("Add Input", systemImage: "plus").frame(maxWidth: .infinity)
            }.tint(.lagoon).disabled(!playing && presses.contains { $0.input?.frame == frame })
            Button {
                add(.response, trace)
            } label: {
                Label("Add Response", systemImage: "plus").frame(maxWidth: .infinity)
            }.tint(.orange).disabled(!playing && run.responses.contains { $0.frame == frame })
            Button("Undo", systemImage: "arrow.uturn.backward") {
                history(false, trace)
            }.labelStyle(.iconOnly).disabled(!run.canUndo || playing)
        }
        .font(.subheadline.weight(.medium)).buttonStyle(.bordered)
        .disabled(scrubbing || saving || (playing ? startingPlayback : loadedFrame != frame))
    }

    private func add(_ kind: Correction.Kind, _ trace: ReviewTrace) {
        pauseAtCurrentFrame()
        do {
            try save(run.recordingEdit(run.addingEvent(kind, at: frame, trace: trace)))
        } catch { problem = error.localizedDescription }
    }

    private func frameChoice(_ change: FrameEdit, _ trace: ReviewTrace) -> some View {
        let changes = change.changes(at: frame)
        return VStack(spacing: 8) {
            Text(change.title).font(.headline)
            Text("Pinch to zoom, then drag to the exact frame.").font(.caption).foregroundStyle(
                .secondary)
            HStack {
                Button("Cancel") { edit = nil }.buttonStyle(.bordered)
                Button("Use frame \(frame)") { apply(changes, trace) }
                    .buttonStyle(.borderedProminent).disabled(scrubbing || loadedFrame != frame || changes.isEmpty)
            }
        }.disabled(saving).frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(Color.lagoon.opacity(0.1), in: RoundedRectangle(cornerRadius: 15))
    }

    private func apply(_ changes: [Correction], _ trace: ReviewTrace) {
        do {
            try save(run.recordingEdit(changes.reduce(run) { try $0.applying($1, trace: trace) }))
        } catch { problem = error.localizedDescription }
    }

    private func history(_ redo: Bool, _ trace: ReviewTrace) {
        do { try save(run.changingHistory(redo: redo, trace: trace)) } catch { problem = error.localizedDescription }
    }

    private func save(_ updated: TestRun) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await library.save(updated)
                edit = nil
                if updated.analysis.presses.isEmpty && updated.unpairedResponses == nil { expanded = false }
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
