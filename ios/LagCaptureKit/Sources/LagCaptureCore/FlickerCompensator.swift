import Accelerate

/// Estimate a common brightness shift without averaging across time. A local
/// screen flash should remain visible on the very first frame it appears.
struct FlickerCompensator {
    private var reference: [UInt8] = []
    private var inputMean: Float = 0
    private var responseMean: Float = 0

    mutating func adjusted(input: [UInt8], response: [UInt8], background: [UInt8]) -> ([UInt8], [UInt8]) {
        guard background.count >= 16 else { return (input, response) }
        guard reference.count == background.count else {
            reference = background
            inputMean = vDSP.mean(vDSP.integerToFloatingPoint(input, floatingPointType: Float.self))
            responseMean = vDSP.mean(vDSP.integerToFloatingPoint(response, floatingPointType: Float.self))
            return (input, response)
        }
        let shifts = zip(background, reference).map { Int($0) - Int($1) }.sorted()
        let shift = shifts[shifts.count / 2]
        guard (2...32).contains(abs(shift)),
            shifts.count(where: { abs($0 - shift) <= 4 }) * 5 >= shifts.count * 3
        else { return (input, response) }

        func correct(_ pixels: [UInt8], baseline: Float) -> [UInt8] {
            let values = vDSP.integerToFloatingPoint(pixels, floatingPointType: Float.self)
            let change = vDSP.mean(values) - baseline
            // A self-lit region may be unaffected by the ambient light.
            let offset = min(max(change.rounded(), Float(min(0, shift))), Float(max(0, shift)))
            guard offset != 0 else { return pixels }
            return vDSP.floatingPointToInteger(
                vDSP.clip(vDSP.add(-offset, values), to: 0...255), integerType: UInt8.self, rounding: .towardZero)
        }
        return (correct(input, baseline: inputMean), correct(response, baseline: responseMean))
    }
}
