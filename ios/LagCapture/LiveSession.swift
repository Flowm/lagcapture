import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

@Observable
final class LiveSession {
    enum Phase { case suspended, starting, framing, metering, locked, recording, saving, saved, failed }
    private(set) var phase = Phase.suspended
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
    var regions = LiveSession.initialRegions(width: 1920, height: 1080)
    var settings = DetectionSettings()
    var details = RunDetails()
    var rhythm = false
    var rotation = CameraRotation.portrait
    private var recordingStart = ContinuousClock.now
    var beat = 0

    private var configured = false
    private var restoreLock = false
    private var feed: LiveFeed?
    private var monitor: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private let tones = LiveTones()
    private var finalization: UIBackgroundTaskIdentifier = .invalid

    private func protectFinalization() {
        guard finalization == .invalid else { return }
        finalization = UIApplication.shared.beginBackgroundTask(withName: "Finish camera movie") { [weak self] in
            self?.endFinalization()
        }
    }

    private func endFinalization() {
        guard finalization != .invalid else { return }
        UIApplication.shared.endBackgroundTask(finalization)
        finalization = .invalid
    }
    #if DEBUG
        private var fixture: FixtureCamera?
    #endif

    private static func initialRegions(width: Int, height: Int) -> FrameRegions {
        let w = max(1, width * 3 / 8)
        let h = max(1, height / 6)
        func region(center: Int) -> FrameRegion {
            FrameRegion(x: min(width - w, max(0, center - w / 2)), y: (height - h) / 2, width: w, height: h)
        }
        return FrameRegions(input: region(center: width / 4), response: region(center: width * 3 / 4))
    }

    private static var deviceModel: String {
        var info = utsname()
        guard uname(&info) == 0 else { return UIDevice.current.model }
        let bytes = withUnsafeBytes(of: &info.machine) { Array($0.prefix { $0 != 0 }) }
        return String(decoding: bytes, as: UTF8.self)
    }

    func resume(previous: TestRun?) {
        guard phase == .suspended else { return }
        phase = .starting
        let previousCamera = camera
        operation = Task {
            await previousCamera.shutdown()
            do {
                try Task.checkCancellation()
                if !configured { try await configure(previous: previous) }
                try await open()
                if restoreLock && !Task.isCancelled {
                    restoreLock = false
                    meter()
                }
            } catch { fail(error) }
        }
    }

    private func configure(previous: TestRun?) async throws {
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
        try Task.checkCancellation()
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
            regions = Self.initialRegions(width: format.width, height: format.height)
        }
        configured = true
    }

    private func open() async throws {
        try Task.checkCancellation()
        let next = CameraCapture(format: format)
        camera = next
        if fixtureImage == nil { try await next.startPreview() }
        if Task.isCancelled {
            next.stop()
            throw CancellationError()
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
        let previousCamera = camera
        operation = Task {
            await previousCamera.shutdown()
            do { try await open() } catch { fail(error) }
        }
    }

    func refreshFeed() {
        guard phase == .framing || phase == .locked else { return }
        monitor?.cancel()
        feed?.finish()
        preview = LivePreview()
        let next = LiveFeed(regions: regions, needsBackground: settings.flickerCompensation)
        feed = next
        let locked = phase == .locked
        monitor = Task { [weak self, format, settings] in
            await next.monitor(format: format, settings: settings, locked: locked) { [weak self] value in
                guard let self, !Task.isCancelled else { return }
                if value.count > preview.count, let press = value.last, rhythm, phase == .recording {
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
                let result: CameraLock
                #if DEBUG
                    if let fixture { result = fixture.lock } else { result = try await camera.lock() }
                #else
                    result = try await camera.lock()
                #endif
                try Task.checkCancellation()
                lock = result
                phase = .locked
                refreshFeed()
            } catch { fail(error) }
        }
    }

    func record(library: RunLibrary) {
        guard phase == .locked, let lock else { return }
        let url = library.captureDirectory.appending(path: "Camera-\(UUID()).mov")
        let start = Date()
        let rotation = rotation
        recordingStart = .now
        phase = .recording
        let previous = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        operation = Task {
            defer {
                endFinalization()
                UIApplication.shared.isIdleTimerDisabled = previous
                tones.stop()
            }
            do {
                var device = Self.deviceModel
                #if DEBUG
                    if fixture != nil { device = "Simulator fixture" }
                #endif
                var provisional = LiveCapture(
                    format: format, lock: lock, setup: preview.setup, cameraDrops: 0,
                    writerStalls: 0, previewDrops: 0, maxCallbackMS: 0)
                provisional.incomplete = true
                try FileManager.default.createDirectory(at: library.captureDirectory, withIntermediateDirectories: true)
                try SavedCapture(
                    url: url, date: start, device: device, capture: provisional, regions: regions,
                    settings: settings, details: details).checkpoint()
                var stalls = 0
                var previewDrops = 0
                var callback = 0.0
                #if DEBUG
                    if let fixture {
                        try await fixture.record(to: url) { seconds in self.elapsed = seconds }
                    }
                #endif
                if fixtureImage == nil {
                    for try await metrics in camera.record(to: url, rotation: rotation) {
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
                try result.checkpoint()
                saved = result
                phase = .saved
                library.finishLive(result)
            } catch { fail(error) }
        }
    }

    func stop() {
        tones.stop()
        if phase == .recording {
            protectFinalization()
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

    func suspend() {
        switch phase {
        case .framing, .metering, .locked, .starting:
            if phase == .locked || phase == .metering { restoreLock = true }
            stop()
            lock = nil
            preview = LivePreview()
            phase = .suspended
        case .recording:
            // Finish this movie. Returning to the app must never start another recording.
            stop()
        case .saving:
            protectFinalization()
        case .suspended, .saved, .failed:
            break
        }
    }

    private func fail(_ error: Error) {
        guard !Task.isCancelled else { return }
        phase = .failed
        problem = error.localizedDescription
        stop()
    }

    func toggleGuide() {
        rhythm.toggle()
        if !rhythm { tones.stop() } else if phase != .recording { tones.play(.press) }
    }

    func guide() async {
        guard rhythm, phase == .recording else { return }
        let start = recordingStart
        while !Task.isCancelled && rhythm && phase == .recording {
            beat = Int(start.duration(to: .now).components.seconds)
            tones.play(beat.isMultiple(of: 2) ? .release : .press)
            do { try await Task.sleep(until: start + .seconds(beat + 1), clock: .continuous) } catch { return }
        }
    }
}
