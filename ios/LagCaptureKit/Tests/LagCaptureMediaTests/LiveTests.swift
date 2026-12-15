import Foundation
import LagCaptureFixtures
import Testing

@testable import LagCaptureCore
@testable import LagCaptureMedia

@Test func newLiveRunsPrefer720AtTheFastestRate() {
    let all = CaptureFormat.supported { _ in true }
    let hd240 = CaptureFormat(width: 1280, height: 720, fps: 240)
    let hd120 = CaptureFormat(width: 1280, height: 720, fps: 120)
    let full120 = CaptureFormat(width: 1920, height: 1080, fps: 120)
    #expect(
        all == [
            hd240, .diagnostic, hd120, full120,
            CaptureFormat(width: 1280, height: 720, fps: 60),
            CaptureFormat(width: 1920, height: 1080, fps: 60),
        ])
    #expect(all.first == hd240)
    #expect(CaptureFormat.supported { $0 == .diagnostic || $0 == hd120 }.first == .diagnostic)
    #expect(CaptureFormat.supported { $0.fps < 240 }.first == hd120)
    #expect(CaptureFormat.supported { _ in false }.isEmpty)
}

@Test func freshCameraRegionsAreCenteredAndOrderedInDisplaySpace() {
    for format in CaptureFormat.supported(by: { _ in true }) {
        for rotation in [CameraRotation.portrait, .landscapeLeft, .landscapeRight, .upsideDown] {
            let regions = rotation.liveRegions(for: format)
            let portrait = rotation == .portrait || rotation == .upsideDown
            let viewport = portrait ? CGSize(width: 402, height: 874) : CGSize(width: 754, height: 402)
            let map = VideoGeometry(
                size: CGSize(width: format.width, height: format.height),
                orientation: rotation.transform(for: format), viewport: viewport, fill: true)
            let response = map.display(regions.response)
            let input = map.display(regions.input)
            #expect(abs(response.midX - viewport.width / 2) < 1)
            #expect(abs(input.midX - viewport.width / 2) < 1)
            #expect(response.maxY < input.minY)
            #expect(response.minY > (portrait ? 120 : 70))
            #expect(input.maxY < viewport.height - (portrait ? 230 : 110))
            #expect(!regions.heightWarning(frameHeight: format.height))
            #expect(regions.input.detectedContrast == nil && regions.response.detectedContrast == nil)
        }
    }
}

@Test func formatLockLimitsAndRegionScaling() {
    let full = CaptureFormat(width: 1920, height: 1080, fps: 120)
    let fallback = CaptureFormat(width: 1280, height: 720, fps: 240)
    #expect(full.exposure(metered: 0.008, minimum: 0.0001, maximum: 0.03) == 1.0 / 480)
    #expect(full.exposure(metered: 0.0001, minimum: 0.0002, maximum: 0.03) == 0.0002)
    #expect(fallback.exposure(metered: 1, minimum: 0.005, maximum: 1) <= 1.0 / 240)
    let rect = FrameRegion(x: 960, y: 540, width: 960, height: 540)
    let regions = FrameRegions(input: rect, response: rect)
    let smaller = regions.rescaled(from: full, to: fallback)
    #expect(smaller.input == FrameRegion(x: 640, y: 360, width: 640, height: 360))
    #expect(smaller.rescaled(from: fallback, to: full) == regions)
}

@Test func samplesRespectStrideAndOwnPixels() {
    var bytes = [UInt8](repeating: 0, count: 2048 * 1080)
    bytes[2048 + 1] = 87
    let small = FrameRegion(x: 1, y: 1, width: 2, height: 2)
    let large = FrameRegion(x: 0, y: 0, width: 1920, height: 1080)
    let copy = bytes.withUnsafeBytes { small.samples(base: $0.baseAddress!, stride: 2048) }
    bytes[2048 + 1] = 0
    #expect(copy == [87, 0, 0, 0])
    let sampled = bytes.withUnsafeBytes { large.samples(base: $0.baseAddress!, stride: 2048) }
    #expect(sampled.count <= 80 * 80)
}

@Test @MainActor func setupMeasuresRestAndWarnsWithoutBlocking() async throws {
    let regions = FrameRegions(
        input: FrameRegion(x: 0, y: 20, width: 2, height: 1),
        response: FrameRegion(x: 0, y: 1000, width: 2, height: 1))
    let feed = LiveFeed(regions: regions)
    for i in 0...6 {
        let even = i.isMultiple(of: 2)
        feed.send(
            .init(
                time: Double(i) / 10, input: even ? [20, 240] : [240, 20],
                response: even ? [60, 60] : [80, 80], recording: false))
    }
    feed.finish()
    var result = LivePreview()
    await feed.monitor(format: .diagnostic, settings: .init(), locked: true) { result = $0 }
    let check = try #require(result.setup)
    #expect(result.completedSetup == check)
    #expect(check.samples == 6)
    #expect(check.input.noise == 220)
    #expect(check.input.contrast == 110)
    #expect(check.input.clippedFraction == 0.5)
    #expect(check.response.flicker == 20)
    #expect(check.response.noise == 0 && check.response.contrast == 0)
    #expect(check.unstableResponse && check.heightWarning)
    #expect(check.warnings.count == 6)
    let restart = LiveFeed(regions: regions)
    restart.send(.init(time: 1, input: [50, 50], response: [60, 60], recording: true))
    restart.finish()
    await restart.monitor(format: .diagnostic, settings: .init(), locked: true, initialSetup: check) { result = $0 }
    #expect(result.setup == check)
    #expect(result.last == nil && result.input == 0 && result.response == 0)
    #expect(result.count == 0)
    let lock = CameraLock(
        exposureSeconds: 0.001, iso: 320, lensPosition: 0.6,
        redGain: 1.1, greenGain: 1, blueGain: 1.3)
    let capture = LiveCapture(
        format: .diagnostic, lock: lock, setup: check,
        cameraDrops: 2, writerStalls: 1, previewDrops: 10, maxCallbackMS: 0.8)
    let info = RecordingInfo(
        source: .liveCamera, recordedAt: Date(), width: 1920, height: 1080,
        fps: 240, duration: 5, codec: "hvc1", transform: .identity,
        device: "Test", stabilizationEnabled: false, liveCapture: capture)
    #expect(try JSONDecoder().decode(RecordingInfo.self, from: JSONEncoder().encode(info)) == info)
}

private func provisionalTake(in folder: URL) throws -> SavedCapture {
    let url = folder.appending(path: "Camera-\(UUID()).mov")
    let lock = CameraLock(
        exposureSeconds: 0.001, iso: 100, lensPosition: 0.5,
        redGain: 1.5, greenGain: 1, blueGain: 1.2)
    var capture = LiveCapture(
        format: .diagnostic, lock: lock, setup: nil,
        cameraDrops: 0, writerStalls: 0, previewDrops: 0, maxCallbackMS: 0)
    capture.incomplete = true
    let take = SavedCapture(
        url: url, date: Date(), device: "Test", capture: capture,
        regions: CameraRotation.portrait.liveRegions(for: .diagnostic), settings: .init(), details: .init())
    try take.checkpoint()
    return take
}

@Test(arguments: [false, true])
func emptyTakeCleanupRequiresFailureOrRelaunch(emptyFile: Bool) throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let take = try provisionalTake(in: folder)
    if emptyFile { try Data().write(to: take.url) }
    let manifest = take.url.deletingPathExtension().appendingPathExtension("json")
    #expect(try SavedCapture.pending(in: folder).isEmpty)
    #expect(FileManager.default.fileExists(atPath: manifest.path))
    try take.finishInterrupted(setup: nil, metrics: nil)
    #expect(!FileManager.default.fileExists(atPath: manifest.path))
    #expect(!FileManager.default.fileExists(atPath: take.url.path))

    try take.checkpoint()
    if emptyFile { try Data().write(to: take.url) }
    let unrelated = folder.appending(path: "Camera-\(UUID()).json")
    try Data([1]).write(to: unrelated)
    #expect(try SavedCapture.pending(in: folder, atLaunch: true).isEmpty)
    #expect(!FileManager.default.fileExists(atPath: manifest.path))
    #expect(!FileManager.default.fileExists(atPath: take.url.path))
    #expect(try Data(contentsOf: unrelated) == Data([1]))
}

@Test func interruptedTakePreservesLateSetupAndMetrics() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let take = try provisionalTake(in: folder)
    try Data([1]).write(to: take.url)
    let region = RegionCheck(noise: 1, flicker: 2, contrast: 10, clippedFraction: 0)
    let setup = SetupCheck(
        input: region, response: region, samples: 121,
        unstableResponse: false, heightWarning: false)
    _ = try take.checkpoint(setup: setup, metrics: nil, incomplete: true)
    #expect(try SavedCapture.pending(in: folder).first?.capture.setup == setup)
    var metrics = CaptureMetrics()
    metrics.received(elapsed: 1, appended: false, previewActive: true)
    try take.finishInterrupted(setup: setup, metrics: metrics)
    let recovered = try #require(SavedCapture.pending(in: folder, atLaunch: true).first)
    #expect(recovered.date == take.date && recovered.capture.format == take.capture.format)
    #expect(recovered.capture.setup == setup && recovered.capture.lock == take.capture.lock)
    #expect(recovered.capture.incomplete == true && recovered.capture.writerStalls == 1)
    #expect(recovered.capture.previewDrops == 1)
}

@Test func stalledPreviewDoesNotTruncateMovie() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "Camera-\(UUID()).mov")
    let scenario = Scenario(fps: 240, seed: 0, pattern: CalibrationPattern())
    let feed = LiveFeed(regions: scenario.regions)
    var drops = 0
    // Do not start a consumer. The writer must complete with the preview queue full.
    try await FixtureWriter.write(scenario, to: url) { frame in
        if feed.send(
            .init(
                time: frame.stamp.presentationTime, input: frame.input,
                response: frame.response, recording: true))
        {
            drops += 1
        }
    }
    feed.finish()
    #expect(drops == scenario.frameCount - 8)
    var settings = DetectionSettings()
    settings.actuationPoint = scenario.actuationPoint
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RunStore(root: root)
    let lock = CameraLock(
        exposureSeconds: 0.001, iso: 100, lensPosition: 0.5,
        redGain: 1.5, greenGain: 1, blueGain: 1.2)
    let capture = LiveCapture(
        format: CaptureFormat(width: 512, height: 288, fps: 240), lock: lock,
        setup: nil, cameraDrops: 0, writerStalls: 0, previewDrops: drops, maxCallbackMS: 0.1)
    let movie = SavedCapture(
        url: url, date: Date(), device: "Test", capture: capture,
        regions: scenario.regions, settings: settings, details: RunDetails())
    var invalid = settings
    invalid.actuationPoint = 0
    let bad = SavedCapture(
        url: url, date: movie.date, device: "Test", capture: capture,
        regions: scenario.regions, settings: invalid, details: RunDetails())
    await #expect(throws: AnalysisError.invalidSettings) { try await bad.analyze(in: store, appVersion: "1") }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    #expect(FileManager.default.fileExists(atPath: url.path))
    try movie.checkpoint()
    let recovered = try #require(SavedCapture.pending(in: folder).first)
    #expect(recovered.date == movie.date && recovered.capture == movie.capture)
    #expect(recovered.settings == settings && recovered.regions == scenario.regions)
    let run = try await recovered.analyze(in: store, appVersion: "1")
    #expect(run.createdAt == movie.date)
    try recovered.removeTemporaryFiles()
    #expect(try SavedCapture.pending(in: folder).isEmpty)
    let final = run.analysis
    let restored = try #require(try await RunStore(root: root).library().first?.run)
    #expect(restored.recording.liveCapture == capture)
    #expect(restored.recording.source == .liveCamera)
    let recorded = root.appending(path: run.id + ".lagrun/recording.mov")
    let reopened = try await Replay.analyze(
        recorded, nominalFPS: restored.recording.fps,
        regions: restored.analysis.regions, settings: restored.analysis.settings)
    #expect(final == reopened)
    let review = try await ReviewMovie(url: recorded, run: restored)
    defer { ReviewMovie.discardCache(for: recorded) }
    // The HEVC encoder can output a keyframe before the previous display frames.
    for index in 416...422 {
        let image = try await review.image(at: index)
        #expect(image.width == scenario.width && image.height == scenario.height)
    }
    #expect(final.frameCount == scenario.frameCount && final.gapCount == 0)
    #expect(final.summary.measurements == 2)
    #expect(abs(try #require(final.summary.statistics).median - 0.05) < 0.0001)

    let separated = FrameRegions(
        input: scenario.regions.input,
        response: FrameRegion(x: 288, y: 0, width: 192, height: 48))
    try await Replay.reprocess(restored, settings: settings, regions: separated, in: store)
    let changed = try #require(try await store.library().first?.run)
    #expect(changed.analysis.initialCheck?.heightWarning == true)
    #expect(changed.recording.liveCapture == capture)
    try await Replay.reprocess(changed, settings: settings, regions: scenario.regions, in: store)
    #expect(try await store.library().first?.run.analysis.initialCheck?.heightWarning == false)

    let imported = try await store.begin(at: movie.date.addingTimeInterval(10))
    try await store.copy(recorded, into: imported)
    let fileInfo = try await Replay.info(for: imported.movie, source: .file)
    var fileSettings = settings
    fileSettings.timeScale = 0.25
    fileSettings.actuationPoint = 0.7
    let analysis = try await Replay.analyze(
        imported.movie, nominalFPS: fileInfo.fps,
        regions: scenario.regions, settings: fileSettings)
    _ = try await store.commit(
        imported, recording: fileInfo, details: RunDetails(),
        analysis: analysis, appVersion: "1")
    let defaults = DetectionSettings.liveDefaults(from: try await store.library())
    #expect(defaults.actuationPoint == 0.7)
    #expect(defaults.timeScale == 1)
}

@Test(arguments: [CaptureEffect.clean, .missingResponse, .droppedFrame])
func previewPairsCompletedPressesOnce(effect: CaptureEffect) async throws {
    let scenario = Scenario(fps: 120, seed: 3)
    let frames = try SyntheticFrames(scenario, effect: effect)
    var detector = ButtonDetector(settings: .init())
    var outcomes: [Press] = []
    for try await frame in frames {
        detector.consume(frame)
        if let press = detector.nextPreviewPress() { outcomes.append(press) }
    }
    let analysis = try await Analysis.run(frames)
    #expect(outcomes == analysis.presses)
    #expect(outcomes.count == 2)
    #expect(detector.nextPreviewPress() == nil)
}

@MainActor private func meterReadings(
    _ levels: [(UInt8, UInt8)], regions: FrameRegions, recording: Bool
) async -> [LivePreview] {
    let feed = LiveFeed(regions: regions)
    for (i, pair) in levels.enumerated() {
        feed.send(.init(time: Double(i) / 25, input: [pair.0], response: [pair.1], recording: recording))
    }
    feed.finish()
    var values = [LivePreview]()
    await feed.monitor(format: .diagnostic, settings: .init(), locked: recording) { values.append($0) }
    return values
}

@Test @MainActor func calibrationMetersKeepTheirPolarityAcrossFeedRestarts() async {
    let regions = FrameRegions(
        input: FrameRegion(x: 0, y: 0, width: 1, height: 1, detectedContrast: 180, flashMidpoint: 120),
        response: FrameRegion(x: 2, y: 0, width: 1, height: 1, detectedContrast: 160, flashMidpoint: 120))
    for (firstInput, firstResponse): (UInt8, UInt8) in [(210, 200), (30, 40), (210, 40)] {
        let levels: [(UInt8, UInt8)] = [(firstInput, firstResponse), (30, 40), (210, 40), (210, 200), (30, 40)]
        let values = await meterReadings(levels, regions: regions, recording: false)
        #expect(values.prefix(5).map(\.input) == [Double(firstInput - 30), 0, 180, 180, 0])
        #expect(values.prefix(5).map(\.response) == [Double(firstResponse - 40), 0, 0, 160, 0])
    }
}

@Test @MainActor func lockedMetersWaitForSustainedDarkAndLightAfterExposureChanges() async {
    let regions = FrameRegions(
        input: FrameRegion(x: 0, y: 0, width: 1, height: 1, detectedContrast: 160, flashMidpoint: 120),
        response: FrameRegion(x: 2, y: 0, width: 1, height: 1, detectedContrast: 160, flashMidpoint: 120))
    // Input starts lit with a higher dark level. Response starts dark with
    // a lower one. Neither the black nor the white glitch sets the reference.
    let levels: [(UInt8, UInt8)] = [(210, 20), (210, 20), (0, 255), (210, 20), (70, 145), (70, 145), (210, 20)]
    let values = await meterReadings(levels, regions: regions, recording: true)
    #expect(values.prefix(7).map(\.input) == [170, 170, 0, 170, 30, 0, 140])
    #expect(values.prefix(7).map(\.response) == [0, 0, 215, 0, 105, 125, 0])
}

@Test @MainActor func shortTakeKeepsPartialReadingsOnlyForReview() async throws {
    let regions = FrameRegions(
        input: FrameRegion(x: 0, y: 0, width: 1, height: 1),
        response: FrameRegion(x: 2, y: 0, width: 1, height: 1))
    let values = await meterReadings([(20, 30)], regions: regions, recording: true)
    let short = try #require(values.last)
    #expect(short.setup?.samples == 1)
    #expect(short.completedSetup == nil)

    let restart = LiveFeed(regions: regions)
    for i in 0...5 {
        restart.send(.init(time: Double(i) / 10, input: [60], response: [70], recording: true))
    }
    restart.finish()
    var result = LivePreview()
    await restart.monitor(format: .diagnostic, settings: .init(), locked: true, initialSetup: short.completedSetup) { result = $0 }
    #expect(result.completedSetup?.samples == 6)
}
