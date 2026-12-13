import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

@Observable
final class LiveSession {
    enum Phase { case starting, framing, metering, locked, recording, saving, saved, failed }
    private(set) var phase = Phase.starting
    private(set) var formats: [CaptureFormat] = []
    private(set) var format = CaptureFormat.diagnostic
    private(set) var camera = CameraCapture()
    private(set) var preview = LivePreview()
    private(set) var lock: CameraLock?
    private(set) var saved: SavedCapture?
    private(set) var problem: String?
    private(set) var elapsed = 0.0
    private(set) var drops = 0
    private(set) var fixtureImage: CGImage?
    var regions = ReplaySession.initialRegions(width: 1920, height: 1080)
    var settings = DetectionSettings()
    var details = RunDetails()
    var rhythm = false
    var muted = false
    var beat = 0

    private var feed: LiveFeed?
    private var monitor: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private let tones = LiveTones()
    #if DEBUG
        private var fixture: FixtureCamera?
    #endif

    private static var deviceModel: String {
        var info = utsname()
        guard uname(&info) == 0 else { return UIDevice.current.model }
        let bytes = withUnsafeBytes(of: &info.machine) { Array($0.prefix { $0 != 0 }) }
        return String(decoding: bytes, as: UTF8.self)
    }

    func start(previous: TestRun?) async {
        do {
            #if DEBUG
                if RunLibrary.testID != nil, let fixture = FixtureCamera() {
                    self.fixture = fixture
                    fixtureImage = try await Replay.image(for: fixture.url, at: 1.5)
                    formats = [fixture.format]
                }
            #endif
            if formats.isEmpty {
                guard CameraCapture.hasCamera, await CameraCapture.requestAccess() else {
                    throw DiagnosticError.unavailable(
                        "Use an iPhone with camera access enabled, or import a video from Runs.")
                }
                formats = await CameraCapture.formats()
            }
            guard let first = formats.first else {
                throw DiagnosticError.unavailable("No supported rear camera format at 60, 120 or 240 fps.")
            }
            let old = previous?.recording.liveCapture?.format
            format = formats.first(where: { $0.fps == old?.fps }) ?? first
            if let previous, previous.recording.width > 0, previous.recording.height > 0,
                previous.analysis.regions.input.fits(
                    width: previous.recording.width, height: previous.recording.height),
                previous.analysis.regions.response.fits(
                    width: previous.recording.width, height: previous.recording.height)
            {
                let from = CaptureFormat(width: previous.recording.width, height: previous.recording.height, fps: 0)
                regions = previous.analysis.regions.rescaled(from: from, to: format)
                settings = previous.analysis.settings
                settings.timeScale = 1
            } else {
                regions = ReplaySession.initialRegions(width: format.width, height: format.height)
            }
            try await open()
        } catch { fail(error) }
    }

    private func open() async throws {
        try Task.checkCancellation()
        camera = CameraCapture(format: format)
        if fixtureImage == nil { try await camera.startPreview() }
        guard !Task.isCancelled else {
            camera.stop()
            return
        }
        phase = .framing
        refreshFeed()
    }

    func reconfigure(_ next: CaptureFormat) {
        guard phase == .framing || phase == .locked else { return }
        phase = .starting
        lock = nil
        monitor?.cancel()
        regions = regions.rescaled(from: format, to: next)
        format = next
        operation = Task {
            await camera.shutdown()
            do { try await open() } catch { fail(error) }
        }
    }

    func refreshFeed() {
        guard phase == .framing || phase == .locked else { return }
        monitor?.cancel()
        feed?.finish()
        preview = LivePreview()
        let next = LiveFeed(regions: regions)
        feed = next
        let locked = phase == .locked
        monitor = Task { [weak self, format, settings] in
            await next.monitor(format: format, settings: settings, locked: locked) { [weak self] value in
                guard let self, !Task.isCancelled else { return }
                if value.count > preview.count, let press = value.last, !muted, phase == .recording {
                    if case .measurement = press.outcome { tones.play(.success) } else { tones.play(.error) }
                }
                preview = value
            }
        }
        #if DEBUG
            if let fixture {
                fixture.monitor(next)
                return
            }
        #endif
        camera.monitor(next)
    }

    func meter() {
        guard phase == .framing else { return }
        phase = .metering
        operation = Task {
            do {
                #if DEBUG
                    if let fixture { lock = fixture.lock } else { lock = try await camera.lock() }
                #else
                    lock = try await camera.lock()
                #endif
                try Task.checkCancellation()
                phase = .locked
                refreshFeed()
            } catch { fail(error) }
        }
    }

    func record(library: RunLibrary) {
        guard phase == .locked, let lock else { return }
        let url = URL.documentsDirectory.appending(path: "Camera-\(UUID()).mov")
        let start = Date()
        phase = .recording
        let previous = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        operation = Task {
            defer {
                UIApplication.shared.isIdleTimerDisabled = previous
                tones.stop()
            }
            do {
                var device = Self.deviceModel
                var stalls = 0
                var previewDrops = 0
                var callback = 0.0
                #if DEBUG
                    if let fixture {
                        device = "Simulator fixture"
                        try await fixture.record(to: url) { seconds in self.elapsed = seconds }
                    }
                #endif
                if fixtureImage == nil {
                    for try await metrics in camera.record(to: url) {
                        elapsed = metrics.elapsed
                        drops = metrics.cameraDrops
                        stalls = metrics.writerStalls
                        previewDrops = metrics.previewDrops
                        callback = metrics.maxCallbackMS
                    }
                }
                phase = .saving
                await monitor?.value
                let capture = LiveCapture(
                    format: format, lock: lock, setup: preview.setup, cameraDrops: drops,
                    writerStalls: stalls, previewDrops: previewDrops, maxCallbackMS: callback)
                let result = SavedCapture(
                    url: url, date: start, device: device, capture: capture,
                    regions: regions, settings: settings, details: details)
                saved = result
                phase = .saved
                library.finishLive(result)
            } catch { fail(error) }
        }
    }

    func stop() {
        if phase == .recording {
            phase = .saving
            #if DEBUG
                fixture?.stop()
            #endif
            camera.stop()
        } else if phase != .saving {
            operation?.cancel()
            monitor?.cancel()
            feed?.finish()
            camera.stop()
        }
    }

    func background() {
        stop()
        if phase != .saving && phase != .saved {
            phase = .failed
            problem = "Preview stopped. Return to Runs to start again."
        }
    }

    private func fail(_ error: Error) {
        guard !Task.isCancelled else { return }
        phase = .failed
        problem = error.localizedDescription
        stop()
    }

    func guide() async {
        guard rhythm, phase == .recording else { return }
        let start = ContinuousClock.now
        while !Task.isCancelled && phase == .recording {
            beat = Int(start.duration(to: .now).components.seconds)
            if !muted { tones.play(beat.isMultiple(of: 2) ? .release : .press) }
            do { try await Task.sleep(until: start + .seconds(beat + 1), clock: .continuous) } catch { return }
        }
    }
}
