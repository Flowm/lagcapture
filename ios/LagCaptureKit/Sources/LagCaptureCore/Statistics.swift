import Foundation

public struct Statistics: Encodable, Equatable, Sendable {
    public let count: Int
    public let minimum, maximum, mean, median, p95: Double
    public let jitter: Double?

    static func quantile(_ probability: Double, sorted: [Double]) -> Double {
        let position = probability * Double(sorted.count - 1)
        let lower = Int(position)
        let upper = min(lower + 1, sorted.count - 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    init?(_ latencies: [Double]) {
        guard !latencies.isEmpty else { return nil }
        let sorted = latencies.sorted()
        let n = sorted.count
        let average = sorted.reduce(0, +) / Double(n)
        count = n
        minimum = sorted[0]
        maximum = sorted[n - 1]
        mean = average
        median = Self.quantile(0.5, sorted: sorted)
        p95 = Self.quantile(0.95, sorted: sorted)
        let squares = sorted.reduce(0.0) { $0 + ($1 - average) * ($1 - average) }
        jitter = n > 1 ? sqrt(squares / Double(n - 1)) : nil
    }
}

public struct AnalysisSummary: Encodable, Equatable, Sendable {
    public private(set) var measurements = 0
    public private(set) var early = 0
    public private(set) var missed = 0
    public private(set) var rejected = 0
    public private(set) var flagged = 0
    public private(set) var excluded = 0
    public let statistics: Statistics?
    public let unflagged: Statistics?
    public let responseWarning: Bool

    init(_ presses: [Press]) {
        var included: [Double] = []
        var clean: [Double] = []
        for press in presses {
            switch press.outcome {
            case .measurement(let measurement):
                measurements += 1
                if measurement.flagged { flagged += 1 }
                if press.excluded {
                    excluded += 1
                    continue
                }
                included.append(measurement.latency)
                if !measurement.flagged { clean.append(measurement.latency) }
            case .earlyResponse: early += 1
            case .missedResponse: missed += 1
            case .rejected: rejected += 1
            }
        }
        statistics = Statistics(included)
        unflagged = Statistics(clean)
        responseWarning = (early + missed) * 20 > presses.count
    }
}
