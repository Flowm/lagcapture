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

    /// Place the boxes in display space before mapping back to encoded pixels.
    public static func importRegions(size: CGSize, orientation: CGAffineTransform) -> FrameRegions {
        let viewport = CGRect(origin: .zero, size: size).applying(orientation).size
        let map = VideoGeometry(size: size, orientation: orientation, viewport: viewport)
        let width = viewport.width * 3 / 8
        let height = viewport.height / 6
        func box(at fraction: CGFloat) -> FrameRegion {
            map.encoded(
                CGRect(
                    x: (viewport.width - width) / 2, y: viewport.height * fraction - height / 2,
                    width: width, height: height))
        }
        return FrameRegions(input: box(at: 0.75), response: box(at: 0.25))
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

/// Rear camera buffers remain in sensor coordinates. Only the preview and
/// movie track rotate, so the sampled regions never need to be resampled.
public enum CameraRotation: Int, Sendable {
    case landscapeRight = 0
    case portrait = 90
    case landscapeLeft = 180
    case upsideDown = 270

    /// Place untouched boxes between the camera bar and recording controls.
    /// Keep landscape boxes close enough to limit rolling shutter skew.
    public func liveRegions(for format: CaptureFormat) -> FrameRegions {
        let size = CGSize(width: format.width, height: format.height)
        let orientation = transform(for: format)
        let viewport = CGRect(origin: .zero, size: size).applying(orientation).size
        let map = VideoGeometry(size: size, orientation: orientation, viewport: viewport)
        let wide = viewport.width > viewport.height
        let width = viewport.width * (wide ? 0.20 : 0.27)
        let height = viewport.height * (wide ? 0.10 : 0.115)
        func box(_ center: CGFloat) -> FrameRegion {
            map.encoded(
                CGRect(
                    x: (viewport.width - width) / 2, y: viewport.height * center - height / 2,
                    width: width, height: height))
        }
        return FrameRegions(input: box(wide ? 0.54 : 0.56), response: box(wide ? 0.34 : 0.30))
    }

    public func transform(for format: CaptureFormat) -> CGAffineTransform {
        let w = CGFloat(format.width)
        let h = CGFloat(format.height)
        switch self {
        case .landscapeRight: return .identity
        case .portrait: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        case .landscapeLeft: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case .upsideDown: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        }
    }
}
