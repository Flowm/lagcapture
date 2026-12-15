import Foundation
import LagCaptureCore
import Testing

extension RecordedPattern {
    // Subtract the two sampling brackets directly, before any detector logic.
    // Include both crossing intervals when checking for gaps, in either order.
    fileprivate func opticalIntervals(rising: Bool, threshold: Int) throws -> [ClosedRange<Double>] {
        let inputs = crossings(1, rising: rising, threshold: threshold)
        let responses = crossings(2, rising: rising, threshold: threshold)
        try #require(inputs.count == responses.count)
        var clock = try FrameClock(nominalFPS: fps)
        let stamps = try samples.map { try clock.next(presentationTime: Double($0[0]) / timescale) }
        return zip(inputs, responses).compactMap { i, r in
            guard !stamps[Swift.min(i, r)...Swift.max(i, r)].contains(where: \.gapBefore) else { return nil }
            let lower = stamps[r - 1].presentationTime - stamps[i].presentationTime
            let upper = stamps[r].presentationTime - stamps[i - 1].presentationTime
            return lower...upper
        }
    }
}

private func midpoint(_ interval: ClosedRange<Double>) -> Double {
    (interval.lowerBound + interval.upperBound) / 2
}

// These expectations describe two immutable traces. They do not grade hardware accuracy.
struct OpticalTrace: Sendable {
    let id: String
    let rises, falls: Int
    let medianMS: Double
    let covered, simultaneous, shorter, flagged: Int

    static let recordings = [
        OpticalTrace(
            id: "16b146e9", rises: 26, falls: 25, medianMS: 29.09,
            covered: 7, simultaneous: 19, shorter: 13, flagged: 0),
        OpticalTrace(
            id: "9508db1a", rises: 29, falls: 30, medianMS: 62.33,
            covered: 10, simultaneous: 24, shorter: 12, flagged: 1),
    ]
}

@Test(arguments: OpticalTrace.recordings)
func recordedCalibrationTiming(expected: OpticalTrace) throws {
    let id = expected.id
    let pattern = try RecordedPattern.load(id)
    let requested = pattern.expectedLatency
    for level in [80, 125, 170] {
        let rises = try pattern.opticalIntervals(rising: true, threshold: level)
        let falls = try pattern.opticalIntervals(rising: false, threshold: level)
        try #require(rises.count == expected.rises)
        try #require(falls.count == expected.falls)
        let delays = rises.map(midpoint).sorted()
        let median = (delays[(delays.count - 1) / 2] + delays[delays.count / 2]) / 2
        let bias = delays.reduce(0, +) / Double(delays.count) - requested
        let covered = rises.count { $0.contains(requested) }
        let simultaneous = falls.count { midpoint($0) == 0 }
        print(
            "Optical \(id) luma \(level): median \(String(format: "%.2f", median * 1000)) ms, "
                + "bias \(String(format: "%.2f", bias * 1000)) ms, covered \(covered)/\(rises.count), "
                + "same-frame releases \(simultaneous)/\(falls.count)")
        #expect(abs(median * 1000 - expected.medianMS) < 0.01)
        #expect(bias < -pattern.framePeriod)
        #expect(falls.allSatisfy { $0.contains(0) })
        if level == 125 {
            #expect(covered == expected.covered)
            #expect(simultaneous == expected.simultaneous)
            let shorter = Double(pattern.delayFrames - 1) / pattern.refreshHz
            #expect(rises.count { $0.contains(shorter) } == expected.shorter)
        }
    }
}

// Hold the camera clock fixed, including gaps. Replace only the luma values
// with ideal one-step targets and sweep the first edge across its sample interval.
@Test(arguments: OpticalTrace.recordings)
func recordedCalibrationClock(expected: OpticalTrace) async throws {
    let id = expected.id
    let trace = try RecordedPattern.load(id)
    try #require(trace.travelFrames == 1 && trace.actuationPoint == 0.5)
    let first = try #require(trace.crossings(1).first)
    let before = Double(trace.samples[first - 1][0])
    let after = Double(trace.samples[first][0])
    let halfCycle = Int(trace.refreshHz.rounded())
    let delay = Double(trace.delayFrames) / trace.refreshHz
    var settings = DetectionSettings()
    settings.actuationPoint = trace.actuationPoint
    var worstBias = 0.0
    for phase in 0..<8 {
        let origin = before + (after - before) * (Double(phase) + 0.5) / 8
        var ideal = trace
        ideal.samples = trace.samples.map { sample in
            let elapsed = (Double(sample[0]) - origin) / trace.timescale
            let tick = Int(floor(elapsed * trace.refreshHz)) % (2 * halfCycle)
            let pressed = (0..<halfCycle).contains(tick)
            return [sample[0], pressed ? 235 : 16, pressed && tick >= trace.delayFrames ? 235 : 16]
        }
        let report = try await Analysis.run(ideal, settings: settings)
        #expect(report.gapCount == trace.gapCount)
        #expect(report.presses.count == trace.pressCount)
        #expect(report.summary.flagged == expected.flagged)
        for press in report.presses {
            guard case .measurement(let measurement) = press.outcome else {
                Issue.record("Expected an ideal step measurement, got \(press.outcome)")
                continue
            }
            #expect(measurement.uncertainty.contains(delay))
        }
        let clean = try #require(report.summary.unflagged)
        worstBias = max(worstBias, abs(clean.mean - delay))
    }
    print("Ideal steps on \(id) timestamps: worst unflagged bias \(String(format: "%.3f", worstBias * 1000)) ms")
    #expect(worstBias < 0.1 * trace.framePeriod)
}
