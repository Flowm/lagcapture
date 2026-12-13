import Charts
import LagCaptureCore
import SwiftUI

struct SignalCharts: View {
    let run: TestRun
    let trace: ReviewTrace
    let frame: Int

    var body: some View {
        let start = max(0, frame - 45)
        let end = min(trace.points.count, frame + 46)
        let points = trace.points[start..<end]
        let settings = run.analysis.settings
        VStack(spacing: 10) {
            signal("Input change", points, \.input, .mint, Double(settings.inputThreshold))
            signal("Progress", points, \.progress, .lagoon, settings.actuationPoint)
            signal("Response change", points, \.response, .orange, Double(settings.responseThreshold))
            Text("Dashed lines show Sensitivity thresholds and Actuation Point. Colored markers show events.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func signal(
        _ label: String, _ points: ArraySlice<SignalPoint>, _ key: KeyPath<SignalPoint, Double>,
        _ color: Color, _ threshold: Double
    ) -> some View {
        let times = points.first!.stamp.measurementTime...points.last!.stamp.measurementTime
        let events = (run.analysis.presses.compactMap(\.input) + run.responses).filter { times.contains($0.time) }
        return VStack(spacing: 3) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                Text(trace.points[frame][keyPath: key].formatted(.number.precision(.fractionLength(2))))
                Text(" / \(threshold.formatted(.number.precision(.fractionLength(2))))").foregroundStyle(.secondary)
            }.font(.caption.monospacedDigit())
            Chart {
                ForEach(points, id: \.stamp.number) { p in
                    LineMark(x: .value("Time", p.stamp.measurementTime), y: .value(label, p[keyPath: key]))
                        .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                RuleMark(y: .value("Threshold", threshold)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.secondary)
                ForEach(events.indices, id: \.self) { i in
                    RuleMark(x: .value("Event", events[i].time))
                        .foregroundStyle(run.responses.contains(events[i]) ? Color.orange : .mint)
                }
                RuleMark(x: .value("Frame", trace.points[frame].stamp.measurementTime))
                    .foregroundStyle(.primary).lineStyle(StrokeStyle(lineWidth: 1))
            }.chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 40)
        }
    }
}

private struct LatencyPoint: Identifiable {
    let id: Int
    let time: Double
    let measurement: LagCaptureCore.Measurement
    let excluded: Bool
    let manual: Bool
}

struct ReviewCharts: View {
    let analysis: Analysis

    private var points: [LatencyPoint] {
        analysis.presses.enumerated().compactMap { index, press in
            guard case .measurement(let m) = press.outcome, let input = press.input else { return nil }
            return LatencyPoint(
                id: index, time: input.time, measurement: m, excluded: press.excluded,
                manual: press.manualInput == true)
        }
    }

    var body: some View {
        let data = points
        if !data.isEmpty {
            Section("Latency over time") {
                Chart(data) { point in
                    let m = point.measurement
                    if !point.manual {
                        RuleMark(
                            x: .value("Time", point.time),
                            yStart: .value("Travel low", m.travelRange.lowerBound * 1000),
                            yEnd: .value("Travel high", m.travelRange.upperBound * 1000)
                        )
                        .foregroundStyle(.secondary.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 7))
                    }
                    RuleMark(
                        x: .value("Time", point.time), yStart: .value("Low", m.uncertainty.lowerBound * 1000),
                        yEnd: .value("High", m.uncertainty.upperBound * 1000)
                    )
                    .foregroundStyle(Color.lagoon).lineStyle(StrokeStyle(lineWidth: 2))
                    PointMark(x: .value("Time", point.time), y: .value("Latency", m.latency * 1000))
                        .symbol {
                            Image(
                                systemName: point.excluded
                                    ? "xmark.circle.fill" : m.flagged ? "exclamationmark.triangle.fill" : "circle.fill"
                            )
                            .font(.caption).foregroundStyle(
                                point.excluded ? Color.secondary : m.flagged ? .orange : .lagoon)
                        }
                }
                .chartXAxisLabel("Recording time (s)").chartYAxisLabel("Latency (ms)").frame(height: 210)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Wide gray bars show Travel Range. Thin teal bars show sampling uncertainty.")
                    HStack {
                        Label("Flagged", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Label("Excluded", systemImage: "xmark.circle.fill")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            let values = data.filter { !$0.excluded }.map { $0.measurement.latency * 1000 }
            if let low = values.min(), let high = values.max() {
                let width = max(1, ceil((high - low) / 12))
                let bins = Dictionary(grouping: values) { floor($0 / width + 1e-9) * width }
                Section("Histogram") {
                    Chart(bins.keys.sorted(), id: \.self) { lower in
                        BarMark(
                            xStart: .value("From", lower), xEnd: .value("To", lower + width),
                            y: .value("Measurements", bins[lower]?.count ?? 0)
                        )
                        .foregroundStyle(Color.lagoon.gradient)
                    }.chartXAxisLabel("Latency (ms)").chartYAxisLabel("Count").frame(height: 160)
                }
            }
        }
    }
}
