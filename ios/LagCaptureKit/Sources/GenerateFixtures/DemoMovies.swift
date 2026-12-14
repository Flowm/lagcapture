import AVFoundation
import LagCaptureCore

/// Rebuild the two bundled examples. Each press starts one second after
/// the last. Delays count frames from the key's halfway point.
enum DemoMovies {
    static func generate(in directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for demo in DemoRecording.allCases {
            let delays =
                switch demo {
                case .standard: [15, 13, 18, 12, 14, 17, 16, 15, 11, 13, 19, 16]
                case .gameMode: [8, 6, 9, 10, 7, 5, 6, 11, 8, 9, 4, 7]
                }
            let movie = directory.appending(path: demo.resource + ".mov")
            try await writeMovie(to: movie, delays: delays)
            print(movie.lastPathComponent)
        }
    }

    private static func writeMovie(to url: URL, delays: [Int]) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
            ])
        input.mediaTimeScale = 240
        let attributes = CVPixelBufferCreationAttributes(
            pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA), size: .init(width: 640, height: 360))
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        // Twelve steps of travel. The screen lights up after the halfway point.
        let frames = try (0...13).map { step in
            var image = try CVMutablePixelBuffer(attributes)
            image.accessUnsafeMutableRawPlaneBytes { planes in
                let context = CGContext(
                    data: planes[0].bytes.baseAddress, width: 640, height: 360, bitsPerComponent: 8,
                    bytesPerRow: planes[0].properties.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                draw(in: context, travel: CGFloat(min(step, 12)) * 4, lit: step == 13)
            }
            return CVReadOnlyPixelBuffer(image)
        }
        for (index, delay) in delays.enumerated() {
            for frame in 0..<240 {
                let t = frame - 120
                let step = t >= 6 + delay && t < 96 ? 13 : max(0, min(12, t, 108 - t))
                try await receiver.append(frames[step], with: CMTime(value: Int64(index * 240 + frame), timescale: 240))
            }
        }
        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    private static func draw(in canvas: CGContext, travel: CGFloat, lit: Bool) {
        canvas.translateBy(x: 0, y: 360)
        canvas.scaleBy(x: 1, y: -1)
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat, _ rgb: Int) {
            canvas.setFillColor(
                red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
            canvas.addPath(
                CGPath(
                    roundedRect: CGRect(x: x, y: y, width: w, height: h),
                    cornerWidth: radius, cornerHeight: radius, transform: nil))
            canvas.fillPath()
        }
        rect(0, 0, 640, 360, 0, 0x182940)
        for x in stride(from: 0, to: 640, by: 20) {
            for y in stride(from: 0, to: 360, by: 20) { rect(CGFloat(x), CGFloat(y), 2, 2, 1, 0x395069) }
        }
        rect(0, 286, 640, 74, 0, 0x101D30)
        // A switch in profile, with a bright moving cap.
        rect(16, 248, 304, 48, 14, 0x405775)
        rect(16, 241, 304, 30, 12, 0x6B81A1)
        for x in [-45.0, 263.0] {
            rect(x, 183, 118, 63, 12, 0x354866)
            rect(x, 180, 118, 28, 10, 0x8FA6BB)
        }
        // Fixed mid-travel mark on the switch housing. The top of the
        // key uncovers it halfway through a press.
        rect(92, 116, 152, 120, 10, 0x485F79)
        rect(96, 144, 144, 8, 4, 0x091323)
        rect(116, 196, 104, 51, 6, 0x8298B6)
        rect(145, 172 + travel, 46, 58 - travel, 3, 0xF59350)
        rect(104, 128 + travel, 128, 62, 12, 0x169C96)
        rect(104, 124 + travel, 128, 45, 12, 0x37C8AF)
        // Vertical grooves give even a narrow strip of the key contrast at rest.
        for x in stride(from: 117, through: 213, by: 16) {
            rect(CGFloat(x), 124 + travel, 6, 45, 3, 0x78E7C8)
        }
        // A monitor with a fixed target and a bright full-screen flash.
        rect(456, 215, 58, 76, 8, 0x526581)
        rect(395, 282, 180, 14, 7, 0x8199B6)
        rect(346, 68, 278, 196, 17, 0x67829E)
        rect(349, 71, 272, 190, 15, 0x0B1522)
        rect(359, 80, 252, 166, 9, lit ? 0xFFF9E6 : 0x192940)
        rect(429, 122, 112, 112, 56, lit ? 0xFFDC94 : 0x3D6082)
        rect(445, 138, 80, 80, 40, lit ? 0xFFFFFF : 0x244263)
        rect(461, 154, 48, 48, 24, lit ? 0xFFE2A0 : 0xEF9652)
    }
}
