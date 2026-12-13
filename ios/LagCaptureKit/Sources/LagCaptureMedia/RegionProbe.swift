/// Mean absolute pixel change from the first frame of a fixed 128 × 128 region.
/// The reference owns its pixels so camera buffers never survive the callback.
struct RegionProbe {
    private var reference: [UInt8] = []

    mutating func change(at origin: UnsafeRawPointer, stride: Int) -> Double {
        let size = 128
        let first = reference.isEmpty
        if first { reference.reserveCapacity(size * size) }
        var sum = 0
        for y in 0..<size {
            let row = origin.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            if first {
                reference.append(contentsOf: UnsafeBufferPointer(start: row, count: size))
            } else {
                for x in 0..<size {
                    sum += abs(Int(row[x]) - Int(reference[y * size + x]))
                }
            }
        }
        return Double(sum) / Double(size * size)
    }
}
