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
