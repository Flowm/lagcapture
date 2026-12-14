import Foundation

/// Runs are in library order, newest first. An import can supply the
/// detection settings but has no say in the camera format.
public struct LiveDefaults: Sendable {
    public let previous: TestRun?
    public let format: CaptureFormat?

    public init(entries: [LibraryEntry]) {
        let recent = entries.lazy.map(\.run).filter { $0.details.isDemo != true }
        previous = recent.first
        format = recent.compactMap { $0.recording.liveCapture?.format }.first
    }
}

public struct CaptureFormat: Codable, Equatable, Hashable, Sendable {
    public let width, height, fps: Int

    public init(width: Int, height: Int, fps: Int) {
        self.width = width
        self.height = height
        self.fps = fps
    }

    public static let diagnostic = CaptureFormat(width: 1920, height: 1080, fps: 240)

    /// Keep the fastest rate first, preferring fewer pixels at the same rate.
    public static func supported(by available: (CaptureFormat) -> Bool) -> [CaptureFormat] {
        [240, 120, 60].flatMap { rate in
            [
                CaptureFormat(width: 1280, height: 720, fps: rate),
                CaptureFormat(width: 1920, height: 1080, fps: rate),
            ].filter(available)
        }
    }

    public static func preferred(in formats: [CaptureFormat], previous: CaptureFormat?) -> CaptureFormat? {
        guard let previous else { return formats.first }
        if formats.contains(previous) { return previous }
        return formats.first { $0.fps == previous.fps } ?? formats.first
    }

    public func exposure(metered: Double, minimum: Double, maximum: Double) -> Double {
        min(1 / Double(fps), maximum, max(minimum, min(metered, 0.25 / Double(fps))))
    }
}

extension FrameRegions {
    public func rescaled(from: CaptureFormat, to: CaptureFormat) -> FrameRegions {
        if from.width == to.width && from.height == to.height { return self }
        func scale(_ rect: FrameRegion) -> FrameRegion {
            let w = max(1, rect.width * to.width / from.width)
            let h = max(1, rect.height * to.height / from.height)
            return FrameRegion(
                x: min(to.width - w, rect.x * to.width / from.width),
                y: min(to.height - h, rect.y * to.height / from.height), width: w, height: h)
        }
        return FrameRegions(input: scale(input), response: scale(response))
    }

    public func heightWarning(frameHeight: Int) -> Bool {
        abs(input.y + input.height / 2 - response.y - response.height / 2) > frameHeight / 4
    }
}

public struct CameraLock: Codable, Equatable, Sendable {
    public let exposureSeconds: Double
    public let lensAperture: Float?
    public let iso, lensPosition, redGain, greenGain, blueGain: Float

    public init(
        exposureSeconds: Double, iso: Float, lensPosition: Float, lensAperture: Float? = nil, redGain: Float,
        greenGain: Float, blueGain: Float
    ) {
        self.exposureSeconds = exposureSeconds
        self.lensAperture = lensAperture
        self.iso = iso
        self.lensPosition = lensPosition
        self.redGain = redGain
        self.greenGain = greenGain
        self.blueGain = blueGain
    }
}

public struct LiveCapture: Codable, Equatable, Sendable {
    public let format: CaptureFormat
    public let lock: CameraLock
    public let setup: SetupCheck?
    public let cameraDrops, writerStalls, previewDrops: Int
    public let maxCallbackMS: Double
    public var incomplete: Bool?

    public init(
        format: CaptureFormat, lock: CameraLock, setup: SetupCheck?, cameraDrops: Int,
        writerStalls: Int, previewDrops: Int, maxCallbackMS: Double
    ) {
        self.format = format
        self.lock = lock
        self.setup = setup
        self.cameraDrops = cameraDrops
        self.writerStalls = writerStalls
        self.previewDrops = previewDrops
        self.maxCallbackMS = maxCallbackMS
    }
}

/// All brightness measurements use 8-bit luma except the clipped pixel fraction.
public struct RegionCheck: Codable, Equatable, Sendable {
    public let noise, flicker, contrast, clippedFraction: Double
}

public struct SetupCheck: Codable, Equatable, Sendable {
    public let input, response: RegionCheck
    public let samples: Int
    public let unstableResponse, heightWarning: Bool

    public var warnings: [String] {
        var result: [String] = []
        for (name, check) in [("Input", input), ("Response", response)] {
            if check.noise > 4 { result.append("\(name) is noisy. Add light or steady the camera.") }
            if check.flicker > 8 { result.append("\(name) brightness fluctuates. Check for flicker.") }
            if check.contrast < 6 { result.append("\(name) has low contrast.") }
            if check.clippedFraction > 0.05 { result.append("\(name) highlights are clipped.") }
        }
        if unstableResponse { result.append("Response changed during Rest. Choose a still area.") }
        if heightWarning { result.append("Align the regions vertically to reduce rolling shutter error.") }
        if samples < 3 { result.append("Too few frames for a reliable Setup Check.") }
        return result
    }
}
