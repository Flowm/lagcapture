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
    #expect(report.algorithmVersion == 9)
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

/// The two patch means provide a detector-independent check of visible edges.
struct RecordedPattern: Decodable, FrameSource {
    let fps, timescale, actuationPoint, refreshHz, expectedLatency: Double
    let pressCount, gapCount, travelFrames, delayFrames: Int
    var samples: [[Int]]
    var previewRegions: FrameRegions?
    var framePeriod: Double { 1 / fps }

    static func load(_ id: String) throws -> Self {
        let url = realDirectory.appending(path: id + "-luma.json")
        let pattern = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try #require(
            !pattern.samples.isEmpty
                && pattern.samples.allSatisfy {
                    $0.count == 3 && UInt8(exactly: $0[1]) != nil && UInt8(exactly: $0[2]) != nil
                })
        return pattern
    }

    func crossings(_ column: Int, rising: Bool = true, threshold: Int = 125) -> [Int] {
        samples.indices.dropFirst().filter {
            let before = samples[$0 - 1][column] >= threshold
            let after = samples[$0][column] >= threshold
            return before != after && after == rising
        }
    }

    var regions: FrameRegions {
        if let previewRegions { return previewRegions }
        func patch(_ column: Int) -> FrameRegion {
            let levels = samples.map { $0[column] }.sorted()
            let contrast = levels[3 * levels.count / 4] - levels[levels.count / 4]
            return FrameRegion(x: column - 1, y: 0, width: 1, height: 1, detectedContrast: UInt8(contrast))
        }
        return FrameRegions(input: patch(1), response: patch(2))
    }

    func makeAsyncIterator() -> AsyncThrowingStream<RegionFrame, Error>.Iterator {
        AsyncThrowingStream { stream in
            do {
                var clock = try FrameClock(nominalFPS: fps)
                for sample in samples {
                    let stamp = try clock.next(presentationTime: Double(sample[0]) / timescale)
                    stream.yield(RegionFrame(stamp: stamp, input: [UInt8(sample[1])], response: [UInt8(sample[2])]))
                }
                stream.finish()
            } catch { stream.finish(throwing: error) }
        }.makeAsyncIterator()
    }

    func checkEdges(_ report: Analysis) throws {
        let inputs = crossings(1)
        let responses = crossings(2)
        try #require(inputs.count == pressCount && responses.count == pressCount)
        #expect(report.frameCount == samples.count)
        #expect(report.gapCount == gapCount)
        #expect(report.summary.measurements == pressCount)
        try #require(report.presses.count == pressCount)
        for (index, press) in report.presses.enumerated() {
            let input = try #require(press.input)
            let response = try #require(press.response)
            #expect(abs(input.frame - inputs[index]) <= 1)
            #expect(abs(response.frame - responses[index]) <= 1)
        }
    }
}

@Test(arguments: ["16b146e9", "9508db1a"])
func recordedResponseWithExposureAndSpill(id: String) async throws {
    let original = try RecordedPattern.load(id)
    func bar(_ column: Int) -> FrameRegion {
        let levels = original.samples.map { $0[column] }.sorted()
        let tail = levels.count / 20
        let low = levels[tail]
        let high = levels[levels.count - tail - 1]
        return FrameRegion(
            x: column - 1, y: 0, width: 1, height: 1, detectedContrast: UInt8(high - low),
            flashMidpoint: UInt8((high + low) / 2))
    }
    let placement = FrameRegions(input: bar(1), response: bar(2))
    var settings = DetectionSettings()
    settings.actuationPoint = original.actuationPoint
    // Keep the original timestamps and reference crossings. Alter only
    // Response after placement, including the interval before its flash.
    for (gain, spill) in [(0.6, 20), (1.0, -45), (1.25, 60), (1.5, 50)] {
        var frames = original
        frames.previewRegions = placement
        for (i, sample) in original.samples.enumerated() {
            let reflection = sample[1] >= 125 && sample[2] < 125 ? spill : 0
            let value = 16 + Int((Double(sample[2] - 16) * gain).rounded()) + reflection
            frames.samples[i][2] = min(235, max(16, value))
        }
        try original.checkEdges(await Analysis.run(frames, settings: settings))
    }
}

@Test(arguments: ["16b146e9", "9508db1a"])
func recordedCalibrationEdges(id: String) async throws {
    let pattern = try RecordedPattern.load(id)
    let report = try await repeatedAnalysis(pattern, point: pattern.actuationPoint)
    try pattern.checkEdges(report)

    // Check the requested delay separately with a deterministic display clock.
    let display = CalibrationPattern(
        refreshHz: Int(pattern.refreshHz.rounded()), travelFrames: pattern.travelFrames,
        crossingPercent: Int(pattern.actuationPoint * 100), delayFrames: pattern.delayFrames)
    let ideal = Scenario(fps: Int(pattern.fps), seed: 1, pattern: display)
    let simulated = try await repeatedAnalysis(SyntheticFrames(ideal), point: pattern.actuationPoint)
    var metrics = Accuracy()
    metrics.record(simulated, latency: pattern.expectedLatency, count: ideal.presses.count)
    try metrics.check("ideal display \(id)", biasLimit: pattern.framePeriod, minimumCoverage: 1)

    if let folder = ProcessInfo.processInfo.environment["LAGCAPTURE_REFERENCE_DIR"] {
        let movie = try referenceMovie(in: URL(filePath: folder), id: id)
        let regions = try #require(try await Replay.discoverRegions(movie))
        let frames = try RecordingFrames(url: movie, regions: regions, nominalFPS: pattern.fps)
        let full = try await repeatedAnalysis(frames, point: pattern.actuationPoint)
        try pattern.checkEdges(full)
        let mean = try #require(full.summary.statistics?.mean)
        let covered = full.presses.count {
            guard case .measurement(let measurement) = $0.outcome else { return false }
            return measurement.uncertainty.contains(pattern.expectedLatency)
        }
        print("Original \(id): mean \(mean * 1000) ms, requested delay covered \(covered)/\(pattern.pressCount)")
    }
}
