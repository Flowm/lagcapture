import Foundation
import LagCaptureCore
import LagCaptureFixtures
import LagCaptureMedia
import Testing

private struct Paced<Source: FrameSource>: FrameSource {
    let source: Source
    var regions: FrameRegions { source.regions }
    var framePeriod: Double { source.framePeriod }

    struct Iterator: AsyncIteratorProtocol {
        var base: Source.AsyncIterator
        mutating func next() async throws -> RegionFrame? {
            guard let frame = try await base.next() else { return nil }
            if frame.stamp.number.isMultiple(of: 30) { try await Task.sleep(for: .milliseconds(2)) }
            return frame
        }
    }

    func makeAsyncIterator() -> Iterator { Iterator(base: source.makeAsyncIterator()) }
}

private func repeatedAnalysis<S: FrameSource>(_ frames: S, point: Double) async throws -> Analysis {
    var settings = DetectionSettings()
    settings.actuationPoint = point
    let report = try await Analysis.run(frames, settings: settings)
    let delayed = try await Analysis.run(Paced(source: frames), settings: settings)
    #expect(report == delayed)
    #expect(report.summary == delayed.summary)
    return report
}

private struct Accuracy {
    var errors = [Double]()
    var covered = 0
    var falseDetections = 0
    var rejected = 0
    var total = 0

    mutating func record(_ report: Analysis, latency: Double, count: Int, missingFirst: Bool = false) {
        total += count
        rejected += report.summary.rejected
        falseDetections += max(report.presses.count - count, 0)
        #expect(report.presses.count == count)
        #expect(report.summary.missed == (missingFirst ? 1 : 0))
        for (index, press) in report.presses.enumerated() {
            if index == 0 && missingFirst {
                if press.outcome != .missedResponse { falseDetections += 1 }
                continue
            }
            guard case .measurement(let measurement) = press.outcome else {
                Issue.record("Expected a Measurement for Press \(index + 1), got \(press.outcome)")
                continue
            }
            errors.append(measurement.latency - latency)
            if measurement.uncertainty.lowerBound <= latency + 1e-9
                && measurement.uncertainty.upperBound >= latency - 1e-9
            {
                covered += 1
            }
        }
    }

    func check(_ name: String, biasLimit: Double, minimumCoverage: Double) throws {
        try #require(!errors.isEmpty)
        let bias = errors.reduce(0, +) / Double(errors.count)
        let coverage = Double(covered) / Double(errors.count)
        let rejectionRate = Double(rejected) / Double(total)
        print(
            "\(name): bias \(String(format: "%.3f", bias * 1000)) ms, coverage \(covered)/\(errors.count), false \(falseDetections), rejected \(rejected)/\(total)"
        )
        #expect(abs(bias) <= biasLimit)
        #expect(coverage >= minimumCoverage)
        #expect(falseDetections == 0)
        #expect(rejectionRate == 0)
    }
}

@Test(.serialized, arguments: [60, 120, 240])
func encodedAndSyntheticAccuracy(fps: Int) async throws {
    for calibration in [true, false] {
        let scenario = Scenario(fps: fps, seed: 20_261_213, pattern: calibration ? CalibrationPattern() : nil)
        let url = URL.temporaryDirectory.appending(path: "\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await FixtureWriter.write(scenario, to: url)
        let frames = try RecordingFrames(url: url, regions: scenario.regions, nominalFPS: Double(fps))
        let encoded = try await repeatedAnalysis(frames, point: scenario.actuationPoint)
        let original = try await repeatedAnalysis(SyntheticFrames(scenario), point: scenario.actuationPoint)
        for (label, report) in [("raw", original), ("HEVC", encoded)] {
            var metrics = Accuracy()
            metrics.record(report, latency: scenario.expectedLatency, count: scenario.presses.count)
            try metrics.check(
                "\(label) \(calibration ? "calibration" : "key") \(fps)",
                biasLimit: calibration ? 0.0001 : 1 / Double(fps), minimumCoverage: 1)
            for (press, truth) in zip(report.presses, scenario.presses) {
                let input = try #require(press.input)
                let response = try #require(press.response)
                #expect(abs(input.time - truth.inputEvent) <= frames.framePeriod)
                #expect(abs(response.time - truth.responseEvent) <= frames.framePeriod)
            }
        }
    }
}

@Test(arguments: CaptureEffect.allCases)
func captureEffects(effect: CaptureEffect) async throws {
    var metrics = Accuracy()
    for seed: UInt32 in [12, 432, 20_261_213] {
        let scenario = Scenario(fps: 240, seed: seed)
        let frames = try SyntheticFrames(scenario, effect: effect)
        let report = try await repeatedAnalysis(frames, point: scenario.actuationPoint)
        metrics.record(
            report, latency: scenario.expectedLatency, count: scenario.presses.count,
            missingFirst: effect == .missingResponse)
        #expect(report.summary.flagged == (effect == .droppedFrame ? 1 : 0))
    }
    try metrics.check(
        effect.rawValue, biasLimit: (effect == .droppedFrame ? 2.0 : 1.0) / 240,
        minimumCoverage: effect == .rollingShutter || effect == .exposureBlur ? 0.5 : 0.8)
}

@Test func slowedMovieUsesTimeScaleOnce() async throws {
    let scenario = Scenario(fps: 240, seed: 20_261_213)
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await FixtureWriter.write(scenario, to: url, effect: .slowedExport)
    let rate = try await RecordingInspector.nominalFPS(url)
    #expect(abs(rate - 30) < 0.01)
    let raw = try RecordingFrames(url: url, regions: scenario.regions, nominalFPS: rate)
    let uncorrected = try await Analysis.run(raw)
    #expect(uncorrected.presses.map(\.outcome) == [.rejected(.longHold), .rejected(.longHold)])
    #expect(uncorrected.slowMotionHint?.slowdownFactors == [8])
    var settings = DetectionSettings()
    settings.timeScale = 0.5
    let four = try await Replay.analyze(url, nominalFPS: rate, regions: scenario.regions, settings: settings)
    #expect(four.slowMotionHint?.slowdownFactors == [4, 8])
    let corrected = try RecordingFrames(url: url, regions: scenario.regions, nominalFPS: rate, timeScale: 0.125)
    let report = try await repeatedAnalysis(corrected, point: scenario.actuationPoint)
    #expect(report.slowMotionHint == nil)
    var metrics = Accuracy()
    metrics.record(report, latency: scenario.expectedLatency, count: 2)
    try metrics.check("8× HEVC", biasLimit: 1.0 / 240, minimumCoverage: 1)
}

private struct RealReference: Decodable {
    let fps: Double
    let regions: FrameRegions
    let actuationPoint: Double
    let expectedLatency: Double
    let pressCount: Int
}

private let realDirectory: URL = {
    var directory = URL(filePath: #filePath)
    for _ in 0..<5 { directory.deleteLastPathComponent() }
    return directory.appending(path: "Fixtures/real")
}()

private func realMovies() throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: realDirectory, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension.lowercased() == "mov" }
}

private let requireCalibration = ProcessInfo.processInfo.environment["LAGCAPTURE_REQUIRE_CALIBRATION"] == "1"

@Test(.enabled(if: try requireCalibration || !realMovies().isEmpty, "Requires iPhone recordings in Fixtures/real"))
func realCalibrationRecordings() async throws {
    let movies = try realMovies()
    try #require(!movies.isEmpty, "Add independent iPhone calibration movies and JSON to Fixtures/real")
    for url in movies {
        let data = try Data(contentsOf: url.deletingPathExtension().appendingPathExtension("json"))
        let reference = try JSONDecoder().decode(RealReference.self, from: data)
        let frames = try RecordingFrames(url: url, regions: reference.regions, nominalFPS: reference.fps)
        let report = try await repeatedAnalysis(frames, point: reference.actuationPoint)
        try #require(report.gapCount == 0, "Calibration recording contains frame gaps: \(url.lastPathComponent)")
        var metrics = Accuracy()
        metrics.record(report, latency: reference.expectedLatency, count: reference.pressCount)
        try metrics.check(url.lastPathComponent, biasLimit: frames.framePeriod, minimumCoverage: 0.9)
    }
}

@Test(arguments: [60, 120, 240])
func movingKeyPhaseSweep(fps: Int) async throws {
    var metrics = Accuracy()
    for seed: UInt32 in 1...64 {
        // Every column of the moving key is identical. Keep its full vertical resolution.
        let s = Scenario(fps: fps, seed: seed &* 2_654_435_761, regionWidth: 2)
        let analysis = try await repeatedAnalysis(SyntheticFrames(s), point: s.actuationPoint)
        metrics.record(analysis, latency: s.expectedLatency, count: s.presses.count)
    }
    #expect(metrics.errors.count == 128)
    try metrics.check("phase sweep \(fps)", biasLimit: 0.1 / Double(fps), minimumCoverage: 0.9)
}

@Test(arguments: [60, 120, 240], [50, 90])
func centeredCalibration(fps: Int, percent: Int) async throws {
    let scenario = Scenario(fps: fps, seed: 1, pattern: CalibrationPattern(crossingPercent: percent))
    let report = try await repeatedAnalysis(SyntheticFrames(scenario), point: scenario.actuationPoint)
    #expect(report.algorithmVersion == 6)
    var metrics = Accuracy()
    metrics.record(report, latency: 0.05, count: 2)
    try metrics.check("calibration \(percent)% \(fps)", biasLimit: 0.1 / Double(fps), minimumCoverage: 1)
}

@Test func shortGuideSlowMotionIsAmbiguous() async throws {
    for factor in [1, 4, 8] {
        let end = 50 + 50 * factor
        let frames = try SequenceFrames(end: end + 50, input: { (50..<end).contains($0) ? 100 : 0 })
        let report = try await Analysis.run(frames)
        switch factor {
        case 4: #expect(report.slowMotionHint?.slowdownFactors == [4])
        case 8: #expect(report.slowMotionHint?.slowdownFactors == [4, 8])
        default: #expect(report.slowMotionHint == nil)
        }
    }
}
