import AVFoundation
import LagCaptureCore

public enum Replay {
    public static func info(
        for url: URL, source: TimingSource, originalDate: Date? = nil,
        device: String? = nil, liveCapture: LiveCapture? = nil
    ) async throws -> RecordingInfo {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
            let format = try await track.load(.formatDescriptions).first
        else { throw DiagnosticError.unavailable("Select a file with a readable video track.") }
        let (fps, transform) = try await track.load(.nominalFrameRate, .preferredTransform)
        let duration = try await asset.load(.duration).seconds
        let dimensions = format.dimensions
        guard fps.isFinite, fps > 0, duration.isFinite, duration > 0,
            dimensions.width > 0, dimensions.height > 0, transform.a * transform.d != transform.b * transform.c
        else { throw DiagnosticError.unavailable("This video has invalid dimensions or timing.") }
        let date = try? await asset.load(.creationDate)?.load(.dateValue)
        let codec = CMFormatDescriptionGetMediaSubType(format)
        let letters = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: codec >> $0) }
        return RecordingInfo(
            source: source, recordedAt: originalDate ?? date, width: Int(dimensions.width),
            height: Int(dimensions.height), fps: liveCapture.map { Double($0.format.fps) } ?? Double(fps), duration: duration,
            codec: String(decoding: letters, as: UTF8.self), transform: transform, device: device,
            stabilizationEnabled: source == .liveCamera ? false : nil, liveCapture: liveCapture)
    }

    public static func image(for url: URL, at seconds: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.apertureMode = .encodedPixels
        generator.maximumSize = CGSize(width: 1920, height: 1920)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 60_000)).image
    }

    public static func analyze(
        _ url: URL, nominalFPS: Double, regions: FrameRegions,
        settings: DetectionSettings, frameHeight: Int? = nil, progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> Analysis {
        let frames = try RecordingFrames(
            url: url, regions: regions, nominalFPS: nominalFPS, timeScale: settings.timeScale,
            needsBackground: settings.flickerCompensation)
        return try await Analysis.run(frames, settings: settings, frameHeight: frameHeight, progress: progress)
    }
}

extension Replay {
    /// Start at the scrubber position, on the same encoded plane as Analysis.
    @concurrent public static func discoverRegions(_ url: URL, from seconds: Double = 0) async throws -> FrameRegions? {
        try Task.checkCancellation()
        let movie = try await DecodedMovie(url, start: seconds)
        var scan: RegionDiscovery?
        var origin: Double?
        while let buffer = try await movie.next() {
            try Task.checkCancellation()
            let time = buffer.presentationTimeStamp.seconds
            if origin == nil { origin = time }
            let elapsed = time - (origin ?? time)
            if elapsed > RegionDiscovery.duration { break }
            try buffer.withUnsafeSampleBuffer { sample in
                guard let image = sample.imageBuffer,
                    CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess
                else { throw DiagnosticError.unavailable("Cannot read the decoded image.") }
                defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
                let width = CVPixelBufferGetWidthOfPlane(image, 0)
                let height = CVPixelBufferGetHeightOfPlane(image, 0)
                if scan == nil { scan = RegionDiscovery(width: width, height: height) }
                guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return }
                scan?.sample(base, stride: CVPixelBufferGetBytesPerRowOfPlane(image, 0), time: time,
                    width: width, height: height)
            }
        }
        return try scan?.discover()
    }
}
