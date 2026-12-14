import AppKit
import ImageIO
import UniformTypeIdentifiers

// End each crop after a complete section, before the next row or unused space.
let captions: [String: (String, String, CGFloat)] = [
    "1Frame": ("Measure latency", "frame by frame", 1970),
    "2Results": ("See the median", "and jitter", 2370),
    "3Compare": ("Does Game Mode", "make a difference?", 2232),
    "4Regions": ("Mark the key", "and the screen", 2384),
]

let args = CommandLine.arguments
let input = URL(filePath: args[1], directoryHint: .isDirectory)
let output = URL(filePath: args[2], directoryHint: .isDirectory)
let width = Int(args[3])!
let height = Int(args[4])!
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let mint = NSColor(srgbRed: 0.28, green: 0.93, blue: 0.80, alpha: 1)

for name in args.dropFirst(5) {
    let file = name + ".png"
    guard let (title, detail, length) = captions[name],
        let source = CGImageSourceCreateWithURL(input.appending(path: file) as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
        image.width == 1206, image.height == 2622,
        // Remove the simulator's variable clock and network indicators.
        let screen = image.cropping(to: CGRect(x: 0, y: 162, width: 1206, height: length))
    else {
        print("Expected an iPhone 18 Pro portrait capture for \(name)")
        exit(1)
    }
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Lay out both sizes in the same design coordinates. Never stretch the UI.
    let scale = CGFloat(width) / 1206
    ctx.scaleBy(x: scale, y: scale)
    let top = CGFloat(height) / scale
    let navy = CGColor(srgbRed: 0.02, green: 0.105, blue: 0.175, alpha: 1)
    let teal = CGColor(srgbRed: 0.025, green: 0.32, blue: 0.34, alpha: 1)
    let gradient = CGGradient(colorsSpace: space, colors: [navy, teal] as CFArray, locations: nil)!
    ctx.drawLinearGradient(
        gradient, start: CGPoint(x: 430, y: top), end: CGPoint(x: 850, y: 0),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    for (line, color, baseline) in [(title, NSColor.white, 212.0), (detail, mint, 338.0)] {
        let text = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: line,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 110, weight: .bold), .foregroundColor: color,
                    .kern: -2,
                ]))
        let length = CTLineGetTypographicBounds(text, nil, nil, nil)
        precondition(length < 1110, "Caption too wide: \(line)")
        ctx.textPosition = CGPoint(x: (1206 - length) / 2, y: top - baseline)
        CTLineDraw(text, ctx)
    }

    let cardWidth: CGFloat = min(1134, (top - 500) * 1206 / length)
    let cardHeight = cardWidth * length / 1206
    let frame = CGRect(x: (1206 - cardWidth) / 2, y: top - 432 - cardHeight, width: cardWidth, height: cardHeight)
    let path = CGPath(roundedRect: frame, cornerWidth: 68, cornerHeight: 68, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 45, color: CGColor(gray: 0, alpha: 0.45))
    ctx.addPath(path)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(screen, in: frame)
    ctx.restoreGState()

    let destination = CGImageDestinationCreateWithURL(
        output.appending(path: file) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}
