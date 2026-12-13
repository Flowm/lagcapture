/// Timing of a video track in presentation order. All intervals are in seconds.
public struct FrameTiming: Sendable {
    public let frameCount: Int
    public let span: Double
    public let medianInterval: Double
    public let longestInterval: Double
    public let gapCount: Int
    public let nominalFPS: Double

    public var measuredFPS: Double { Double(frameCount - 1) / span }

    public enum InvalidTrack: Error {
        case invalidRate, insufficientFrames, invalidTimestamp
    }

    public init(timestamps: [Double], nominalFPS: Double) throws {
        guard nominalFPS.isFinite, nominalFPS > 0 else { throw InvalidTrack.invalidRate }
        guard timestamps.count >= 2 else { throw InvalidTrack.insufficientFrames }
        guard timestamps.allSatisfy(\.isFinite) else { throw InvalidTrack.invalidTimestamp }

        // Compressed video can arrive in decode order, including reordered B-frames.
        let times = timestamps.sorted()
        let intervals = zip(times.dropFirst(), times).map(-).sorted()
        guard intervals[0] > 0 else { throw InvalidTrack.invalidTimestamp }
        self.nominalFPS = nominalFPS
        frameCount = times.count
        span = times[times.count - 1] - times[0]
        medianInterval = (intervals[(intervals.count - 1) / 2] + intervals[intervals.count / 2]) / 2
        longestInterval = intervals[intervals.count - 1]
        // Subtracting timestamps far from zero can round an exact cutoff upward.
        let tolerance = max(times[0].ulp, times[times.count - 1].ulp)
        gapCount = intervals.count { $0 > 1.5 / nominalFPS + tolerance }
    }
}
