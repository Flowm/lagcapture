import AVFoundation
import LagCaptureCore

/// Pull one decoded frame at a time in presentation order. Each pass opens its own reader.
public struct RecordingFrames: FrameSource {
    public let regions: FrameRegions
    public var framePeriod: Double { clock.framePeriod }
    private let url: URL
    private let clock: FrameClock
    private let needsBackground: Bool

    public init(
        url: URL, regions: FrameRegions, nominalFPS: Double, timeScale: Double = 1, needsBackground: Bool = false
    ) throws {
        self.url = url
        self.needsBackground = needsBackground
        self.regions = regions
        clock = try FrameClock(nominalFPS: nominalFPS, timeScale: timeScale)
    }

    public func makeAsyncIterator() -> Iterator {
        Iterator(source: self, clock: clock)
    }

    public struct Iterator: AsyncIteratorProtocol {
        fileprivate let source: RecordingFrames
        fileprivate var clock: FrameClock
        fileprivate var movie: DecodedMovie?

        public mutating func next() async throws -> RegionFrame? {
            try Task.checkCancellation()
            if movie == nil { movie = try await DecodedMovie(source.url) }
            guard let buffer = try await movie?.next() else { return nil }
            let stamp = try clock.next(presentationTime: buffer.presentationTimeStamp.seconds)
            let regions = source.regions
            return try buffer.withDecodedLuma { base, stride, width, height in
                guard regions.input.fits(width: width, height: height),
                    regions.response.fits(width: width, height: height)
                else { throw DiagnosticError.unavailable("Both regions must fit in the video frame.") }
                func pixels(_ region: FrameRegion) -> [UInt8] {
                    var bytes: [UInt8] = []
                    bytes.reserveCapacity(region.width * region.height)
                    for y in region.y..<(region.y + region.height) {
                        let row = base.advanced(by: y * stride + region.x).assumingMemoryBound(to: UInt8.self)
                        bytes.append(contentsOf: UnsafeBufferPointer(start: row, count: region.width))
                    }
                    return bytes
                }
                return RegionFrame(
                    stamp: stamp, input: pixels(regions.input), response: pixels(regions.response),
                    background: source.needsBackground
                        ? regions.backgroundSamples(
                            base: base, stride: stride, width: width, height: height) : [])
            }
        }
    }
}

extension CMReadySampleBuffer where Content == CMSampleBuffer.DynamicContent {
    /// The plane is valid only for the duration of the synchronous read.
    func withDecodedLuma<Result: Sendable>(_ read: (UnsafeRawPointer, Int, Int, Int) throws -> Result) throws -> Result {
        try withUnsafeSampleBuffer { sample in
            guard let image = sample.imageBuffer, CVPixelBufferGetPlaneCount(image) > 0,
                CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess
            else { throw DiagnosticError.unavailable("Cannot read the decoded image.") }
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            let width = CVPixelBufferGetWidthOfPlane(image, 0)
            let height = CVPixelBufferGetHeightOfPlane(image, 0)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
            guard width > 0, height > 0, stride >= width,
                let base = CVPixelBufferGetBaseAddressOfPlane(image, 0)
            else { throw DiagnosticError.unavailable("Invalid decoded brightness plane.") }
            return try read(base, stride, width, height)
        }
    }
}

/// One reader per pass, consumed by a single task in presentation order.
final class DecodedMovie {
    private let reader: AVAssetReader
    private let provider: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>

    init(_ url: URL, start: Double = 0) async throws {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw DiagnosticError.unavailable("This file has no video track.")
        }
        let reader = try AVAssetReader(asset: asset)
        if start > 0 {
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 60_000),
                duration: .positiveInfinity)
        }
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ])
        guard reader.canAdd(output) else { throw DiagnosticError.unavailable("Cannot decode the video.") }
        provider = reader.outputProvider(for: output)
        try reader.start()
        self.reader = reader
    }

    func next() async throws -> CMReadySampleBuffer<CMSampleBuffer.DynamicContent>? {
        while let buffer = try await provider.next() {
            if buffer.sampleCount > 0 { return buffer }
        }
        guard reader.status == .completed else {
            throw reader.error ?? DiagnosticError.unavailable("Decoding stopped early.")
        }
        return nil
    }
}
