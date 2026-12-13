import Foundation
import Testing

@testable import LagCaptureCore
@testable import LagCaptureMedia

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

@Test func flickerReferenceSkipsRegionsAndPadding() {
    let regions = FrameRegions(
        input: .init(x: 0, y: 0, width: 4, height: 12),
        response: .init(x: 12, y: 0, width: 4, height: 12))
    var bytes = [UInt8](repeating: 255, count: 24 * 12)
    for y in 0..<12 {
        for x in 4..<12 { bytes[y * 24 + x] = 100 }
    }
    let background = bytes.withUnsafeBytes {
        regions.backgroundSamples(base: $0.baseAddress!, stride: 24, width: 16, height: 12)
    }
    #expect(background == [UInt8](repeating: 100, count: 96))
}

@Test func rearCameraOrientationKeepsEncodedRegionsAligned() {
    let format = CaptureFormat.diagnostic
    let shape = CGRect(x: 0, y: 0, width: format.width, height: format.height)
    let region = FrameRegion(x: 40, y: 15, width: 210, height: 60)
    for rotation in [CameraRotation.portrait, .landscapeLeft, .landscapeRight, .upsideDown] {
        let transform = rotation.transform(for: format)
        let bounds = shape.applying(transform)
        #expect(bounds.origin == .zero)
        #expect((bounds.height > bounds.width) == (rotation == .portrait || rotation == .upsideDown))
        let map = VideoGeometry(size: shape.size, orientation: transform, viewport: CGSize(width: 380, height: 510))
        #expect(map.encoded(map.display(region)) == region)
        if rotation == .portrait {
            #expect(CGPoint(x: 0, y: 0).applying(transform) == CGPoint(x: 1080, y: 0))
            #expect(CGPoint(x: 1920, y: 1080).applying(transform) == CGPoint(x: 0, y: 1920))
        }
    }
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
    var frames = try SequenceFrames(end: 930, response: { $0 % 200 >= 165 ? 200 : 0 },
        input: { $0 % 200 >= 150 ? 100 : 0 })
    frames.samples = frames.samples.map { f in
        RegionFrame(stamp: f.stamp, input: f.input.map { $0 + (f.stamp.number >= 100 ? 24 : 0) },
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
