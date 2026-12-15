import AVFoundation
import LagCaptureCore
import Testing

@testable import LagCaptureMedia

@Test func cameraOutputPrefersNativeEightBitYUVAndFallsBackOnlyToSupportedLuma() {
    let video = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    let full = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    let other = kCVPixelFormatType_32BGRA
    #expect(CaptureFormat.outputPixelFormat(native: full, available: [video, full]) == full)
    #expect(CaptureFormat.outputPixelFormat(native: video, available: [full]) == full)
    #expect(CaptureFormat.outputPixelFormat(native: other, available: [other, video]) == video)
    #expect(CaptureFormat.outputPixelFormat(native: other, available: [other]) == nil)
}

@Test(arguments: [CaptureFormat(width: 1280, height: 720, fps: 240), .diagnostic])
func readBackHEVCTimestamps(format: CaptureFormat) async throws {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: format.liveVideoSettings)
    input.mediaTimeScale = 60_000
    let attributes = CVPixelBufferCreationAttributes(
        pixelFormatType: .init(rawValue: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
        size: .init(width: format.width, height: format.height)
    )
    let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
    try writer.start()
    let start = CMTime(value: 12345, timescale: 240)
    writer.startSession(atSourceTime: start)
    let pixelBuffer = CVReadOnlyPixelBuffer(try CVMutablePixelBuffer(attributes))
    for index: Int64 in [0, 1, 2, 4, 5, 6] {
        try await receiver.append(pixelBuffer, with: start + CMTime(value: index, timescale: 240))
    }
    receiver.finish()
    await writer.finishWriting()
    try #require(writer.status == .completed)
    let info = try await Replay.info(for: url, source: .liveCamera)
    #expect(info.width == format.width && info.height == format.height)
    let result = try await RecordingInspector.inspect(url, expectedFPS: 240)
    #expect(result.frameCount == 6)
    #expect(result.gapCount == 1)
    #expect(abs(result.medianInterval - 1.0 / 240) < 0.00001)
    #expect(abs(result.longestInterval - 2.0 / 240) < 0.00001)
}

@Test func writerRejectionsCountAsReceivedAndSkipOnlyActivePreview() {
    var metrics = CaptureMetrics()
    metrics.received(elapsed: 0, appended: true, previewActive: true)
    metrics.received(elapsed: 1.0 / 240, appended: false, previewActive: true)
    metrics.received(elapsed: 2.0 / 240, appended: false, previewActive: true)
    #expect(metrics.frames == 3 && metrics.cameraDrops == 0)
    #expect(metrics.writerStalls == 2 && metrics.previewDrops == 2)
    #expect(metrics.elapsed == 2.0 / 240)
    metrics.received(elapsed: 3.0 / 240, appended: true, previewActive: true)
    #expect(metrics.frames == 4 && metrics.writerStalls == 2 && metrics.previewDrops == 2)

    var diagnostic = CaptureMetrics()
    diagnostic.received(elapsed: 0, appended: false, previewActive: false)
    #expect(diagnostic.writerStalls == 1 && diagnostic.previewDrops == 0)
}

@Test func regionChangeIgnoresRowPaddingAndPreservesReference() {
    var probe = RegionProbe()
    var bytes = [UInt8](repeating: 100, count: 160 * 128)
    func change() -> Double {
        bytes.withUnsafeBytes { probe.change(at: $0.baseAddress!, stride: 160) }
    }
    #expect(change() == 0)
    for row in 0..<128 {
        for column in 0..<160 {
            bytes[row * 160 + column] = column >= 128 ? 0 : (column < 64 ? 120 : 80)
        }
    }
    #expect(change() == 20)
    #expect(change() == 20)
}
