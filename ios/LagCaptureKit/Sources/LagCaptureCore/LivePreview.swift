import Accelerate
import Foundation

private struct LiveMeter {
    let region: FrameRegion
    let locked: Bool
    private var previous: Float?
    private var low = Float.infinity
    private var high = -Float.infinity

    init(_ region: FrameRegion, locked: Bool) {
        self.region = region
        self.locked = locked
    }

    mutating func level(_ pixels: [UInt8], baseline: [UInt8]) -> Double {
        guard let midpoint = region.flashMidpoint, let contrast = region.detectedContrast else {
            return Double(difference(baseline, pixels))
        }
        let mean = meanLuma(pixels)
        let halfSwing = Float(contrast) / 2
        // Lock can change exposure mid-flash. Keep the scan reference until
        // both levels persist across two readings, ignoring isolated spikes.
        if locked {
            if let previous {
                low = min(low, max(previous, mean))
                high = max(high, min(previous, mean))
            }
            previous = mean
        }
        let dark = high - low >= halfSwing ? low : Float(midpoint) - halfSwing
        return Double(max(0, mean - dark))
    }
}

/// Only owned luma samples cross the camera queue boundary. A lagging consumer
/// loses the oldest preview samples. The writer never awaits this stream.
public struct LiveFeed: Sendable {
    public struct Sample: Sendable {
        public let time: Double
        public let input, response, background: [UInt8]
        public let recording: Bool
        public let white: UInt8

        public init(
            time: Double, input: [UInt8], response: [UInt8], recording: Bool, white: UInt8 = 235,
            background: [UInt8] = []
        ) {
            self.time = time
            self.input = input
            self.response = response
            self.recording = recording
            self.white = white
            self.background = background
        }
    }

    public let regions: FrameRegions
    public let needsBackground: Bool
    private let stream: AsyncStream<Sample>
    private let sink: AsyncStream<Sample>.Continuation

    public init(regions: FrameRegions, needsBackground: Bool = false) {
        self.needsBackground = needsBackground
        self.regions = regions
        (stream, sink) = AsyncStream.makeStream(of: Sample.self, bufferingPolicy: .bufferingNewest(8))
    }

    /// Returns true if an earlier sample was displaced.
    @discardableResult public func send(_ sample: Sample) -> Bool {
        if case .dropped = sink.yield(sample) { return true }
        return false
    }

    public func finish() { sink.finish() }

    @concurrent public func monitor(
        format: CaptureFormat, settings: DetectionSettings, locked: Bool, initialSetup: SetupCheck? = nil,
        update: @MainActor @Sendable (LivePreview) -> Void
    ) async {
        guard var clock = try? FrameClock(nominalFPS: Double(format.fps)) else { return }
        var detector = ButtonDetector(settings: settings, regions: regions)
        var meters = FlickerCompensator()
        var inputMeter = LiveMeter(regions.input, locked: locked)
        var responseMeter = LiveMeter(regions.response, locked: locked)
        var first: Sample?
        var input = CheckAccumulator()
        var response = CheckAccumulator()
        var preview = LivePreview(setup: initialSetup)
        // The entire interval between two flashes can fit inside 80 ms.
        let refreshInterval = regions.pairedBars ? 1.0 / 30 : 0.08
        var lastUpdate = -Double.infinity
        #if DEBUG
            // Intentionally slow only the consumer for the on-device throughput check.
            let delay = min(100, UserDefaults.standard.integer(forKey: "LAGCAPTURE_PREVIEW_DELAY_MS"))
        #endif
        for await sample in stream {
            #if DEBUG
                if delay > 0 && sample.recording {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                }
            #endif
            if Task.isCancelled { return }
            if first == nil { first = sample }
            guard let baseline = first, !sample.input.isEmpty, !sample.response.isEmpty,
                baseline.input.count == sample.input.count, baseline.response.count == sample.response.count
            else { continue }
            let refresh = sample.time - lastUpdate >= refreshInterval
            if refresh {
                let levels = meters.adjusted(
                    input: sample.input, response: sample.response, background: sample.background)
                preview.input = inputMeter.level(levels.0, baseline: baseline.input)
                preview.response = responseMeter.level(levels.1, baseline: baseline.response)
                lastUpdate = sample.time
            }
            if locked && preview.setup == nil {
                input.add(sample.input, white: sample.white)
                response.add(sample.response, white: sample.white)
                if sample.time - baseline.time >= 0.5 {
                    preview.completedSetup = SetupCheck(input, response, regions: regions, settings: settings, frameHeight: format.height)
                }
            }
            if sample.recording, let stamp = try? clock.next(presentationTime: sample.time) {
                detector.consume(
                    RegionFrame(
                        stamp: stamp, input: sample.input, response: sample.response, background: sample.background))
                if let press = detector.nextPreviewPress() {
                    preview.last = press
                    preview.count += 1
                    await update(preview)
                    continue
                }
            }
            if refresh { await update(preview) }
        }
        guard !Task.isCancelled else { return }
        if locked && preview.setup == nil && input.count > 0 {
            preview.partialSetup = SetupCheck(input, response, regions: regions, settings: settings, frameHeight: format.height)
        }
        await update(preview)
    }
}

extension SetupCheck {
    init(_ input: CheckAccumulator, _ response: CheckAccumulator, regions: FrameRegions, settings: DetectionSettings, frameHeight: Int) {
        self.init(
            input: input.result, response: response.result, samples: input.count,
            unstableResponse: response.maxChange >= regions.responseThreshold(settings),
            heightWarning: regions.heightWarning(frameHeight: frameHeight))
    }
}

public struct LivePreview: Sendable {
    public fileprivate(set) var input = 0.0
    public fileprivate(set) var response = 0.0
    // A short take still gets readings in Review. Only a full resting
    // interval is suitable for reuse when the user discards that take.
    public fileprivate(set) var completedSetup: SetupCheck?
    fileprivate var partialSetup: SetupCheck?
    public var setup: SetupCheck? { completedSetup ?? partialSetup }
    public fileprivate(set) var count = 0
    public fileprivate(set) var last: Press?
    public init(setup: SetupCheck? = nil) { completedSetup = setup }
}

struct CheckAccumulator {
    var count = 0
    var maxChange: Float = 0
    private var low = Double.infinity
    private var high = -Double.infinity
    private var noise = 0.0
    private var contrast = 0.0
    private var clipped = 0.0
    private var previous: [UInt8] = []
    private var previousMean = 0.0

    mutating func add(_ pixels: [UInt8], white: UInt8) {
        let values = vDSP.integerToFloatingPoint(pixels, floatingPointType: Float.self)
        let mean = Double(vDSP.mean(values))
        low = min(low, mean)
        high = max(high, mean)
        contrast += sqrt(max(0, Double(vDSP.meanSquare(values)) - mean * mean))
        clipped += Double(pixels.count { $0 >= white - min(2, white) }) / Double(pixels.count)
        if count > 0 {
            let change = difference(pixels, previous)
            maxChange = max(maxChange, change)
            // Remove whole-frame brightness variation from the noise estimate.
            let delta = vDSP.subtract(values, vDSP.integerToFloatingPoint(previous, floatingPointType: Float.self))
            noise += Double(vDSP.meanMagnitude(vDSP.add(Float(previousMean - mean), delta)))
        }
        count += 1
        previous = pixels
        previousMean = mean
    }

    var result: RegionCheck {
        RegionCheck(
            noise: noise / Double(max(1, count - 1)), flicker: high - low,
            contrast: contrast / Double(count), clippedFraction: clipped / Double(count))
    }
}
