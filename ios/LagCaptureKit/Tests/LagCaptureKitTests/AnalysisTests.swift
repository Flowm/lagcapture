import Foundation
import Testing

@testable import LagCaptureCore

/// Hundredths of a second make protocol boundaries and interpolated crossings explicit.
struct SequenceFrames: FrameSource {
    var regions = FrameRegions(
        input: .init(x: 0, y: 0, width: 2, height: 1),
        response: .init(x: 2, y: 0, width: 1, height: 1))
    let framePeriod = 0.01
    var samples = [RegionFrame]()

    init(
        end: Int = 200, gaps: Set<Int> = [], response: (Int) -> UInt8 = { $0 >= 65 ? 200 : 0 },
        input: (Int) -> UInt8 = { (50..<150).contains($0) ? 100 : 0 }
    ) throws {
        var clock = try FrameClock(nominalFPS: 100)
        for i in 0...end where !gaps.contains(i) {
            let stamp = try clock.next(presentationTime: Double(i) / 100)
            samples.append(RegionFrame(stamp: stamp, input: [input(i), 200 - input(i)], response: [response(i)]))
        }
    }

    func makeAsyncIterator() -> AsyncStream<RegionFrame>.Iterator {
        AsyncStream { stream in
            for sample in samples { stream.yield(sample) }
            stream.finish()
        }.makeAsyncIterator()
    }
}

private func ramp(_ tick: Int) -> UInt8 {
    if tick >= 150 { return 0 }
    return UInt8(clamping: min(100, (tick - 49) * 10))
}

@Test(arguments: [0.5, 0.75, 0.9])
func interpolatesProgress(point: Double) async throws {
    var settings = DetectionSettings()
    settings.actuationPoint = point
    let analysis = try await Analysis.run(SequenceFrames(input: ramp), settings: settings)
    let press = try #require(analysis.presses.first)
    let input = try #require(press.input)
    #expect(abs(input.time - (0.49 + point * 0.1)) < 1e-10)
    #expect(analysis.presses.count == 1)
    guard case .measurement(let measurement) = press.outcome else {
        Issue.record("Missing measurement")
        return
    }
    #expect(abs(measurement.travelRange.lowerBound - 0.055) < 1e-10)
    #expect(abs(measurement.travelRange.upperBound - 0.155) < 1e-10)
    #expect(measurement.travelRange.contains(measurement.latency))
}

@Test func gapBracketsUseActualNeighbors() async throws {
    var settings = DetectionSettings()
    settings.actuationPoint = 0.5
    let report = try await Analysis.run(SequenceFrames(gaps: [53, 54, 64], input: ramp), settings: settings)
    let press = try #require(report.presses.first)
    #expect(press.input?.bracket == 0.52...0.55)
    #expect(press.response?.bracket == 0.63...0.65)
    guard case .measurement(let measurement) = press.outcome else {
        Issue.record("Missing measurement")
        return
    }
    #expect(measurement.uncertainty == (0.63 - 0.55)...(0.65 - 0.52))
    #expect(report.gapCount == 2)
    #expect(measurement.flagged)
    #expect(report.summary.unflagged == nil)
    #expect(report.summary.statistics?.count == 1)
    let between = try await Analysis.run(SequenceFrames(gaps: [60]))
    #expect(between.summary.flagged == 1)
    let outside = try await Analysis.run(SequenceFrames(gaps: [40, 66]))
    #expect(outside.summary.flagged == 0)
}

@Test func firstResponseWinsAndWindowIsBounded() async throws {
    let early = try await Analysis.run(SequenceFrames(response: { $0 == 51 || $0 == 64 ? 255 : 0 }, input: ramp))
    #expect(early.presses.first?.outcome == .earlyResponse)
    #expect(early.presses.first?.response?.time == 0.505)
    #expect(early.summary.responseWarning)
    var settings = DetectionSettings()
    settings.actuationPoint = 1
    let exact = try await Analysis.run(SequenceFrames(response: { $0 >= 100 ? 255 : 0 }), settings: settings)
    #expect(exact.summary.measurements == 1)
    let late = try await Analysis.run(SequenceFrames(response: { $0 >= 101 ? 255 : 0 }), settings: settings)
    #expect(late.presses.first?.outcome == .missedResponse)
    #expect(late.summary.statistics == nil)
    let afterRelease = try await Analysis.run(SequenceFrames(input: { (50..<60).contains($0) ? 100 : 0 }))
    #expect(afterRelease.summary.measurements == 1)
    let adjacent = try await Analysis.run(
        SequenceFrames(
            response: { $0 >= 70 ? 255 : 0 },
            input: { (50..<60).contains($0) || (70..<110).contains($0) ? 100 : 0 }))
    #expect(adjacent.presses.map(\.outcome) == [.missedResponse, .rejected(.shortRest)])
}

@Test func protocolLimitsAndEndOfRecording() async throws {
    for (start, length, reason): (Int, Int, RejectionReason?) in [
        (39, 100, .shortRest), (40, 100, nil), (50, 9, .shortHold), (50, 10, nil),
        (50, 200, nil), (50, 201, .longHold),
    ] {
        let report = try await Analysis.run(
            SequenceFrames(
                end: 300,
                input: {
                    (start..<(start + length)).contains($0) ? 100 : 0
                }))
        #expect(report.presses.count == 1)
        if let reason {
            #expect(report.presses.first?.outcome == .rejected(reason))
            #expect(report.presses.first?.input == nil)
        } else {
            #expect(report.summary.measurements == 1)
        }
    }
    let truncated = try await Analysis.run(SequenceFrames(end: 53))
    #expect(truncated.presses.first?.outcome == .rejected(.shortHold))
    let noResponse = try await Analysis.run(SequenceFrames(end: 61))
    #expect(noResponse.presses.first?.outcome == .missedResponse)
    let still = try await Analysis.run(SequenceFrames(end: 45))
    #expect(still.presses.isEmpty)
    #expect(!still.summary.responseWarning)
}

@Test func independentSensitivityAndContrast() async throws {
    let weak = try SequenceFrames(response: { $0 >= 65 ? 5 : 0 }, input: { (50..<150).contains($0) ? 9 : 0 })
    let baseline = try await Analysis.run(weak)
    #expect(baseline.presses.first?.outcome == .rejected(.lowContrast))
    var settings = DetectionSettings()
    settings.inputSensitivity = 1
    let missed = try await Analysis.run(weak, settings: settings)
    #expect(missed.summary.missed == 1)
    settings.responseSensitivity = 1
    let measured = try await Analysis.run(weak, settings: settings)
    #expect(measured.summary.measurements == 1)
    let flicker = try await Analysis.run(SequenceFrames(response: { $0.isMultiple(of: 2) ? 0 : 20 }))
    #expect(flicker.unstableResponse)
    settings.actuationPoint = .nan
    await #expect(throws: AnalysisError.self) { try await Analysis.run(weak, settings: settings) }
}

@Test func statisticsAndWarningDenominator() async throws {
    let analysis = try await Analysis.run(SequenceFrames())
    var press = try #require(analysis.presses.first)
    #expect(analysis.summary.statistics?.jitter == nil)
    var presses = [Press]()
    for i in 1...5 {
        let measurement = Measurement(latency: Double(i), uncertainty: 0...5, travelRange: 0...5, flagged: i == 4)
        presses.append(
            Press(
                travel: press.travel, hold: press.hold, rest: press.rest,
                input: press.input, response: press.response, outcome: .measurement(measurement), excluded: i == 5))
    }
    let summary = AnalysisSummary(presses)
    let stats = try #require(summary.statistics)
    #expect(stats.minimum == 1 && stats.maximum == 4 && stats.mean == 2.5 && stats.median == 2.5)
    #expect(abs(stats.p95 - 3.85) < 1e-12)
    let jitter = try #require(stats.jitter)
    #expect(abs(jitter - (5.0 / 3.0).squareRoot()) < 1e-12)
    #expect(summary.unflagged?.median == 2)
    #expect(summary.unflagged?.p95 == 2.9)
    #expect(summary.measurements == 5 && summary.excluded == 1 && summary.flagged == 1)
    press.excluded = true
    #expect(AnalysisSummary([press]).statistics == nil)
    let missed = Press(
        travel: press.travel, hold: press.hold, rest: press.rest,
        input: press.input, response: nil, outcome: .missedResponse)
    #expect(!AnalysisSummary(Array(repeating: press, count: 19) + [missed]).responseWarning)
    #expect(AnalysisSummary(Array(repeating: press, count: 18) + [missed]).responseWarning)
}

@Test func cumulativeTravelAndGradualRelease() async throws {
    let source = try SequenceFrames(
        end: 250, response: { $0 >= 96 ? 200 : 0 },
        input: { tick in
            if tick < 50 { return 0 }
            if tick < 100 { return UInt8((tick - 49) * 2) }
            if tick < 150 { return 100 }
            return UInt8(max(0, 100 - 2 * (tick - 149)))
        })
    var settings = DetectionSettings()
    settings.actuationPoint = 0.5
    let report = try await Analysis.run(source, settings: settings)
    #expect(report.summary.measurements == 1)
    #expect(report.presses.count == 1)
    let input = try #require(report.presses.first?.input)
    #expect(abs(input.time - 0.74) < 1e-10)
}

@Test func jsonRoundTripKeepsEventsAndExclusions() async throws {
    var report = try await Analysis.run(SequenceFrames(gaps: [63]))
    report.presses[0].excluded = true
    let encoded = try JSONEncoder().encode(report)
    let saved = try JSONDecoder().decode(Analysis.self, from: encoded)
    #expect(saved == report)
    #expect(saved.summary.statistics == nil)
    #expect(saved.summary.flagged == 1)
}

@Test func lowActuationIncludesMotionBelowTheThreshold() async throws {
    var settings = DetectionSettings()
    settings.actuationPoint = 0.1
    var frames = try SequenceFrames(input: {
        $0 < 50 || $0 >= 150 ? 0 : UInt8(min(100, ($0 - 49) * 5))
    })
    frames.regions = FrameRegions(input: .init(x: 0, y: 0, width: 2, height: 1, detectedContrast: 100),
        response: frames.regions.response)
    let report = try await Analysis.run(frames, settings: settings)
    let press = try #require(report.presses.first)
    #expect(press.input?.time == 0.51)
    #expect(press.input?.bracket == 0.50...0.51)
    #expect(press.travel.lowerBound == 0.49)
    guard case .measurement(let measurement) = press.outcome else {
        Issue.record("Missing low-actuation Measurement")
        return
    }
    #expect(measurement.uncertainty.contains(0.135))
    let trace = try await ReviewTrace.read(frames, settings: settings)
    #expect(trace.points[51].progress == 0.1)
    let old = try await ReviewTrace.read(frames, settings: settings, revision: 4)
    #expect(old.crossings[0.52]?.time == 0.525)

    settings.actuationPoint = 0.01
    let slow = try SequenceFrames(input: {
        $0 < 50 || $0 >= 150 ? 0 : UInt8(min(100, ($0 - 49) * 2))
    })
    let manual = try await Analysis.run(slow, settings: settings)
    #expect(manual.presses.first?.input?.time == 0.495)
}

@Test func lowActuationKeepsResponseAndGapInTheSearchWindow() async throws {
    let frames = try SequenceFrames(gaps: [51], response: { $0 == 52 ? 200 : 0 }, input: {
        $0 < 50 || $0 >= 175 ? 0 : UInt8(min(100, $0 - 49))
    })
    var settings = DetectionSettings()
    settings.actuationPoint = 0.015
    let report = try await Analysis.run(frames, settings: settings)
    #expect(report.summary.flagged == 1)
    #expect(report.presses.first?.response?.time == 0.51)
    #expect(report.presses.first?.input?.bracket == 0.50...0.52)
    let trace = try await ReviewTrace.read(frames, settings: settings)
    #expect(trace.points[51].response == 200)
}

@Test(arguments: [0.1, 0.25, 0.5, 0.9])
func stationaryOffsetDoesNotShortenRest(point: Double) async throws {
    let frames = try SequenceFrames(response: { $0 >= 90 ? 200 : 0 }, input: { i in
        if (75..<125).contains(i) { return 100 }
        return i == 0 ? 0 : 1
    })
    var settings = DetectionSettings()
    settings.actuationPoint = point
    let report = try await Analysis.run(frames, settings: settings)
    #expect(report.summary.measurements == 1)
    let press = try #require(report.presses.first)
    #expect(press.rest == 0.75)
    #expect(press.travel.lowerBound == 0.74)
    #expect(press.input?.time == 0.745)
}

@Test(arguments: [0.25, 0.5, 0.9])
func interpolateFromSubthresholdPredecessor(point: Double) async throws {
    var frames = try SequenceFrames(input: { i in
        if i == 49 { return 15 }
        return (50..<120).contains(i) ? 100 : 0
    })
    frames.regions = .init(input: .init(x: 0, y: 0, width: 2, height: 1, detectedContrast: 100),
        response: frames.regions.response)
    var settings = DetectionSettings()
    settings.actuationPoint = point
    let report = try await Analysis.run(frames, settings: settings)
    let event = try #require(report.presses.first?.input)
    #expect(event.bracket == 0.49...0.50)
    #expect(abs(event.time - (0.49 + 0.01 * (point - 0.15) / 0.85)) < 1e-10)
    let trace = try await ReviewTrace.read(frames, settings: settings)
    #expect(trace.points[49].progress == 0.15)
    #expect(trace.crossings[0.48] == event)
    if point >= 0.5 {
        let legacy = try await ReviewTrace.read(frames, settings: settings, revision: 5)
        #expect(legacy.crossings[0.49]?.time == 0.495)
    }
}
