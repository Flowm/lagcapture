import Foundation

public enum RunExport {
    public static let header =
        "run_id,run_title,expected_latency_ms,press_index,input_kind,outcome,reason,input_event_s,response_event_s,latency_ms,lower_ms,upper_ms,travel_range_lower_ms,travel_range_upper_ms,flagged,excluded,travel_ms,hold_ms"

    public static func csv(_ runs: [TestRun]) -> String {
        var lines = [header]
        for run in runs {
            for (index, press) in run.analysis.presses.enumerated() {
                let outcome: String
                var reason = ""
                var measurement: Measurement?
                switch press.outcome {
                case .measurement(let value):
                    outcome = "measurement"
                    measurement = value
                case .earlyResponse: outcome = "early_response"
                case .missedResponse: outcome = "missed_response"
                case .rejected(let why):
                    outcome = "rejected"
                    reason = why.rawValue
                }
                let row = [
                    run.id, run.details.title, ms(run.details.expectedLatency), String(index + 1),
                    run.inputKind.rawValue, outcome, reason, seconds(press.input), seconds(press.response),
                    ms(measurement?.latency), ms(measurement?.uncertainty.lowerBound),
                    ms(measurement?.uncertainty.upperBound),
                    press.manualInput == true ? "" : ms(measurement?.travelRange.lowerBound),
                    press.manualInput == true ? "" : ms(measurement?.travelRange.upperBound),
                    measurement.map { String($0.flagged) } ?? "", measurement == nil ? "" : String(press.excluded),
                    press.manualInput == true ? "" : ms(press.travel.upperBound - press.travel.lowerBound),
                    press.manualInput == true ? "" : ms(press.hold),
                ]
                lines.append(row.map(escape).joined(separator: ","))
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private static func escape(_ field: String) -> String {
        guard field.rangeOfCharacter(from: CharacterSet(charactersIn: ",\"\r\n")) != nil else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func ms(_ seconds: Double?) -> String {
        seconds.map { String(format: "%.6f", $0 * 1000) } ?? ""
    }

    private static func seconds(_ event: Event?) -> String {
        event.map { String(format: "%.9f", $0.time) } ?? ""
    }
}

public struct RunComparison: Sendable {
    public let run: TestRun
    public let sorted: [Double]
    public let stats: Statistics?
    public let medianDifference: Double?

    public static func ordered(_ runs: [TestRun]) -> [Self] {
        let baseline = runs.first?.analysis.summary.statistics?.median
        return runs.map { run in
            let sorted = run.analysis.presses.compactMap { press -> Double? in
                guard case .measurement(let m) = press.outcome, !press.excluded else { return nil }
                return m.latency
            }.sorted()
            let stats = Statistics(sorted)
            let delta = baseline.flatMap { first in stats.map { $0.median - first } }
            return Self(run: run, sorted: sorted, stats: stats, medianDifference: delta)
        }
    }

    public func quantile(_ fraction: Double) -> Double? {
        guard !sorted.isEmpty, (0...1).contains(fraction) else { return nil }
        let position = Double(sorted.count - 1) * fraction
        let i = Int(position)
        return sorted[i] + (sorted[min(i + 1, sorted.count - 1)] - sorted[i]) * (position - Double(i))
    }
}
