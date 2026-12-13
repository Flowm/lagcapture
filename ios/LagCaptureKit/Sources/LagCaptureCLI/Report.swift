import Foundation
import LagCaptureCore

struct Report: Encodable {
    let analysis: Analysis
    let summary: AnalysisSummary
    let nominalFPS: Double
    let timeScale: Double

    private func ms(_ seconds: Double) -> String { String(format: "%.3f", seconds * 1000) }
    private func range(_ values: ClosedRange<Double>) -> String {
        "[\(ms(values.lowerBound)), \(ms(values.upperBound))]"
    }

    func display() {
        print(
            "Analysis v\(analysis.algorithmVersion) · \(analysis.frameCount) frames · \(nominalFPS) fps · Time Scale \(timeScale) · \(analysis.gapCount) gaps"
        )
        print("Latency estimated from actuation at \(analysis.settings.actuationPoint * 100)% · all times in ms")
        for (index, press) in analysis.presses.enumerated() {
            var fields = [
                "Press \(index + 1)", "Rest \(ms(press.rest))", "Travel \(range(press.travel))",
                "Hold \(ms(press.hold))",
            ]
            if let event = press.input { fields.append("Input \(ms(event.time))") }
            if let event = press.response { fields.append("Response \(ms(event.time))") }
            switch press.outcome {
            case .measurement(let measurement):
                fields.append("Latency \(ms(measurement.latency))")
                fields.append("Uncertainty \(range(measurement.uncertainty))")
                fields.append("Travel Range \(range(measurement.travelRange))")
                if measurement.flagged { fields.append("flagged") }
                if press.excluded { fields.append("excluded") }
            case .earlyResponse: fields.append("Early Response")
            case .missedResponse: fields.append("Missed Response")
            case .rejected(let reason): fields.append("Rejected Press (\(reason.rawValue))")
            }
            print(fields.joined(separator: " · "))
        }
        print(
            "Measurements \(summary.measurements) · Rejected \(summary.rejected) · Early \(summary.early) · Missed \(summary.missed) · Flagged \(summary.flagged) · Excluded \(summary.excluded)"
        )
        if let stats = summary.statistics {
            var line =
                "n=\(stats.count) · Min \(ms(stats.minimum)) · Max \(ms(stats.maximum)) · Mean \(ms(stats.mean)) · Median \(ms(stats.median)) · P95 \(ms(stats.p95))"
            if let jitter = stats.jitter { line += " · Jitter \(ms(jitter))" }
            print(line)
        }
        if let stats = summary.unflagged {
            print("Unflagged n=\(stats.count) · Median \(ms(stats.median)) · P95 \(ms(stats.p95))")
        }
        if summary.responseWarning {
            print("Warning: Early and Missed Responses exceed 5% of Presses. Statistics may be biased.")
        }
        if analysis.unstableResponse { print("Warning: the Response Region changed during Rest.") }
        if nominalFPS < 60 { print("Warning: this Recording is below 60 fps.") }
    }
}
