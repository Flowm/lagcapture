import LagCaptureCore
import SwiftUI

struct NoiseGuidance: View {
    let check: SetupCheck
    let inputThreshold, responseThreshold: Float

    var body: some View {
        advice("Input", noise: check.input.noise, threshold: inputThreshold)
        advice("Response", noise: check.response.noise, threshold: responseThreshold)
    }

    @ViewBuilder private func advice(_ name: String, noise: Double, threshold: Float) -> some View {
        if noise >= Double(threshold) * 0.75 {
            let value = noise.formatted(.number.precision(.fractionLength(1)))
            Text("\(name) noise \(value) is close to or above the threshold of \(Double(threshold).formatted()). Add light or lower sensitivity.")
                .font(.subheadline).foregroundStyle(.orange)
        }
    }
}
