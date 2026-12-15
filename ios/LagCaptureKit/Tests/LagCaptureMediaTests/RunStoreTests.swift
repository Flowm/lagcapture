import Foundation
import LagCaptureCore
import LagCaptureFixtures
import LagCaptureMedia
import Testing

@Test func importedRunSurvivesEditsAndFailedWrites() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let store = RunStore(root: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let importDate = Date(timeIntervalSince1970: 0)
    let originalDate = importDate.addingTimeInterval(-3600)
    let draft = try await store.begin(at: importDate)
    #expect(draft.id.hasPrefix("19700101T000000Z-"))
    let source = root.appending(path: "source.mov")
    let scenario = Scenario(fps: 240, seed: 0, pattern: CalibrationPattern())
    try await FixtureWriter.write(scenario, to: source)
    try await store.copy(source, into: draft)
    let original = try Data(contentsOf: source)
    try FileManager.default.removeItem(at: source)
    let info = try await Replay.info(for: draft.movie, source: .photosResource, originalDate: originalDate)
    #expect(info.recordedAt == originalDate)
    #expect(info.fps == 240)
    let image = try await Replay.image(for: draft.movie, at: 1.5)
    #expect(image.width == info.width && image.height == info.height)
    var settings = DetectionSettings()
    settings.actuationPoint = scenario.actuationPoint
    settings.responseSensitivity = 0.6
    let analysis = try await Replay.analyze(
        draft.movie, nominalFPS: info.fps, regions: scenario.regions, settings: settings)
    #expect(analysis.presses.map { $0.input?.frame } == [248, 728])
    #expect(analysis.presses.map { $0.response?.frame } == [260, 740])
    let metrics = ReviewMetrics(analysis: analysis, expectedLatency: 0.05)
    #expect(metrics.coverage == 1)
    #expect(abs(try #require(metrics.bias)) < 0.0001)
    #expect(try #require(metrics.worstError) < 0.0001)
    #expect(try #require(metrics.typicalInterval).contains(0.05))
    var excluded = analysis
    for i in excluded.presses.indices { excluded.presses[i].excluded = true }
    let empty = ReviewMetrics(analysis: excluded, expectedLatency: 0.05)
    #expect(empty.coverage == nil && empty.typicalInterval == nil)

    var run = try await store.commit(
        draft, recording: info, details: RunDetails(), analysis: analysis, appVersion: "0.1")
    let folder = root.appending(path: draft.id + ".lagrun")
    #expect(try Data(contentsOf: folder.appending(path: "recording.mov")) == original)
    #expect(run.regions.map(\.role) == [.input, .response])
    #expect(run.regions.map(\.sensitivity) == [0.75, 0.6])
    #expect(run.inputKind == .button)
    run.details.title = "Renamed"
    run.details.description = "Known delay"
    run.details.expectedLatency = 0.05
    run.corrections = [.move(press: 1, event: .input, frame: 248), .exclude(press: 2)]
    try await store.save(run)
    let json = folder.appending(path: "run.json")
    let before = try Data(contentsOf: json)
    var invalid = run
    invalid.details.expectedLatency = .nan
    await #expect(throws: EncodingError.self) { try await store.save(invalid) }
    #expect(try Data(contentsOf: json) == before)
    try Data("{".utf8).write(to: folder.appending(path: ".interrupted-save"))

    let later = try await store.begin(at: importDate.addingTimeInterval(0.01))
    #expect(later.id != run.id)
    try await store.copy(folder.appending(path: "recording.mov"), into: later)
    let second = try await store.commit(
        later, recording: info, details: RunDetails(), analysis: analysis, appVersion: "0.1")
    let reopened = RunStore(root: root)
    let entries = try await reopened.library()
    #expect(entries.map(\.run) == [second, run])
    #expect(try Data(contentsOf: entries[1].movie) == original)
    #expect(entries.last?.bytes == Int64(original.count + before.count))
    try await reopened.delete(run)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    #expect(try await reopened.library().map(\.run) == [second])
}

@Test func invalidRunIDIsReportedEvenWhenTheFolderMatches() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let store = RunStore(root: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let draft = try await store.begin()
    try Data([1]).write(to: draft.movie)
    let info = RecordingInfo(
        source: .file, recordedAt: nil, width: 3, height: 1, fps: 100,
        duration: 2, codec: "test", transform: .identity)
    let run = try await store.commit(
        draft, recording: info, details: RunDetails(),
        analysis: Analysis.run(SequenceFrames()), appVersion: "1")
    let folder = root.appending(path: "invalid.lagrun")
    try FileManager.default.moveItem(at: root.appending(path: run.id + ".lagrun"), to: folder)
    let json = folder.appending(path: "run.json")
    let edited = try String(contentsOf: json, encoding: .utf8).replacingOccurrences(of: run.id, with: "invalid")
    try Data(edited.utf8).write(to: json)
    let scan = try await store.scanLibrary()
    #expect(scan.entries.isEmpty)
    #expect(scan.unreadable == ["invalid.lagrun"])
    #expect(try Data(contentsOf: folder.appending(path: "recording.mov")) == Data([1]))
}

@Test func interruptedImportsAndIncompletePackagesStayHidden() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let store = RunStore(root: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let cancelled = try await store.begin()
    try Data([1]).write(to: cancelled.movie)
    try await store.discard(cancelled)
    #expect(!FileManager.default.fileExists(atPath: cancelled.movie.path))
    let interrupted = try await store.begin()
    try Data([2]).write(to: interrupted.movie)
    let incomplete = root.appending(path: interrupted.id + ".lagrun")
    try FileManager.default.createDirectory(at: incomplete, withIntermediateDirectories: true)
    try Data([3]).write(to: incomplete.appending(path: "recording.mov"))
    try Data("{".utf8).write(to: incomplete.appending(path: "run.json"))
    let reopened = RunStore(root: root)
    let scan = try await reopened.scanLibrary()
    #expect(scan.entries.isEmpty)
    #expect(scan.unreadable == [incomplete.lastPathComponent])
    try await reopened.clearInterruptedImports()
    #expect(!FileManager.default.fileExists(atPath: interrupted.movie.path))
    #expect(FileManager.default.fileExists(atPath: incomplete.path))
    try FileManager.default.removeItem(at: incomplete)
    #expect(try await reopened.scanLibrary().unreadable.isEmpty)
}

@Test func regionMappingPreservesEncodedPixels() {
    let size = CGSize(width: 640, height: 360)
    let rect = FrameRegion(x: 20, y: 80, width: 120, height: 40)
    let rotate = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 360, ty: 0)
    let portrait = VideoGeometry(size: size, orientation: rotate, viewport: CGSize(width: 200, height: 320))
    #expect(portrait.display(rect) == CGRect(x: 130, y: 10, width: 20, height: 60))
    let mirror = CGAffineTransform(scaleX: -1, y: 1)
    let landscape = VideoGeometry(size: size, orientation: mirror, viewport: size)
    #expect(landscape.display(rect) == CGRect(x: 500, y: 80, width: 120, height: 40))
    for orientation in [rotate, mirror, .identity] {
        for fill in [true, false] {
            let map = VideoGeometry(
                size: size, orientation: orientation, viewport: CGSize(width: 375, height: 230),
                zoom: 2.71, pan: CGSize(width: 32, height: -42), fill: fill)
            #expect(map.encoded(map.display(rect)) == rect)
            let outside = map.encoded(CGRect(x: -9999, y: -9999, width: 100, height: 100))
            #expect(outside.x >= 0 && outside.y >= 0)
            #expect(outside.x + outside.width <= 640 && outside.y + outside.height <= 360)
        }
    }
}

@Test func importedInputStartsBelowResponseInDisplaySpace() {
    let size = CGSize(width: 1920, height: 1080)
    for rotation in [CameraRotation.portrait, .landscapeLeft, .landscapeRight, .upsideDown] {
        for mirror in [CGFloat(-1), CGFloat(1)] {
            let orientation = rotation.transform(for: .diagnostic).scaledBy(x: mirror, y: 1)
            let regions = VideoGeometry.importRegions(size: size, orientation: orientation)
            let map = VideoGeometry(size: size, orientation: orientation, viewport: CGSize(width: 350, height: 540))
            let input = map.display(regions.input)
            let response = map.display(regions.response)
            #expect(input.minY > response.maxY)
            #expect(abs(input.midX - response.midX) < 0.001)
            #expect(map.encoded(input) == regions.input)
            #expect(map.encoded(response) == regions.response)
        }
    }
}

@Test func photoImportsPreserveProvenanceWithoutClaimingVerifiedTiming() throws {
    let source = try JSONDecoder().decode(TimingSource.self, from: Data(#""photosOriginal""#.utf8))
    #expect(source == .photosResource)
    #expect(try JSONEncoder().encode(source) == Data(#""photosResource""#.utf8))
}
