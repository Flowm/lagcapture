import AVFoundation
import CoreImage
import LagCaptureCore

/// Playback uses asset time. The detector and charts use elapsed, scaled time.
public struct ReviewMovie: Sendable {
    public let url: URL
    public let trace: ReviewTrace
    private let info: RecordingInfo
    private let context = CIContext()

    public init(url: URL, run: TestRun) async throws {
        self.url = url
        info = run.recording
        let analysis = run.analysis
        let frames = try RecordingFrames(
            url: url, regions: analysis.regions,
            nominalFPS: info.fps, timeScale: analysis.settings.timeScale,
            needsBackground: analysis.settings.flickerCompensation)
        trace = try await ReviewTrace.read(frames, settings: analysis.settings)
        guard trace.points.count == analysis.frameCount else {
            throw DiagnosticError.unavailable("The movie no longer matches this Analysis.")
        }
    }

    /// Start just before the requested PTS to avoid rounding to the following frame.
    /// Do not substitute a neighboring sample across a timestamp gap.
    public func image(at index: Int) async throws -> CGImage {
        guard trace.points.indices.contains(index) else { throw CorrectionError.invalidFrame }
        let target = trace.points[index].stamp.presentationTime
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw DiagnosticError.unavailable("Missing video track.")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
        guard reader.canAdd(output) else { throw DiagnosticError.unavailable("Cannot decode this movie.") }
        let start = max(0, target - 1 / info.fps)
        reader.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 1_000_000_000), duration: .positiveInfinity)
        let provider = reader.outputProvider(for: output)
        try reader.start()
        defer { reader.cancelReading() }
        while let buffer = try await provider.next() {
            try Task.checkCancellation()
            guard buffer.sampleCount > 0 else { continue }
            let delta = buffer.presentationTimeStamp.seconds - target
            if delta < -1e-6 { continue }
            guard abs(delta) <= 1e-6 else { break }
            return try buffer.withUnsafeSampleBuffer { sample in
                guard let pixels = sample.imageBuffer else { throw CorrectionError.invalidFrame }
                // Core Image uses bottom-left coordinates. Reflect both sides of
                // the track transform, then render the resulting image extent.
                let flip = CGAffineTransform(scaleX: 1, y: -1)
                let image = CIImage(cvPixelBuffer: pixels)
                    .transformed(by: flip.concatenating(info.transform).concatenating(flip))
                guard let rendered = context.createCGImage(image, from: image.extent) else {
                    throw DiagnosticError.unavailable("Cannot display this frame.")
                }
                return rendered
            }
        }
        throw reader.error ?? CorrectionError.invalidFrame
    }
}

extension Replay {
    public static func reprocess(
        _ run: TestRun, settings: DetectionSettings, regions: FrameRegions? = nil, in store: RunStore
    ) async throws {
        let url = try await store.movie(for: run)
        let analysis = try await analyze(
            url, nominalFPS: run.recording.fps,
            regions: regions ?? run.analysis.regions, settings: settings)
        try Task.checkCancellation()
        try await store.replaceAnalysis(for: run, with: analysis)
    }
}
