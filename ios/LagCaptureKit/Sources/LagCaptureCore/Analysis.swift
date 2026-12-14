/// All event times and intervals are seconds on the scaled Recording timeline.
public struct DetectionSettings: Codable, Equatable, Sendable {
    public var timeScale = 1.0
    public var actuationPoint = 0.9
    public var inputSensitivity = 0.75
    public var responseSensitivity = 0.75
    public var minimumRest = 0.4
    public var minimumHold = 0.1
    public var maximumHold = 2.0
    // Absent in recordings made before flicker compensation was available.
    private var reduceFlicker: Bool?
    public var flickerCompensation: Bool {
        get { reduceFlicker == true }
        set { reduceFlicker = newValue ? true : nil }
    }

    public init() {}

    // Higher Sensitivity admits smaller mean absolute differences in 8-bit luma.
    public var inputThreshold: Float { Float(18 - 16 * inputSensitivity) }
    public var responseThreshold: Float { Float(18 - 16 * responseSensitivity) }

    func validate() throws {
        guard timeScale.isFinite, timeScale > 0, actuationPoint > 0, actuationPoint <= 1,
            (0...1).contains(inputSensitivity), (0...1).contains(responseSensitivity),
            minimumRest.isFinite, minimumRest >= 0, minimumHold > 0,
            maximumHold.isFinite, maximumHold >= minimumHold
        else { throw AnalysisError.invalidSettings }
    }
}

public enum AnalysisError: Error {
    case invalidSettings, invalidRegion, emptyRecording
}

public struct Event: Codable, Equatable, Sendable {
    public let time: Double
    public let frame: Int
    public let bracket: ClosedRange<Double>
}

public struct Measurement: Codable, Equatable, Sendable {
    public let latency: Double
    public let uncertainty: ClosedRange<Double>
    public let travelRange: ClosedRange<Double>
    public let flagged: Bool
}

public enum RejectionReason: String, Codable, Sendable {
    case shortRest = "rest too short"
    case shortHold = "held too briefly"
    case longHold = "held too long"
    case lowContrast = "too little contrast"
    case unstable = "no stable Hold"
}

public enum PressOutcome: Codable, Equatable, Sendable {
    case measurement(Measurement)
    case rejected(RejectionReason)
    case earlyResponse
    case missedResponse
}

public struct Press: Codable, Equatable, Sendable {
    public let travel: ClosedRange<Double>
    public let hold: Double
    public let rest: Double
    public let input: Event?
    public let response: Event?
    public let outcome: PressOutcome
    public var excluded = false
    public var manualInput: Bool?
    public var noisyResponse: Bool?
    public var recoveredRest: Bool?
}

public struct Analysis: Codable, Equatable, Sendable {
    public static let currentVersion = 5
    public let algorithmVersion: Int
    public let settings: DetectionSettings
    public let regions: FrameRegions
    public let frameCount: Int
    public let gapCount: Int
    public let unstableResponse: Bool
    public var initialCheck: SetupCheck?
    public var presses: [Press]
    public var summary: AnalysisSummary { AnalysisSummary(presses) }

    public static func run<S: FrameSource>(
        _ frames: S, settings: DetectionSettings = .init(), frameHeight: Int? = nil,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Analysis {
        try settings.validate()
        var detector = ButtonDetector(settings: settings, regions: frames.regions)
        let regions = frames.regions
        var input = CheckAccumulator()
        var response = CheckAccumulator()
        var lastProgress = -Double.infinity
        for try await frame in frames {
            try Task.checkCancellation()
            guard regions.input.matches(frame.input), regions.response.matches(frame.response) else {
                throw AnalysisError.invalidRegion
            }
            if frameHeight != nil && frame.stamp.measurementTime < min(settings.minimumRest, 0.5) {
                input.add(frame.input, white: 235)
                response.add(frame.response, white: 235)
            }
            if let progress, frame.stamp.measurementTime - lastProgress >= 0.25 {
                lastProgress = frame.stamp.measurementTime
                progress(lastProgress)
            }
            detector.consume(frame)
        }
        var result = try detector.finish(regions: regions)
        if let frameHeight, input.count >= 2 {
            result.initialCheck = SetupCheck(
                input: input.result, response: response.result, samples: input.count,
                unstableResponse: response.maxChange >= regions.response.threshold(settings.responseThreshold),
                heightWarning: regions.heightWarning(frameHeight: frameHeight))
        }
        return result
    }
}

extension FrameRegion {
    func matches(_ bytes: [UInt8]) -> Bool {
        width > 0 && height > 0 && bytes.count / width == height && bytes.count % width == 0
    }
}
