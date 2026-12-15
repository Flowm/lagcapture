import Foundation

public enum TimingSource: String, Codable, Sendable {
    case file, photosResource, liveCamera

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        // Older versions recorded PhotoKit provenance without checking the clock.
        if raw == "photosOriginal" {
            self = .photosResource
        } else if let value = Self(rawValue: raw) {
            self = value
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown timing source")
        }
    }
}

public struct RecordingInfo: Codable, Equatable, Sendable {
    public let source: TimingSource
    public let recordedAt: Date?
    public let width, height: Int
    public let fps, duration: Double
    public let codec: String
    public let transform: CGAffineTransform
    public let device: String?
    public let stabilizationEnabled: Bool?
    public let liveCapture: LiveCapture?

    public init(
        source: TimingSource, recordedAt: Date?, width: Int, height: Int,
        fps: Double, duration: Double, codec: String, transform: CGAffineTransform,
        device: String? = nil, stabilizationEnabled: Bool? = nil, liveCapture: LiveCapture? = nil
    ) {
        self.source = source
        self.recordedAt = recordedAt
        self.width = width
        self.height = height
        self.fps = fps
        self.duration = duration
        self.codec = codec
        self.transform = transform
        self.device = device
        self.stabilizationEnabled = stabilizationEnabled
        self.liveCapture = liveCapture
    }
}

public struct RunDetails: Codable, Equatable, Sendable {
    public var title = ""
    public var description = ""
    public var expectedLatency: Double?
    public var isDemo: Bool?

    public init() {}
}

public struct PlacedRegion: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case input, response }
    public enum Placement: String, Codable, Sendable { case manual, automatic }
    public let role: Role
    public let placement: Placement
    public let rect: FrameRegion
    public let sensitivity: Double
}

public enum Correction: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case input, response }
    case exclude(press: Int)
    case include(press: Int)
    case removeResponse(frame: Int)
    case moveResponse(from: Int, to: Int)
    case accept(press: Int, inputFrame: Int?, resolvedInput: Event? = nil, resolvedResponse: Event? = nil)
    case move(press: Int, event: Kind, frame: Int)
    case delete(press: Int, event: Kind)
    case add(event: Kind, frame: Int)
    case pair(inputFrame: Int, responseFrame: Int)
}

public struct TestRun: Identifiable, Codable, Equatable, Sendable {
    public enum InputKind: String, Codable, Sendable { case button }
    public let formatVersion: Int
    public let id: String
    public let createdAt: Date
    public let appVersion: String
    public let recording: RecordingInfo
    public var details: RunDetails
    public let inputKind: InputKind
    public private(set) var regions: [PlacedRegion]
    public internal(set) var analysis: Analysis
    public internal(set) var unpairedResponses: [Event]?
    public var corrections: [Correction]
    var history: CorrectionHistory?

    init(
        draft: RunDraft, appVersion: String, recording: RecordingInfo, details: RunDetails,
        analysis: Analysis
    ) {
        formatVersion = 1
        id = draft.id
        createdAt = draft.createdAt
        self.appVersion = appVersion
        self.recording = recording
        self.details = details
        inputKind = .button
        self.analysis = analysis
        regions = Self.placements(for: analysis)
        corrections = []
    }

    private static func placements(for analysis: Analysis) -> [PlacedRegion] {
        [
            PlacedRegion(
                role: .input, placement: analysis.regions.input.detectedContrast == nil ? .manual : .automatic,
                rect: analysis.regions.input,
                sensitivity: analysis.settings.inputSensitivity),
            PlacedRegion(
                role: .response, placement: analysis.regions.response.detectedContrast == nil ? .manual : .automatic,
                rect: analysis.regions.response,
                sensitivity: analysis.settings.responseSensitivity),
        ]
    }

    mutating func replaceAnalysis(_ analysis: Analysis) {
        regions = Self.placements(for: analysis)
        self.analysis = analysis
        history = nil
        unpairedResponses = nil
        corrections = []
    }
}

public struct ReviewMetrics: Sendable {
    public let typicalInterval: ClosedRange<Double>?
    public let bias, coverage, worstError: Double?

    public init(analysis: Analysis, expectedLatency: Double?) {
        let values = analysis.presses.compactMap { press -> Measurement? in
            guard !press.excluded, case .measurement(let measurement) = press.outcome else { return nil }
            return measurement
        }
        if let lower = Statistics(values.map { $0.uncertainty.lowerBound })?.median,
            let upper = Statistics(values.map { $0.uncertainty.upperBound })?.median
        {
            typicalInterval = lower...upper
        } else {
            typicalInterval = nil
        }
        if let expectedLatency, !values.isEmpty {
            let errors = values.map { $0.latency - expectedLatency }
            bias = errors.reduce(0, +) / Double(errors.count)
            worstError = errors.map(abs).max()
            let matches = values.count {
                $0.uncertainty.lowerBound - 1e-9 <= expectedLatency
                    && expectedLatency <= $0.uncertainty.upperBound + 1e-9
            }
            coverage = Double(matches) / Double(values.count)
        } else {
            bias = nil
            coverage = nil
            worstError = nil
        }
    }
}

/// The same four-second Hold can come from either guide cadence.
public enum SlowMotionHint: Int, Sendable, CaseIterable {
    case twoSeconds = 2
    case fourSeconds = 4
    case eightSeconds = 8

    public var slowdownFactors: [Int] {
        switch self {
        case .twoSeconds: [4]
        case .fourSeconds: [4, 8]
        case .eightSeconds: [8]
        }
    }
}

extension Analysis {
    public var slowMotionHint: SlowMotionHint? {
        SlowMotionHint.allCases.first { hint in
            let duration = Double(hint.rawValue)
            let matches = presses.count { press in
                // A 500 ms Hold slowed by 4 still fits the default protocol.
                if case .rejected(let reason) = press.outcome, reason != .longHold { return false }
                return abs(press.hold - duration) <= duration * 0.2
            }
            return matches * 2 > presses.count
        }
    }
}
