import CoreGraphics
import LagCaptureCore

/// Display the whole encoded plane with the track transform. Only the viewport
/// clips the zoomed image. Stored regions always refer to the unrotated plane.
public struct VideoGeometry: Sendable {
    private let size: CGSize
    private let transform: CGAffineTransform
    public let image: CGRect

    public init(
        size: CGSize, orientation: CGAffineTransform, viewport: CGSize,
        zoom: CGFloat = 1, pan: CGSize = .zero, fill: Bool = false
    ) {
        self.size = size
        let projected = CGRect(origin: .zero, size: size).applying(orientation)
        let x = max(1, viewport.width) / projected.width
        let y = max(1, viewport.height) / projected.height
        let scale = (fill ? max(x, y) : min(x, y)) * zoom
        let width = projected.width * scale
        let height = projected.height * scale
        let dx = max(0, (width - viewport.width) / 2)
        let dy = max(0, (height - viewport.height) / 2)
        image = CGRect(
            x: (viewport.width - width) / 2 + min(dx, max(-dx, pan.width)),
            y: (viewport.height - height) / 2 + min(dy, max(-dy, pan.height)),
            width: width, height: height)
        transform = orientation.concatenating(.init(scaleX: scale, y: scale))
            .concatenating(
                .init(translationX: image.minX - projected.minX * scale, y: image.minY - projected.minY * scale))
    }

    public func display(_ region: FrameRegion) -> CGRect {
        CGRect(x: region.x, y: region.y, width: region.width, height: region.height).applying(transform)
    }

    public func encoded(_ rect: CGRect) -> FrameRegion {
        let pixels = rect.applying(transform.inverted())
        let w = min(Int(size.width), max(1, Int(pixels.width.rounded())))
        let h = min(Int(size.height), max(1, Int(pixels.height.rounded())))
        return FrameRegion(
            x: min(Int(size.width) - w, max(0, Int(pixels.minX.rounded()))),
            y: min(Int(size.height) - h, max(0, Int(pixels.minY.rounded()))), width: w, height: h)
    }
}
