import LagCaptureCore

/// Display refreshes and camera frames use separate clocks.
public struct CalibrationPattern: Codable, Sendable {
    public enum Position: String, Codable, Sendable { case higher, beside, lower }

    public let refreshHz, travelFrames, crossingPercent, delayFrames: Int
    public let position: Position

    /// The final Travel step is also the first full refresh of the Hold.
    public static func maximumTravelFrames(refreshHz: Int, delayFrames: Int) -> Int {
        let holdFrames = Int((Double(refreshHz) * DetectionSettings().minimumHold).rounded(.up))
        return refreshHz - max(delayFrames, holdFrames - 1)
    }

    public init(
        refreshHz: Int = 60, travelFrames: Int = 6, crossingPercent: Int = 50,
        delayFrames: Int = 3, position: Position = .beside
    ) {
        precondition((24...500).contains(refreshHz) && (1...100).contains(crossingPercent))
        precondition(travelFrames > 0 && delayFrames >= 0)
        precondition(travelFrames <= Self.maximumTravelFrames(refreshHz: refreshHz, delayFrames: delayFrames))
        self.refreshHz = refreshHz
        self.travelFrames = travelFrames
        self.crossingPercent = crossingPercent
        self.delayFrames = delayFrames
        self.position = position
    }

    /// The first refresh of the Press already shows one step of Travel.
    var crossingStep: Int { (travelFrames * crossingPercent + 99) / 100 }

    // Mirror the displayed bar. Only the two levels around the crossing
    // must be symmetric. Keep a monotonic ramp on either side.
    func fill(step: Int) -> Double {
        guard step > 0 else { return 0 }
        guard step < travelFrames else { return 1 }
        let target = Double(crossingPercent) / 100
        let gap =
            crossingStep == 1
            ? target
            : crossingStep == travelFrames
                ? 1 - target
                : min(0.5 / Double(travelFrames), target, 1 - target)
        if step < crossingStep {
            return (target - gap) * Double(step) / Double(crossingStep - 1)
        }
        return 1 - (1 - target - gap) * Double(travelFrames - step) / Double(travelFrames - crossingStep)
    }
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
    public init(fps: Int, seed: UInt32, pattern: CalibrationPattern? = nil, regionWidth: Int = 192) {
        precondition([60, 120, 240].contains(fps))
        precondition((1...192).contains(regionWidth))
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
            input: FrameRegion(x: 32, y: 120, width: regionWidth, height: 48),
            response: FrameRegion(x: 288, y: 120 + offset, width: regionWidth, height: 48))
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

/// Perturb capture independently of the continuous motion and the expected event times.
public enum CaptureEffect: String, CaseIterable, Sendable {
    case clean, sensorNoise, occlusion, exposureBlur, rollingShutter, pwm, missingResponse, droppedFrame, unevenTiming, slowedExport
}

public struct SyntheticFrames: FrameSource {
    public let scenario: Scenario
    public let effect: CaptureEffect
    public var regions: FrameRegions { scenario.regions }
    public var framePeriod: Double { clock.framePeriod }
    private let clock: FrameClock

    public init(_ scenario: Scenario, effect: CaptureEffect = .clean) throws {
        self.scenario = scenario
        self.effect = effect
        let scale = effect == .slowedExport ? 0.125 : 1
        clock = try FrameClock(nominalFPS: Double(scenario.fps) * scale, timeScale: scale)
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(scenario: scenario, effect: effect, clock: clock)
    }

    public struct Iterator: AsyncIteratorProtocol {
        fileprivate let scenario: Scenario
        fileprivate let effect: CaptureEffect
        fileprivate var clock: FrameClock
        fileprivate var index = 0

        public mutating func next() async throws -> RegionFrame? {
            try Task.checkCancellation()
            let rate = Double(scenario.fps)
            if effect == .droppedFrame && index == Int((scenario.presses[0].responseEvent * rate).rounded(.up)) {
                index += 1
            }
            guard index < scenario.frameCount else { return nil }
            let jitter = effect == .unevenTiming && index > 0 ? (index.isMultiple(of: 2) ? 0.2 : -0.2) : 0
            let time = (Double(index) + jitter) / rate
            let stamp = try clock.next(presentationTime: effect == .slowedExport ? time * 8 : time)
            index += 1
            return scenario.render(stamp, effect: effect)
        }
    }
}

extension Scenario {
    fileprivate func render(_ stamp: FrameStamp, effect: CaptureEffect) -> RegionFrame {
        let input = regions.input
        let response = regions.response
        let t = stamp.measurementTime
        let rate = Double(fps)
        var pixels = [UInt8](repeating: 16, count: input.width * input.height)
        var screen = [UInt8](repeating: 16, count: response.width * response.height)
        if let pattern {
            let tick = Int((t * Double(pattern.refreshHz) + 1e-10).rounded(.down))
            let step = tick % (2 * pattern.refreshHz) - pattern.refreshHz + 1
            let columns = Int((Double(input.width) * pattern.fill(step: step)).rounded())
            if columns > 0 {
                for y in 0..<input.height {
                    let start = y * input.width
                    pixels.fill(235, at: start, count: columns)
                }
            }
            if step >= pattern.crossingStep + pattern.delayFrames {
                screen = [UInt8](repeating: 235, count: response.width * response.height)
            }
        } else if effect == .exposureBlur || effect == .rollingShutter {
            // Integrate five samples over half a frame for blur. For rolling shutter
            // shift the sampling time of each sensor row over a 4 ms readout.
            let samples = effect == .exposureBlur ? 5 : 1
            for y in 0..<input.height {
                let rowOffset = effect == .rollingShutter ? 0.004 * Double(input.y + y) / Double(height) : 0
                var key = 0
                var display = 0
                for sample in 0..<samples {
                    let time = t + rowOffset + Double(sample - samples / 2) / (8 * rate)
                    let top = keyTop(at: time)
                    key += (top..<(top + input.height / 2)).contains(y) ? 235 : 16
                    display += responseLit(at: time) ? 235 : 16
                }
                pixels.fill(UInt8(key / samples), at: y * input.width, count: input.width)
                screen.fill(UInt8(display / samples), at: y * response.width, count: response.width)
            }
        } else {
            // A bright key moves without changing the mean brightness of its region.
            let start = keyTop(at: t) * input.width
            let count = input.height / 2 * input.width
            pixels.fill(235, at: start, count: count)
            if effect == .occlusion {
                // A finger covers the middle third of the key.
                for row in 0..<input.height {
                    let left = row * input.width + input.width / 3
                    pixels.fill(105, at: left, count: input.width / 3)
                }
            }
            let lit = responseLit(at: t) && !(effect == .missingResponse && t < presses[0].release)
            let pulse = effect == .pwm && (t * 137).truncatingRemainder(dividingBy: 1) < 0.4
            screen = [UInt8](repeating: (lit ? 235 : 16) - (pulse ? 4 : 0), count: screen.count)
        }
        if effect == .sensorNoise {
            var state = seed &+ UInt32(stamp.number) &* 2_654_435_761
            func perturb(_ bytes: inout [UInt8]) {
                for index in bytes.indices {
                    state = state &* 1_664_525 &+ 1_013_904_223
                    bytes[index] = UInt8(clamping: Int(bytes[index]) + Int(state >> 29) - 4)
                }
            }
            perturb(&pixels)
            perturb(&screen)
        }
        return RegionFrame(stamp: stamp, input: pixels, response: screen)
    }

    private func keyTop(at time: Double) -> Int {
        guard let press = presses.last(where: { $0.travelStart <= time }) else { return 0 }
        let fraction =
            time < press.release
            ? min(1, (time - press.travelStart) / (press.holdStart - press.travelStart))
            : max(0, 1 - (time - press.release) / 0.04)
        let progress = fraction * fraction * (3 - 2 * fraction)
        return Int((progress * Double(regions.input.height / 2)).rounded())
    }

    private func responseLit(at time: Double) -> Bool {
        presses.contains { time >= $0.responseEvent && time < $0.release }
    }
}

extension Array where Element == UInt8 {
    fileprivate mutating func fill(_ value: UInt8, at start: Int, count: Int) {
        withUnsafeMutableBufferPointer { buffer in
            UnsafeMutableBufferPointer(rebasing: buffer[start..<(start + count)]).update(repeating: value)
        }
    }
}
