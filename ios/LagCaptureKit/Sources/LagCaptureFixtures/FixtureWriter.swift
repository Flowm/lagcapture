import AVFoundation
import LagCaptureCore

public enum FixtureWriter {
    enum Failure: Error { case encodingFailed }

    /// Stage the movie beside the destination so a failed encode keeps the previous fixture intact.
    public static func write(
        _ scenario: Scenario, to url: URL, effect: CaptureEffect = .clean,
        preview: ((RegionFrame) -> Void)? = nil
    ) async throws {
        let temporary = url.deletingLastPathComponent().appending(path: "\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: scenario.width,
                AVVideoHeightKey: scenario.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoExpectedSourceFrameRateKey: Double(scenario.fps) / (effect == .slowedExport ? 8 : 1)
                ],
            ])
        input.mediaTimeScale = 60_000
        let attributes = CVPixelBufferCreationAttributes(
            pixelFormatType: .init(rawValue: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            size: .init(width: scenario.width, height: scenario.height))
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        for try await frame in try SyntheticFrames(scenario, effect: effect) {
            preview?(frame)
            var image = try CVMutablePixelBuffer(attributes)
            image.accessUnsafeMutableRawPlaneBytes { planes in
                let luma = planes[0].bytes
                luma.initializeMemory(as: UInt8.self, repeating: 16)
                planes[1].bytes.initializeMemory(as: UInt8.self, repeating: 128)
                let stride = planes[0].properties.bytesPerRow
                func draw(_ bytes: [UInt8], in region: FrameRegion) {
                    for row in 0..<region.height {
                        let start = stride * (region.y + row) + region.x
                        let source = row * region.width
                        luma[start..<(start + region.width)].copyBytes(from: bytes[source..<(source + region.width)])
                    }
                }
                draw(frame.input, in: scenario.regions.input)
                draw(frame.response, in: scenario.regions.response)
            }
            let pts = CMTime(value: Int64((frame.stamp.presentationTime * 60_000).rounded()), timescale: 60_000)
            try await receiver.append(CVReadOnlyPixelBuffer(image), with: pts)
        }
        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.encodingFailed }
        let files = FileManager.default
        if files.fileExists(atPath: url.path) {
            _ = try files.replaceItemAt(url, withItemAt: temporary)
        } else {
            try files.moveItem(at: temporary, to: url)
        }
    }
}
