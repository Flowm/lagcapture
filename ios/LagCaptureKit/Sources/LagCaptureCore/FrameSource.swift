/// Coordinates in the encoded brightness plane, before display transforms.
public struct FrameRegion: Codable, Equatable, Sendable {
    public let x, y, width, height: Int

    /// Typical change in luma measured during placement, absent for manual boxes.
    public let detectedContrast: UInt8?

    /// Midpoint between the dark and lit levels of an automatically paired bar.
    public let flashMidpoint: UInt8?

    /// Revision 7 estimated spill before the Response flash. Retain it for replay.
    public let detectedSpill: UInt8?

    public init(x: Int, y: Int, width: Int, height: Int, detectedContrast: UInt8? = nil, flashMidpoint: UInt8? = nil, detectedSpill: UInt8? = nil) {
        self.detectedContrast = detectedContrast
        self.flashMidpoint = flashMidpoint
        self.detectedSpill = detectedSpill
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// Keep the user's Sensitivity floor. On a high-contrast target, reject
    /// small exposure transients relative to the observed Rest-to-Hold swing.
    public func threshold(_ floor: Float) -> Float {
        max(floor + Float(detectedSpill ?? 0), Float(detectedContrast ?? 0) * min(0.35, floor / 32))
    }

    public func fits(width: Int, height: Int) -> Bool {
        x >= 0 && y >= 0 && self.width > 0 && self.height > 0
            && x <= width && y <= height && self.width <= width - x && self.height <= height - y
    }
}

public struct FrameRegions: Codable, Equatable, Sendable {
    public let input, response: FrameRegion

    var pairedBars: Bool { input.flashMidpoint != nil && response.flashMidpoint != nil }

    /// Reference level for setup, live meters and the review chart.
    public func responseThreshold(_ settings: DetectionSettings, revision: Int = Analysis.currentVersion) -> Float {
        ResponseThreshold(settings: settings, regions: self, revision: revision).minimum
    }

    public init(input: FrameRegion, response: FrameRegion) {
        self.input = input
        self.response = response
    }
}

/// A zero-based presentation index, original seek time and scaled time in seconds.
public struct FrameStamp: Equatable, Codable, Sendable {
    public let number: Int
    public let presentationTime: Double
    public let measurementTime: Double
    public let gapBefore: Bool
}

public struct FrameClock: Sendable {
    public enum InvalidTiming: Error { case invalidRate, invalidScale, invalidTimestamp }

    public let framePeriod: Double
    private let timeScale: Double
    private var start: Double?
    private var previous: FrameStamp?

    /// Time Scale is the multiplier from file time to real time (1/8 for an 8× slowdown).
    public init(nominalFPS: Double, timeScale: Double = 1) throws {
        guard nominalFPS.isFinite, nominalFPS > 0 else { throw InvalidTiming.invalidRate }
        guard timeScale.isFinite, timeScale > 0 else { throw InvalidTiming.invalidScale }
        self.timeScale = timeScale
        framePeriod = timeScale / nominalFPS
    }

    public mutating func next(presentationTime time: Double) throws -> FrameStamp {
        guard time.isFinite, previous.map({ time > $0.presentationTime }) ?? true else {
            throw InvalidTiming.invalidTimestamp
        }
        let origin = start ?? time
        let elapsed = (time - origin) * timeScale
        let gap =
            previous.map {
                let tolerance = max(time.ulp, $0.presentationTime.ulp) * timeScale
                return (time - $0.presentationTime) * timeScale > 1.5 * framePeriod + tolerance
            } ?? false
        let stamp = FrameStamp(
            number: (previous?.number ?? -1) + 1, presentationTime: time,
            measurementTime: elapsed, gapBefore: gap)
        start = origin
        previous = stamp
        return stamp
    }
}

/// The two owned, tightly packed 8-bit brightness planes outlive the camera or decoder callback.
public struct RegionFrame: Sendable {
    public let stamp: FrameStamp
    public let input, response, background: [UInt8]

    public init(stamp: FrameStamp, input: [UInt8], response: [UInt8], background: [UInt8] = []) {
        self.stamp = stamp
        self.input = input
        self.response = response
        self.background = background
    }
}

public protocol FrameSource: AsyncSequence where Element == RegionFrame {
    var regions: FrameRegions { get }
    var framePeriod: Double { get }
}
