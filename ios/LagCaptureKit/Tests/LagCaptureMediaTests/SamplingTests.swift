import Foundation
import LagCaptureCore
import Testing

@testable import LagCaptureMedia

@Test func flickerReferenceSkipsRegionsAndPadding() {
    let regions = FrameRegions(
        input: .init(x: 0, y: 0, width: 4, height: 12),
        response: .init(x: 12, y: 0, width: 4, height: 12))
    var bytes = [UInt8](repeating: 255, count: 24 * 12)
    for y in 0..<12 {
        for x in 4..<12 { bytes[y * 24 + x] = 100 }
    }
    let background = bytes.withUnsafeBytes {
        regions.backgroundSamples(base: $0.baseAddress!, stride: 24, width: 16, height: 12)
    }
    #expect(background == [UInt8](repeating: 100, count: 96))
}

@Test func rearCameraOrientationKeepsEncodedRegionsAligned() {
    let format = CaptureFormat.diagnostic
    let shape = CGRect(x: 0, y: 0, width: format.width, height: format.height)
    let region = FrameRegion(x: 40, y: 15, width: 210, height: 60)
    for rotation in [CameraRotation.portrait, .landscapeLeft, .landscapeRight, .upsideDown] {
        let transform = rotation.transform(for: format)
        let bounds = shape.applying(transform)
        #expect(bounds.origin == .zero)
        #expect((bounds.height > bounds.width) == (rotation == .portrait || rotation == .upsideDown))
        let map = VideoGeometry(size: shape.size, orientation: transform, viewport: CGSize(width: 380, height: 510))
        #expect(map.encoded(map.display(region)) == region)
        if rotation == .portrait {
            #expect(CGPoint(x: 0, y: 0).applying(transform) == CGPoint(x: 1080, y: 0))
            #expect(CGPoint(x: 1920, y: 1080).applying(transform) == CGPoint(x: 0, y: 1920))
        }
    }
}
