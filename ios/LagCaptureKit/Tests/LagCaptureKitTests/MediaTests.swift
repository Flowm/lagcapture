import AVFoundation
import Testing

@testable import LagCaptureMedia

@Test func readBackHEVCTimestamps() async throws {
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 256, AVVideoHeightKey: 256,
        ])
    input.mediaTimeScale = 60_000
    let attributes = CVPixelBufferCreationAttributes(
        pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
        size: .init(width: 256, height: 256)
    )
    let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
    try writer.start()
    writer.startSession(atSourceTime: .zero)
    let pixelBuffer = CVReadOnlyPixelBuffer(try CVMutablePixelBuffer(attributes))
    for index: Int64 in [0, 1, 2, 4, 5, 6] {
        try await receiver.append(pixelBuffer, with: CMTime(value: index, timescale: 240))
    }
    receiver.finish()
    await writer.finishWriting()
    try #require(writer.status == .completed)
    let result = try await RecordingInspector.inspect(url, expectedFPS: 240)
    #expect(result.frameCount == 6)
    #expect(result.gapCount == 1)
    #expect(abs(result.medianInterval - 1.0 / 240) < 0.00001)
    #expect(abs(result.longestInterval - 2.0 / 240) < 0.00001)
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
