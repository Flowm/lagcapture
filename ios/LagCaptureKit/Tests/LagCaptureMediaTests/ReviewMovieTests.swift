import Foundation
import LagCaptureFixtures
import Testing

@testable import LagCaptureCore
@testable import LagCaptureMedia

@Test func exactFramesAndAtomicReprocess() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = RunStore(root: root)
    let draft = try await store.begin()
    let scenario = Scenario(fps: 240, seed: 0, pattern: CalibrationPattern())
    try await FixtureWriter.write(scenario, to: draft.movie, effect: .slowedExport)
    let info = try await Replay.info(for: draft.movie, source: .file)
    var settings = DetectionSettings()
    settings.actuationPoint = 0.5
    settings.timeScale = 0.125
    let analysis = try await Replay.analyze(
        draft.movie, nominalFPS: info.fps, regions: scenario.regions, settings: settings)
    let run = try await store.commit(draft, recording: info, details: RunDetails(), analysis: analysis, appVersion: "1")
    let url = try await store.movie(for: run)
    let movie = try await ReviewMovie(url: url, run: run)
    let cached = TraceCache.location(url)
    defer { ReviewMovie.discardCache(for: url) }
    let bytes = try Data(contentsOf: cached)
    #expect(try PropertyListDecoder().decode(TraceCache.self, from: bytes).trace.matches(run.analysis))
    let warm = try await ReviewMovie(url: url, run: run)
    #expect(warm.trace.points.count == movie.trace.points.count)
    try Data([0]).write(to: cached)
    let repaired = try await ReviewMovie(url: url, run: run)
    #expect(repaired.trace.matches(run.analysis))
    #expect(try Data(contentsOf: cached).count > 1)
    let points = movie.trace.points
    #expect(points.count == 1200)
    #expect(points[248].progress >= 0.5 && points[247].progress < 0.5)
    #expect(points[259].response < 6 && points[260].response > 6)
    #expect(movie.trace.frame(atPresentationTime: 260.0 / 30) == 260)
    #expect(abs(points[260].stamp.measurementTime - 260.0 / 240) < 1e-9)
    for index in [0, 248, 259, 260, 1199] {
        let image = try await movie.image(at: index)
        #expect(image.width == 512 && image.height == 288)
    }
    let changed = try run.recordingEdit(run.applying(.exclude(press: 1), trace: movie.trace))
    #expect(changed.canUndo)
    try await store.save(changed)
    var invalid = settings
    invalid.minimumHold = -1
    await #expect(throws: AnalysisError.invalidSettings) {
        try await Replay.reprocess(changed, settings: invalid, in: store)
    }
    let cancelled = Task { [settings] in try await Replay.reprocess(changed, settings: settings, in: store) }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try await store.library().first?.run == changed)
    settings.inputSensitivity = 0.62
    let regions = FrameRegions(
        input: scenario.regions.input, response: FrameRegion(x: 300, y: 120, width: 170, height: 48))
    try await Replay.reprocess(changed, settings: settings, regions: regions, in: store)
    let new = try #require(try await store.library().first?.run)
    #expect(new.regions[1].rect == regions.response && new.analysis.regions == regions)
    #expect(!movie.trace.matches(new.analysis))
    #expect(!new.canUndo && !new.canRedo)
    let replaced = try await ReviewMovie(url: url, run: new)
    #expect(replaced.trace.matches(new.analysis))
    #expect(!replaced.trace.matches(run.analysis))
    #expect(new.corrections.isEmpty && new.analysis.summary.excluded == 0)
    #expect(new.regions[0].sensitivity == 0.62 && new.analysis.settings == settings)
}
