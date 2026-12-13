import LagCaptureCore

extension FrameRegion {
    /// Sample corresponding pixels on a regular grid, bounded even for full-frame regions.
    /// Call only while the plane is locked, after checking the rectangle fits.
    func samples(base: UnsafeRawPointer, stride: Int) -> [UInt8] {
        let dx = (width + 79) / 80
        let dy = (height + 79) / 80
        let columns = (width + dx - 1) / dx
        let rows = (height + dy - 1) / dy
        let origin = base.assumingMemoryBound(to: UInt8.self) + y * stride + x
        return [UInt8](unsafeUninitializedCapacity: columns * rows) { buffer, count in
            for line in 0..<rows {
                let row = origin + line * dy * stride
                for column in 0..<columns {
                    buffer[line * columns + column] = row[column * dx]
                }
            }
            count = rows * columns
        }
    }
}

extension FrameRegions {
    /// Uniform, bounded samples of the same background points in each frame.
    func backgroundSamples(base: UnsafeRawPointer, stride: Int, width: Int, height: Int) -> [UInt8] {
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var samples = [UInt8]()
        samples.reserveCapacity(192)
        for row in 0..<min(12, height) {
            let y = (2 * row + 1) * height / (2 * min(12, height))
            for column in 0..<min(16, width) {
                let x = (2 * column + 1) * width / (2 * min(16, width))
                func inside(_ r: FrameRegion) -> Bool {
                    x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height
                }
                if !inside(input) && !inside(response) { samples.append(bytes[y * stride + x]) }
            }
        }
        return samples
    }
}
