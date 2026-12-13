import LagCaptureCore

/// Display refreshes and camera frames use separate clocks.
public struct CalibrationPattern: Codable, Sendable {
    public enum Position: String, Codable, Sendable { case higher, beside, lower }

    public let refreshHz, travelFrames, crossingPercent, delayFrames: Int
    public let position: Position

    public init(
        refreshHz: Int = 60, travelFrames: Int = 6, crossingPercent: Int = 50,
        delayFrames: Int = 3, position: Position = .beside
    ) {
        precondition((24...500).contains(refreshHz) && (1...100).contains(crossingPercent))
        precondition(travelFrames > 0 && delayFrames >= 0 && travelFrames <= refreshHz - delayFrames)
        self.refreshHz = refreshHz
        self.travelFrames = travelFrames
        self.crossingPercent = crossingPercent
        self.delayFrames = delayFrames
        self.position = position
    }

    /// The first refresh of the Press already shows one step of Travel.
    var crossingStep: Int { (travelFrames * crossingPercent + 99) / 100 }
}

public struct TruePress: Codable, Sendable {
    public let travelStart, holdStart, inputEvent, responseEvent, release: Double
}

public struct Scenario: Encodable, Sendable {
    public let seed: UInt32
    public let fps: Int
    public let width = 512
    public let height = 288
    public let regions: FrameRegions
    public let pattern: CalibrationPattern?
    public let actuationPoint: Double
    public let expectedLatency: Double
    public let presses: [TruePress]
    public let frameCount: Int

    /// Plan both Presses in seconds before choosing any camera samples.
    public init(fps: Int, seed: UInt32, pattern: CalibrationPattern? = nil) {
        precondition([60, 120, 240].contains(fps))
        self.seed = seed
        self.fps = fps
        self.pattern = pattern
        frameCount = fps * 5
        let offset =
            switch pattern?.position {
            case .higher: -80
            case .lower: 80
            default: 0
            }
        regions = FrameRegions(
            input: FrameRegion(x: 32, y: 120, width: 192, height: 48),
            response: FrameRegion(x: 288, y: 120 + offset, width: 192, height: 48))
        if let pattern {
            let hz = Double(pattern.refreshHz)
            actuationPoint = Double(pattern.crossingPercent) / 100
            expectedLatency = Double(pattern.delayFrames) / hz
            presses = [1, 3].map { start in
                let firstTick = start * pattern.refreshHz
                let eventTick = firstTick + pattern.crossingStep - 1
                return TruePress(
                    travelStart: Double(start),
                    holdStart: Double(firstTick + pattern.travelFrames - 1) / hz,
                    inputEvent: Double(eventTick) / hz,
                    responseEvent: Double(eventTick + pattern.delayFrames) / hz, release: Double(start + 1))
            }
        } else {
            // Vary phase and Travel independently of the camera sampling rate.
            var state = seed
            func random() -> Double {
                state = state &* 1_664_525 &+ 1_013_904_223
                return Double(state) / 4_294_967_296
            }
            actuationPoint = 0.5
            let latency = 0.037
            expectedLatency = latency
            presses = [1.0, 3.0].map { base in
                let start = base + random() * 0.05
                let travel = 0.040 + random() * 0.040
                let event = start + travel / 2
                return TruePress(
                    travelStart: start, holdStart: start + travel, inputEvent: event,
                    responseEvent: event + latency, release: start + travel + 1)
            }
        }
    }
}

public struct SyntheticFrames: FrameSource {
    public let scenario: Scenario
    public var regions: FrameRegions { scenario.regions }
    public var framePeriod: Double { 1 / Double(scenario.fps) }
    private let clock: FrameClock

    public init(_ scenario: Scenario) throws {
        self.scenario = scenario
        clock = try FrameClock(nominalFPS: Double(scenario.fps))
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(scenario: scenario, clock: clock)
    }

    public struct Iterator: AsyncIteratorProtocol {
        fileprivate let scenario: Scenario
        fileprivate var clock: FrameClock
        fileprivate var index = 0

        public mutating func next() async throws -> RegionFrame? {
            guard index < scenario.frameCount else { return nil }
            try Task.checkCancellation()
            let stamp = try clock.next(presentationTime: Double(index) / Double(scenario.fps))
            index += 1
            return scenario.render(stamp)
        }
    }
}

extension Scenario {
    fileprivate func render(_ stamp: FrameStamp) -> RegionFrame {
        let input = regions.input
        let response = regions.response
        var pixels = [UInt8](repeating: 16, count: input.width * input.height)
        let lit: Bool
        if let pattern {
            // Match the page's one second of Rest followed by one second of pressing.
            let tick = stamp.number * pattern.refreshHz / fps
            let step = tick % (2 * pattern.refreshHz) - pattern.refreshHz + 1
            let columns = input.width * min(pattern.travelFrames, max(0, step)) / pattern.travelFrames
            if columns > 0 {
                for y in 0..<input.height {
                    let start = y * input.width
                    pixels.replaceSubrange(start..<(start + columns), with: repeatElement(235, count: columns))
                }
            }
            lit = step >= pattern.crossingStep + pattern.delayFrames
        } else {
            // A bright key moves down without changing the mean brightness of its region.
            let t = stamp.measurementTime
            var progress = 0.0
            if let press = presses.last(where: { $0.travelStart <= t }) {
                let fraction =
                    t < press.release
                    ? min(1, (t - press.travelStart) / (press.holdStart - press.travelStart))
                    : max(0, 1 - (t - press.release) / 0.04)
                progress = fraction * fraction * (3 - 2 * fraction)
            }
            let rows = input.height / 2
            let start = Int((progress * Double(rows)).rounded()) * input.width
            let count = rows * input.width
            pixels.replaceSubrange(start..<(start + count), with: repeatElement(235, count: count))
            lit = presses.contains { t >= $0.responseEvent && t < $0.release }
        }
        return RegionFrame(
            stamp: stamp, input: pixels,
            response: [UInt8](repeating: lit ? 235 : 16, count: response.width * response.height))
    }
}
