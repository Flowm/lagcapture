import AVFoundation
import CoreImage
import LagCaptureCore

/// Playback uses asset time. The detector and charts use elapsed, scaled time.
public struct ReviewMovie: Sendable {
    public let url: URL
    public let trace: ReviewTrace
    private let info: RecordingInfo
    private let context = CIContext()
    private let images = FrameCache()

    public init(url: URL, run: TestRun) async throws {
        self.url = url
        info = run.recording
        let analysis = run.analysis
        trace = try await TraceCache.load(url: url, analysis: analysis, fps: info.fps)
    }

    public static func discardCache(for url: URL) {
        try? FileManager.default.removeItem(at: TraceCache.location(url))
    }

    /// Include decoder preroll for reordered HEVC frames just before a keyframe.
    /// Seek by observed timestamps so gaps and variable frame rates stay exact.
    public func image(at index: Int) async throws -> CGImage {
        guard trace.points.indices.contains(index) else { throw CorrectionError.invalidFrame }
        if let image = await images.get(index) { return image }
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
        let start = max(0, trace.points[max(0, index - 8)].stamp.presentationTime)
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
            let image = try buffer.withUnsafeSampleBuffer { sample in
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
            await images.put(image, at: index)
            return image
        }
        throw reader.error ?? CorrectionError.invalidFrame
    }
}

extension Replay {
    public static func reprocess(
        _ run: TestRun, settings: DetectionSettings, regions: FrameRegions? = nil, in store: RunStore,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let url = try await store.movie(for: run)
        let analysis = try await analyze(
            url, nominalFPS: run.recording.fps,
            regions: regions ?? run.analysis.regions, settings: settings,
            frameHeight: run.recording.liveCapture == nil ? run.recording.height : nil, progress: progress)
        try Task.checkCancellation()
        try await store.replaceAnalysis(for: run, with: analysis)
    }
}
