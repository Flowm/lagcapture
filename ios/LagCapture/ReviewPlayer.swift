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
    @State private var playing = false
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
        case scrub(Int)
        case still(Int)
    }

    private var display: Display {
        if playing { return .playback }
        return scrubbing ? .scrub(frame) : .still(frame)
    }

    private var presses: [Press] { run.analysis.presses }
    private var events: [Int] {
        Array(Set(presses.compactMap { $0.input?.frame } + run.responses.map(\.frame))).sorted()
    }

    var body: some View {
        Group {
            if let movie, let player, let overview {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 10) {
                            video(player).id("video")
                            transport(movie, player)
                            SignalChart(
                                run: run, trace: movie.trace, overview: overview, frame: frame, seek: seek,
                                scrubbing: $scrubbing)
                            if let edit {
                                frameChoice(edit, movie.trace)
                            } else {
                                quickActions(movie.trace)
                            }
                            if !playing && edit == nil && (!presses.isEmpty || run.unpairedResponses != nil) {
                                Button {
                                    withAnimation { expanded.toggle() }
                                } label: {
                                    HStack {
                                        Image(systemName: "slider.horizontal.3")
                                        if presses.indices.contains(selected) {
                                            Text("Press \(selected + 1)")
                                            Spacer()
                                            Text(presses[selected].displayOutcome).foregroundStyle(.secondary)
                                        } else {
                                            Text("Unpaired responses")
                                            Spacer()
                                        }
                                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .font(.subheadline.weight(.medium)).padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .accessibilityIdentifier("Correct events")
                                .accessibilityHint("Show or hide event corrections")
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
                    case .scrub(let index):
                        let time = movie.trace.points[index].stamp.presentationTime
                        await player.seek(
                            to: CMTime(seconds: time, preferredTimescale: 1_000_000_000),
                            toleranceBefore: .zero, toleranceAfter: .zero)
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
        .confirmationDialog("Restore the run to before your edits and clear undo history?",
            isPresented: $confirmingReset, titleVisibility: .visible) {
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
                    let target = press.input?.frame ?? movie.trace.frame(atMeasurementTime: press.travel.lowerBound)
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
        playing = false
        player?.pause()
        frame = index
        if edit == nil { selectPress(at: index) }
    }

    private func selectPress(at index: Int) {
        guard let movie else { return }
        let time = movie.trace.points[index].stamp.measurementTime
        selected = presses.lastIndex { ($0.input?.time ?? $0.travel.lowerBound) <= time } ?? 0
    }

    private func transport(_ movie: ReviewMovie, _ player: AVPlayer) -> some View {
        let last = movie.trace.points.count - 1
        let previous = events.last { $0 < frame }
        let next = events.first { $0 > frame }
        return VStack(spacing: 4) {
            HStack {
                Button("−10") { seek(max(0, frame - 10)) }.disabled(frame == 0)
                    .accessibilityLabel("Back ten frames")
                Text("Frame \(frame) / \(last)").accessibilityIdentifier("Current frame")
                Spacer()
                Text(milliseconds(movie.trace.points[frame].stamp.measurementTime))
                Button("+10") { seek(min(last, frame + 10)) }.disabled(frame == last)
                    .accessibilityLabel("Forward ten frames")
            }.font(.caption.monospacedDigit())
            HStack {
                control("Previous event", "backward.end.fill") { if let previous { seek(previous) } }.disabled(
                    previous == nil)
                control("Previous frame", "backward.frame.fill") { seek(max(0, frame - 1)) }.disabled(frame == 0)
                control(playing ? "Pause" : "Play", playing ? "pause.fill" : "play.fill") {
                    if playing { player.pause() }
                    playing.toggle()
                }.buttonStyle(.borderedProminent).disabled(edit != nil)
                control("Next frame", "forward.frame.fill") { seek(min(last, frame + 1)) }.disabled(frame == last)
                control("Next event", "forward.end.fill") { if let next { seek(next) } }.disabled(next == nil)
            }.buttonStyle(.bordered)
        }
    }

    private func control(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(maxWidth: .infinity) }.accessibilityLabel(name)
    }

    private func quickActions(_ trace: ReviewTrace) -> some View {
        HStack(spacing: 8) {
            Button {
                add(.input, trace)
            } label: {
                Label("Add Input", systemImage: "plus").frame(maxWidth: .infinity)
            }.tint(.lagoon).disabled(presses.contains { $0.input?.frame == frame })
            Button {
                add(.response, trace)
            } label: {
                Label("Add Response", systemImage: "plus").frame(maxWidth: .infinity)
            }.tint(.orange).disabled(run.responses.contains { $0.frame == frame })
            Button("Undo", systemImage: "arrow.uturn.backward") {
                history(false, trace)
            }.labelStyle(.iconOnly).disabled(!run.canUndo || playing)
        }
        .font(.subheadline.weight(.medium)).buttonStyle(.bordered)
        .disabled(scrubbing || saving || (!playing && loadedFrame != frame))
    }

    private func add(_ kind: Correction.Kind, _ trace: ReviewTrace) {
        if playing { seek(frame) }
        do {
            try save(run.recordingEdit(run.addingEvent(kind, at: frame, trace: trace)))
        } catch { problem = error.localizedDescription }
    }

    private func frameChoice(_ change: FrameEdit, _ trace: ReviewTrace) -> some View {
        let changes = change.changes(at: frame)
        return VStack(spacing: 8) {
            Text(change.title).font(.headline)
            Text("Step or drag the timeline to select the frame.").font(.caption).foregroundStyle(
                .secondary)
            HStack {
                Button("Cancel") { edit = nil }.buttonStyle(.bordered)
                Button("Use frame \(frame)") { apply(changes, trace) }
                    .buttonStyle(.borderedProminent).disabled(loadedFrame != frame || changes.isEmpty)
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
        do { try save(run.changingHistory(redo: redo, trace: trace)) }
        catch { problem = error.localizedDescription }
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
