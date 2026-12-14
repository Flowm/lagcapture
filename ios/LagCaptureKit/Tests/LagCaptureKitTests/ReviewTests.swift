import Foundation
import LagCaptureFixtures
import Testing

@testable import LagCaptureCore
@testable import LagCaptureMedia

private func snapshot(_ frames: SequenceFrames) async throws -> (TestRun, ReviewTrace) {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let draft = try await RunStore(root: root).begin()
    let info = RecordingInfo(
        source: .file, recordedAt: nil, width: 3, height: 1, fps: 100,
        duration: 2, codec: "test", transform: .identity)
    let analysis = try await Analysis.run(frames)
    let trace = try await ReviewTrace.read(frames, settings: analysis.settings)
    return (TestRun(draft: draft, appVersion: "1", recording: info, details: RunDetails(), analysis: analysis), trace)
}

@Test func manualTimingKeepsLegacySemanticsAcrossGaps() async throws {
    let (_, trace) = try await snapshot(SequenceFrames(gaps: [64]))
    let current = try trace.event(64, algorithmVersion: Analysis.currentVersion)
    #expect(current.bracket == 0.63...0.65)
    #expect(current.time == 0.64)
    for version in [1, 2] {
        let legacy = try trace.event(64, algorithmVersion: version)
        #expect(legacy.time == 0.65 && legacy.bracket == current.bracket)
    }
    #expect(try trace.event(0, algorithmVersion: Analysis.currentVersion).time == 0)
}

@Test func correctionsUpdateEventsAndInclusion() async throws {
    let (run, trace) = try await snapshot(SequenceFrames(gaps: [64]))
    let moved = try run.applying(.move(press: 1, event: .input, frame: 51), trace: trace)
    let next = try moved.applying(.move(press: 1, event: .response, frame: 64), trace: trace)
    let m = try #require(next.analysis.summary.statistics)
    #expect(abs(m.median - 0.135) < 1e-10)
    #expect(next.analysis.summary.flagged == 1)
    #expect(next.analysis.presses.first?.response?.bracket == 0.63...0.65)
    let excluded = try next.applying(.exclude(press: 1), trace: trace)
    #expect(excluded.analysis.summary.statistics == nil)
    #expect(try excluded.applying(.include(press: 1), trace: trace).analysis == next.analysis)
    let deleted = try excluded.applying(.delete(press: 1, event: .response), trace: trace)
    #expect(deleted.analysis.summary.missed == 1)
    let restored = try deleted.applying(.add(event: .response, frame: 60), trace: trace)
        .applying(.pair(inputFrame: 51, responseFrame: 60), trace: trace)
    #expect(restored.analysis.summary.flagged == 0)
    #expect(restored.analysis.summary.measurements == 1)
    let inserted = try restored.applying(.add(event: .input, frame: 55), trace: trace)
    #expect(inserted.unpairedResponses?.first?.frame == 60)
    #expect(throws: CorrectionError.invalidPair) {
        try inserted.applying(.pair(inputFrame: 51, responseFrame: 60), trace: trace)
    }
    let added = try inserted.applying(.pair(inputFrame: 55, responseFrame: 60), trace: trace)
    #expect(added.analysis.summary.missed == 1)
    #expect(added.analysis.summary.measurements == 1)
    let removed = try added.applying(.delete(press: 2, event: .input), trace: trace)
    #expect(removed.unpairedResponses?.first?.frame == 60)
    #expect(removed.corrections.count == 9)
    #expect(try JSONDecoder().decode(TestRun.self, from: JSONEncoder().encode(removed)) == removed)
    #expect(throws: CorrectionError.invalidFrame) {
        try run.applying(.move(press: 1, event: .input, frame: -1), trace: trace)
    }
}

@Test func acceptingRequiresAUsableHoldOrManualFrame() async throws {
    let (short, trace) = try await snapshot(SequenceFrames(input: { (50..<53).contains($0) ? 100 : 0 }))
    #expect(throws: CorrectionError.manualInput) {
        try short.applying(.accept(press: 1, inputFrame: nil), trace: trace)
    }
    let accepted = try short.applying(.accept(press: 1, inputFrame: 51), trace: trace)
    #expect(accepted.analysis.summary.measurements == 1)
    #expect(accepted.analysis.presses.first?.response?.frame == 65)
    let (long, other) = try await snapshot(SequenceFrames(end: 310, input: { (50..<280).contains($0) ? 100 : 0 }))
    #expect(long.analysis.presses.first?.outcome == .rejected(.longHold))
    let automatic = try long.applying(.accept(press: 1, inputFrame: nil), trace: other)
    #expect(automatic.analysis.presses.first?.input?.frame == 50)
    #expect(automatic.analysis.summary.measurements == 1)
}

@Test func minimumHoldAtReleaseRetainsProgress() async throws {
    let (run, trace) = try await snapshot(SequenceFrames(input: { (20..<30).contains($0) ? 100 : 0 }))
    let press = try #require(run.analysis.presses.first)
    #expect(press.outcome == .rejected(.shortRest))
    #expect(trace.points[20].progress == 1)
    #expect(trace.points[30].progress == 0)
    #expect(trace.suggestedInput(for: press)?.frame == 20)
}

@Test func csvIncludesAllOutcomesAndOrderedComparisons() async throws {
    var (run, trace) = try await snapshot(SequenceFrames())
    run.details.title = "Pad, \"A\"\nsecond line"
    run.details.expectedLatency = 0.15
    let early = try run.applying(.move(press: 1, event: .input, frame: 70), trace: trace)
    let missed = try run.applying(.delete(press: 1, event: .response), trace: trace)
    let rejected = try await snapshot(SequenceFrames(input: { (50..<53).contains($0) ? 100 : 0 })).0
    run = try run.applying(.exclude(press: 1), trace: trace)
    run.analysis.presses += [early.analysis.presses[0], missed.analysis.presses[0], rejected.analysis.presses[0]]
    let expected = [
        "run_id,run_title,expected_latency_ms,press_index,input_kind,outcome,reason,input_event_s,response_event_s,latency_ms,lower_ms,upper_ms,travel_range_lower_ms,travel_range_upper_ms,flagged,excluded,travel_ms,hold_ms",
        "1,button,measurement,,0.495000000,0.645000000,150.000000,140.000000,160.000000,145.000000,155.000000,false,true,10.000000,1000.000000",
        "2,button,early_response,,0.695000000,0.645000000,,,,,,,,10.000000,1000.000000",
        "3,button,missed_response,,0.495000000,,,,,,,,,10.000000,1000.000000",
        "4,button,rejected,held too briefly,,,,,,,,,,10.000000,30.000000",
    ]
    let prefix = "\(run.id),\"Pad, \"\"A\"\"\nsecond line\",150.000000,"
    let golden = expected[0] + "\r\n" + expected.dropFirst().map { prefix + $0 + "\r\n" }.joined()
    #expect(RunExport.csv([run]) == golden)
    let (first, _) = try await snapshot(SequenceFrames())
    let (second, _) = try await snapshot(SequenceFrames(response: { $0 >= 68 ? 200 : 0 }))
    let comparison = RunComparison.ordered([second, first, run])
    #expect(abs(try #require(comparison[1].medianDifference) + 0.03) < 1e-9)
    #expect(comparison[2].medianDifference == nil)
    #expect(comparison[0].quantile(0.75) == comparison[0].stats?.median)
    let csv = RunExport.csv([second, first])
    #expect(csv.components(separatedBy: "\r\n")[1].hasPrefix(second.id))
    #expect(csv.components(separatedBy: "\r\n")[2].hasPrefix(first.id))
}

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

@Test func quickEventsPairInEitherOrderAndRespectWindows() async throws {
    let (run, trace) = try await snapshot(SequenceFrames())
    let input = try run.addingEvent(.input, at: 110, trace: trace)
    let pair = try input.addingEvent(.response, at: 115, trace: trace)
    #expect(pair.analysis.summary.measurements == 2)
    #expect(pair.analysis.presses.last?.response?.frame == 115)
    #expect(pair.unpairedResponses == nil)
    #expect(pair.analysis.presses.first == run.analysis.presses.first)
    let reverse = try run.addingEvent(.response, at: 115, trace: trace)
        .addingEvent(.input, at: 110, trace: trace)
    #expect(reverse.analysis == pair.analysis)
    let late = try input.addingEvent(.response, at: 161, trace: trace)
    #expect(late.analysis.summary.missed == 1)
    #expect(late.unpairedResponses?.first?.frame == 161)
    let extra = try pair.addingEvent(.response, at: 116, trace: trace)
    #expect(extra.analysis == pair.analysis)
    #expect(extra.unpairedResponses?.first?.frame == 116)
    #expect(throws: CorrectionError.duplicate) {
        try pair.addingEvent(.input, at: 110, trace: trace)
    }
    let ambiguous = try run.addingEvent(.response, at: 115, trace: trace)
        .addingEvent(.response, at: 116, trace: trace)
        .addingEvent(.input, at: 110, trace: trace)
    #expect(ambiguous.unpairedResponses?.count == 2)
    #expect(ambiguous.analysis.summary.missed == 1)
}

@Test func correctionHistorySurvivesReopeningAndBranchesByAction() async throws {
    let (run, trace) = try await snapshot(SequenceFrames())
    let a = try run.recordingEdit(run.addingEvent(.input, at: 110, trace: trace))
    let b = try a.recordingEdit(a.addingEvent(.response, at: 115, trace: trace))
    let reopened = try JSONDecoder().decode(TestRun.self, from: JSONEncoder().encode(b))
    let previous = try reopened.changingHistory(redo: false, trace: trace)
    #expect(previous.analysis == a.analysis && previous.responses == a.responses)
    #expect(try previous.changingHistory(redo: true, trace: trace) == b)
    #expect(try previous.changingHistory(redo: false, trace: trace).analysis == run.analysis)
    let branch = try previous.recordingEdit(previous.addingEvent(.response, at: 116, trace: trace))
    #expect(!branch.canRedo)
    #expect(branch.restoringBaseline() == run)
}

@Test func addingEarlyResponseRestoresThePress() async throws {
    let (run, trace) = try await snapshot(SequenceFrames(
        response: { $0 >= 52 ? 200 : 0 },
        input: { $0 < 50 || $0 >= 150 ? 0 : UInt8(min(100, ($0 - 49) * 10)) }))
    #expect(run.analysis.summary.early == 1)
    let removed = try run.applying(.delete(press: 1, event: .response), trace: trace)
    let before = try removed.addingEvent(.response, at: 49, trace: trace)
    #expect(before.analysis.summary.missed == 1)
    let restored = try removed.addingEvent(.response, at: 52, trace: trace)
    #expect(restored.analysis == run.analysis)
    #expect(restored.unpairedResponses == nil)
}

@Test func acceptedEventsSurviveDetectorChangesAndLegacyUndo() async throws {
    let frames = try SequenceFrames(end: 260,
        response: { (65..<100).contains($0) || $0 >= 155 ? 200 : 0 },
        input: { i in
            if (50..<100).contains(i) { return 100 }
            if i == 100 { return 5 }
            if (130..<230).contains(i) { return UInt8(min(100, (i - 129) * 5)) }
            return 0
        })
    var (run, current) = try await snapshot(frames)
    var detector = ButtonDetector(settings: .init(), revision: 3)
    for frame in frames.samples { detector.consume(frame) }
    run.analysis = try detector.finish(regions: frames.regions)
    let legacy = try await ReviewTrace.read(frames, settings: .init(), revision: 3)
    let rejected = run.analysis.presses[1]
    #expect(legacy.suggestedInput(for: rejected) != nil)
    #expect(current.suggestedInput(for: rejected) == nil)
    let accept = Correction.accept(press: 2, inputFrame: nil)
    let accepted = try run.recordingEdit(run.applying(accept, trace: legacy))
    var edited = try accepted.recordingEdit(accepted.applying(.exclude(press: 1), trace: legacy))
    let reopened = try JSONDecoder().decode(TestRun.self, from: JSONEncoder().encode(edited))
    let undo = try reopened.changingHistory(redo: false, trace: current)
    #expect(undo.analysis == accepted.analysis)
    #expect(try undo.changingHistory(redo: true, trace: current) == edited)

    // The original history schema only stored the Press number.
    edited.history?.groups[0] = [accept]
    edited.corrections[0] = accept
    let migrated = try edited.changingHistory(redo: false, trace: legacy)
    #expect(migrated.analysis == accepted.analysis)
    #expect(try migrated.changingHistory(redo: true, trace: current).analysis == edited.analysis)
}

@Test(arguments: [false, true])
func earlierCorrectedInputDisplacesOverlappingResponse(accept: Bool) async throws {
    let frames = try SequenceFrames(input: { (50..<(accept ? 54 : 120)).contains($0) ? 100 : 0 })
    let (run, trace) = try await snapshot(frames)
    let before = try run.addingEvent(.input, at: 10, trace: trace)
        .addingEvent(.response, at: 45, trace: trace)
    let edit: Correction = accept ? .accept(press: 2, inputFrame: 40) : .move(press: 2, event: .input, frame: 40)
    let after = try before.recordingEdit(before.applying(edit, trace: trace))
    #expect(after.analysis.presses.first?.outcome == .missedResponse)
    #expect(after.unpairedResponses?.map(\.frame) == [45])
    #expect(after.analysis.presses.last?.response?.frame == 65)
    #expect(after.analysis.summary.measurements == 1)
    #expect(throws: CorrectionError.invalidPair) {
        try after.applying(.pair(inputFrame: 10, responseFrame: 45), trace: trace)
    }
    let undone = try after.changingHistory(redo: false, trace: trace)
    #expect(undone.analysis == before.analysis)
    #expect(undone.unpairedResponses == nil)
    #expect(try undone.changingHistory(redo: true, trace: trace) == after)
}
