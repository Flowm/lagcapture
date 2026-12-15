import Foundation
import LagCaptureFixtures
import Testing

@testable import LagCaptureCore

@Test func flickerReductionPreservesEventTiming() async throws {
    var frames = try SequenceFrames()
    frames.samples = frames.samples.map { sample in
        let n = sample.stamp.number
        let shift = n.isMultiple(of: 2) ? 0 : 16
        let key = (50..<150).contains(n) ? [140 + shift, 60 + shift] : [100 + shift, 100 + shift]
        let screen = n >= 65 ? 200 : 32
        let background = [UInt8](repeating: UInt8(90 + shift), count: 40) + [UInt8](repeating: UInt8(screen), count: 8)
        return RegionFrame(
            stamp: sample.stamp, input: key.map { UInt8($0) },
            response: [UInt8(screen + shift)], background: background)
    }
    let raw = try await Analysis.run(frames)
    #expect(raw.summary.rejected > 0)
    var settings = DetectionSettings()
    settings.flickerCompensation = true
    let clean = try await Analysis.run(frames, settings: settings)
    #expect(clean.presses.count == 1)
    #expect(clean.summary.measurements == 1)
    #expect(clean.presses.first?.input?.frame == 50)
    #expect(clean.presses.first?.response?.frame == 65)
    let trace = try await ReviewTrace.read(frames, settings: settings)
    #expect(trace.points[49].input == 0)
    #expect(trace.points[63].response == 0)
    #expect(trace.points[65].response == 168)
    #expect(trace.frame(atMeasurementTime: 0.65) == 65)
    #expect(try JSONDecoder().decode(DetectionSettings.self, from: JSONEncoder().encode(settings)) == settings)
    #expect(
        try JSONDecoder().decode(DetectionSettings.self, from: JSONEncoder().encode(raw.settings)).flickerCompensation
            == false)
}

@Test func flickerDoesNotIntroduceAChangeOnAStableDisplay() {
    var filter = FlickerCompensator()
    let base = [UInt8](repeating: 100, count: 24)
    _ = filter.adjusted(input: [56], response: [20], background: base)
    let dim = filter.adjusted(input: [46], response: [20], background: [UInt8](repeating: 90, count: 24))
    #expect(dim.0 == [56] && dim.1 == [20])
    let flash = filter.adjusted(input: [56], response: [210], background: [UInt8](repeating: 210, count: 24))
    #expect(flash.0 == [56] && flash.1 == [210])
    let noReference = filter.adjusted(input: [50], response: [44], background: [])
    #expect(noReference.0 == [50] && noReference.1 == [44])
}

@Test func mixedPixelsSaturateInsteadOfWrapping() {
    var filter = FlickerCompensator()
    _ = filter.adjusted(input: [16, 100], response: [235, 120], background: .init(repeating: 100, count: 24))
    let bright = filter.adjusted(input: [16, 148], response: [235, 120], background: .init(repeating: 124, count: 24))
    #expect(bright.0 == [0, 124])
    let dim = filter.adjusted(input: [16, 100], response: [235, 72], background: .init(repeating: 76, count: 24))
    #expect(dim.1 == [255, 96])
}

@Test func changedRestRecoversAfterRelease() async throws {
    var frames = try SequenceFrames(
        end: 930, response: { $0 % 200 >= 165 ? 200 : 0 },
        input: { $0 % 200 >= 150 ? 100 : 0 })
    frames.samples = frames.samples.map { f in
        RegionFrame(
            stamp: f.stamp, input: f.input.map { $0 + (f.stamp.number >= 100 ? 24 : 0) },
            response: f.response)
    }
    let report = try await Analysis.run(frames)
    #expect(report.presses.first?.recoveredRest == true)
    #expect(report.summary.rejected == 1)
    #expect(report.summary.measurements == 3)
    #expect(report.presses.compactMap { $0.response?.frame } == [365, 565, 765])
}

@Test func weakResponseNeedsConfirmationWithoutMovingTheEvent() async throws {
    let frames = try SequenceFrames(response: { [21, 52, 61, 65, 66].contains($0) ? 7 : 0 })
    let report = try await Analysis.run(frames)
    #expect(report.presses.first?.response?.frame == 65)
    #expect(report.presses.first?.noisyResponse == true)
    let flash = try await Analysis.run(SequenceFrames(response: { $0 == 65 ? 12 : 0 }))
    #expect(flash.presses.first?.response?.frame == 65)
    let gap = try await Analysis.run(SequenceFrames(gaps: [66], response: { $0 == 65 || $0 == 67 ? 7 : 0 }))
    #expect(gap.summary.missed == 1)
}

@Test func importCheckMeasuresOnlyInitialRestWithoutChangingDetection() async throws {
    let frames = try SequenceFrames(
        response: { $0 == 21 || $0 >= 65 ? 200 : 0 },
        input: { $0 < 40 ? UInt8($0 % 2 * 5) : (50..<150).contains($0) ? 100 : 0 })
    let baseline = try await Analysis.run(frames)
    let report = try await Analysis.run(frames, frameHeight: 1)
    let check = try #require(report.initialCheck)
    #expect(check.samples == 40)
    #expect(check.input.noise == 5)
    #expect(check.unstableResponse)
    #expect(baseline.initialCheck == nil)
    #expect(report.presses == baseline.presses)
}

@Test func pairedBarsIgnoreSpillAndDimmingButKeepGenuineEarlyResponses() async throws {
    let regions = FrameRegions(
        input: FrameRegion(x: 0, y: 0, width: 1, height: 1, detectedContrast: 180, flashMidpoint: 120),
        response: FrameRegion(x: 1, y: 0, width: 1, height: 1, detectedContrast: 160, flashMidpoint: 120))
    var settings = DetectionSettings()
    settings.actuationPoint = 0.5
    for rise in [50, 59, 200] {
        let frames = try SequenceFrames(regions: regions, end: 180) { t in
            let input: UInt8 = t == 50 ? 90 : (51..<135).contains(t) ? 210 : 30
            // Dark transient, then reflection, then an independent bright step.
            let response: UInt8 = t >= rise && t < 135 ? 220 : t == 50 ? 10 : (51..<135).contains(t) ? 115 : 60
            return (input, response)
        }
        let report = try await Analysis.run(frames, settings: settings)
        let press = try #require(report.presses.first)
        #expect(press.input?.frame == 51)
        if rise == 200 {
            #expect(press.outcome == .missedResponse)
        } else {
            #expect(press.response?.frame == rise)
            #expect(report.summary.early == (rise == 50 ? 1 : 0))
            #expect(report.summary.measurements == (rise == 59 ? 1 : 0))
        }
        let trace = try await ReviewTrace.read(frames, settings: settings)
        #expect(trace.matches(report))
        if rise == 59 {
            #expect(trace.points[50].response == 0)
            #expect(trace.points[51].response < Double(regions.responseThreshold(settings)))
            #expect(trace.points[59].response >= Double(regions.responseThreshold(settings)))
            let old = try await ReviewTrace.read(frames, settings: settings, revision: 7)
            #expect(old.points[50].response == 50)
        }
    }
}

@Test func cameraLockCanPutTheOpeningHoldBelowThePreviewMidpoint() async throws {
    let regions = FrameRegions(
        input: FrameRegion(x: 0, y: 0, width: 1, height: 1, detectedContrast: 200, flashMidpoint: 120),
        response: FrameRegion(x: 1, y: 0, width: 1, height: 1, detectedContrast: 160, flashMidpoint: 100))
    for release in [0, 50] {
        let frames = try SequenceFrames(regions: regions) { t in
            let input: UInt8 = t < release || (100..<175).contains(t) ? 110 : 20
            let response: UInt8 = t < release || (107..<175).contains(t) ? 180 : 20
            return (input, response)
        }
        let report = try await Analysis.run(frames)
        #expect(report.presses.map { $0.input?.frame } == [100])
        #expect(report.presses.map { $0.response?.frame } == [107])
        #expect(report.presses.first?.rest == Double(100 - release) / 100)
        #expect(report.responseThreshold == 80)
        #expect(regions.responseThreshold(report.settings, revision: 7) == 30)
        let trace = try await ReviewTrace.read(frames, settings: report.settings)
        #expect(trace.matches(report))
        #expect(trace.points[100].input == 90)
        if release > 0 {
            let legacy = try await ReviewTrace.read(frames, settings: report.settings, revision: 8)
            #expect(legacy.points[100].input == 0)
        }
    }
}
