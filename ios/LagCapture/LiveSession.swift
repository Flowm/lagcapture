import AVFoundation
import LagCaptureCore
import LagCaptureMedia
import SwiftUI

@Observable
final class LiveSession {
    enum Phase { case suspended, starting, framing, metering, locked, recording, resetting, saving, saved, failed }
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
    var regions = CameraRotation.portrait.liveRegions(for: .diagnostic)
    var settings = DetectionSettings()
    var details = RunDetails()
    var rhythm = false
    var rotation = CameraRotation.portrait {
        didSet {
            // The camera reports its actual orientation when the preview attaches.
            // User-placed boxes stay on their sensor pixels through rotations.
            if rotation != oldValue, phase == .framing, regions == oldValue.liveRegions(for: format) {
                regions = rotation.liveRegions(for: format)
            }
        }
    }
    private(set) var recordingStart = ContinuousClock.now
    private(set) var guidePress = false

    private var configured = false
    private var restoreLock = false
    private var awaitingSetup: SavedCapture?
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

    private static var deviceModel: String {
        var info = utsname()
        guard uname(&info) == 0 else { return UIDevice.current.model }
        let bytes = withUnsafeBytes(of: &info.machine) { Array($0.prefix { $0 != 0 }) }
        return String(decoding: bytes, as: UTF8.self)
    }

    func resume(defaults: DetectionSettings) {
        guard phase == .suspended else { return }
        phase = .starting
        let previousCamera = camera
        operation = Task {
            await previousCamera.shutdown()
            do {
                try Task.checkCancellation()
                if !configured { try await configure(defaults: defaults) }
                try await open()
                if restoreLock && !Task.isCancelled {
                    restoreLock = false
                    meter()
                }
            } catch { fail(error) }
        }
    }

    private func configure(defaults: DetectionSettings) async throws {
        #if DEBUG
            if RunLibrary.testID != nil, let fixture = FixtureCamera() {
                self.fixture = fixture
                fixtureImage = try await Replay.image(for: fixture.url, at: 1.5)
                formats = fixture.formats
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
        guard let selected = formats.first else {
            throw DiagnosticError.unavailable("No supported rear camera format at 60, 120 or 240 fps.")
        }
        format = selected
        regions = rotation.liveRegions(for: selected)
        settings = defaults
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

    func discoverRegions() async throws -> FrameRegions? {
        #if DEBUG
            if let fixture { return try await Replay.discoverRegions(fixture.url) }
        #endif
        return try await camera.discoverRegions()
    }

    func reconfigure(_ next: CaptureFormat) {
        guard phase == .framing || phase == .locked else { return }
        phase = .starting
        lock = nil
        monitor?.cancel()
        regions = regions == rotation.liveRegions(for: format)
            ? rotation.liveRegions(for: next) : regions.rescaled(from: format, to: next)
        format = next
        let previousCamera = camera
        operation = Task {
            await previousCamera.shutdown()
            do { try await open() } catch { fail(error) }
        }
    }

    func refreshFeed(keeping setup: SetupCheck? = nil) {
        guard phase == .framing || phase == .locked else { return }
        monitor?.cancel()
        feed?.finish()
        preview = LivePreview(setup: setup)
        let next = LiveFeed(regions: regions, needsBackground: settings.flickerCompensation)
        feed = next
        let locked = phase == .locked
        monitor = Task { [weak self, format, settings] in
            await next.monitor(format: format, settings: settings, locked: locked, initialSetup: setup) { [weak self] value in
                guard let self, !Task.isCancelled else { return }
                if value.count > preview.count, let press = value.last, rhythm, phase == .recording {
                    if case .measurement = press.outcome { tones.play(.success) } else { tones.play(.error) }
                }
                preview = value
                if let pending = awaitingSetup, let setup = value.setup {
                    awaitingSetup = nil
                    // A final checkpoint retries this write on stop or interruption.
                    _ = try? pending.checkpoint(setup: setup, metrics: nil, incomplete: true)
                }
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
        let previous = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        // Enqueue the writer before a Stop or background event can reach the camera queue.
        operation = Task.immediate {
            defer {
                endFinalization()
                UIApplication.shared.isIdleTimerDisabled = previous
                tones.stop()
            }
            do {
                try FileManager.default.createDirectory(at: library.captureDirectory, withIntermediateDirectories: true)
                while !Task.isCancelled {
                    beginTake()
                    if let result = try await captureTake(in: library.captureDirectory, lock: lock) {
                        saved = result
                        phase = .saved
                        library.finishLive(result)
                        return
                    }
                    // The discarded writer is gone. Start a new detector on the same locked session.
                    try Task.checkCancellation()
                    guard phase == .resetting else { return }
                    phase = .locked
                    refreshFeed(keeping: preview.setup)
                }
            } catch { fail(error) }
        }
    }

    private func beginTake() {
        elapsed = 0
        drops = 0
        guidePress = false
        recordingStart = .now
        phase = .recording
    }

    /// A confirmed reset discards the temporary movie and returns no run.
    private func captureTake(in directory: URL, lock: CameraLock) async throws -> SavedCapture? {
        let url = directory.appending(path: "Camera-\(UUID()).mov")
        let start = Date()
        let rotation = rotation
        var device = Self.deviceModel
        #if DEBUG
            if fixture != nil { device = "Simulator fixture" }
        #endif
        var provisional = LiveCapture(
            format: format, lock: lock, setup: preview.setup, cameraDrops: 0,
            writerStalls: 0, previewDrops: 0, maxCallbackMS: 0)
        provisional.incomplete = true
        let pending = SavedCapture(
            url: url, date: start, device: device, capture: provisional, regions: regions,
            settings: settings, details: details)
        try pending.checkpoint()
        if provisional.setup == nil { awaitingSetup = pending }
        defer { awaitingSetup = nil }
        var latest: CaptureMetrics?
        do {
            #if DEBUG
                if let fixture {
                    try await fixture.record(to: url) { seconds in self.elapsed = seconds }
                }
            #endif
            if fixtureImage == nil {
                for try await metrics in camera.record(to: url, rotation: rotation) {
                    elapsed = metrics.elapsed
                    drops = metrics.cameraDrops
                    latest = metrics
                }
            }
        } catch {
            // Drain the setup samples before retaining a partial movie or
            // discarding an empty take and its provisional manifest.
            feed?.finish()
            await monitor?.value
            try pending.finishInterrupted(setup: preview.setup, metrics: latest)
            throw error
        }
        await monitor?.value
        if phase == .resetting {
            try pending.removeTemporaryFiles()
            return nil
        }
        try Task.checkCancellation()
        phase = .saving
        return try pending.checkpoint(setup: preview.setup, metrics: latest, incomplete: false)
    }

    func resetRecording() {
        guard phase == .recording else { return }
        phase = .resetting
        tones.stop()
        #if DEBUG
            fixture?.stop()
        #endif
        camera.discardTake()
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
        case .framing, .metering, .locked, .starting, .resetting:
            if phase == .locked || phase == .metering || phase == .resetting { restoreLock = true }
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

    func toggleGuide(forPlacement: Bool) {
        rhythm.toggle()
        if !rhythm {
            tones.stop()
        } else if phase != .recording {
            tones.play(forPlacement && !guidePress ? .release : .press)
        }
    }

    func guide(forPlacement: Bool = false) async {
        let start = forPlacement ? ContinuousClock.now : recordingStart
        // Placement uses short, repeated gestures even if the run has long custom holds.
        let guide = GuideRhythm(settings: forPlacement ? DetectionSettings() : settings)
        defer { if forPlacement && phase != .recording { tones.stop() } }
        while !Task.isCancelled {
            if forPlacement {
                guard phase == .framing else { return }
            } else {
                guard rhythm, phase == .recording, start == recordingStart else { return }
            }
            let cue = guide.cue(at: start.duration(to: .now))
            guidePress = cue.press
            if rhythm { tones.play(cue.press ? .press : .release) }
            do { try await Task.sleep(until: start + cue.next, clock: .continuous) } catch { return }
        }
    }
}
