import LagCaptureCore
import LagCaptureMedia
import Testing

@Test(arguments: [60.0, 120.0, 240.0])
func reorderedFramesWithNonzeroStart(fps: Double) throws {
    let timing = try FrameTiming(timestamps: [0, 3, 1, 2].map { 10 + Double($0) / fps }, nominalFPS: fps)
    #expect(timing.frameCount == 4)
    #expect(abs(timing.measuredFPS - fps) < 0.00001)
    #expect(abs(timing.medianInterval - 1 / fps) < 0.00001)
    #expect(timing.gapCount == 0)
}

@Test func gapIsStrictlyLongerThanOneAndAHalfPeriods() throws {
    let timing = try FrameTiming(timestamps: [0, 1.5, 3.01, 7], nominalFPS: 1)
    #expect(timing.gapCount == 2)
    #expect(timing.span == 7)
    #expect(abs(timing.longestInterval - 3.99) < 0.00001)
}

@Test func invalidTracks() {
    for values: [Double] in [[], [0], [1, 1], [1, .nan], [.infinity, 0]] {
        #expect(throws: FrameTiming.InvalidTrack.self) {
            try FrameTiming(timestamps: values, nominalFPS: 240)
        }
    }
    #expect(throws: FrameTiming.InvalidTrack.self) {
        try FrameTiming(timestamps: [0, 1], nominalFPS: 0)
    }
}

@Test func exactCutoffAtNonzeroTime() throws {
    let timing = try FrameTiming(timestamps: [10, 10.00625, 10.012501], nominalFPS: 240)
    #expect(timing.gapCount == 1)
}
