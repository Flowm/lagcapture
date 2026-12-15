import LagCaptureCore

/// Hundredths of a second make protocol boundaries and interpolated crossings explicit.
package struct SequenceFrames: FrameSource {
    package var regions = FrameRegions(
        input: .init(x: 0, y: 0, width: 2, height: 1),
        response: .init(x: 2, y: 0, width: 1, height: 1))
    package let framePeriod = 0.01
    package var samples = [RegionFrame]()

    package init(
        end: Int = 200, gaps: Set<Int> = [], response: (Int) -> UInt8 = { $0 >= 65 ? 200 : 0 },
        input: (Int) -> UInt8 = { (50..<150).contains($0) ? 100 : 0 }
    ) throws {
        var clock = try FrameClock(nominalFPS: 100)
        for i in 0...end where !gaps.contains(i) {
            let stamp = try clock.next(presentationTime: Double(i) / 100)
            samples.append(RegionFrame(stamp: stamp, input: [input(i), 200 - input(i)], response: [response(i)]))
        }
    }

    package func makeAsyncIterator() -> AsyncStream<RegionFrame>.Iterator {
        AsyncStream { stream in
            for sample in samples { stream.yield(sample) }
            stream.finish()
        }.makeAsyncIterator()
    }
}
