import Charts
import LagCaptureCore
import SwiftUI

/// Build the overview paths once. The playhead moves independently, and
/// drawing a long movie never requires a chart mark for every video frame.
nonisolated struct SignalOverview: Sendable {
    let input, response, progress: Series
    let peak: Double

    struct Series: Sendable {
        let path: Path
        let peak: Double
        let value: KeyPath<SignalPoint, Double> & Sendable

        init(_ trace: ReviewTrace, _ value: KeyPath<SignalPoint, Double> & Sendable, peak: Double) {
            self.value = value
            let points = trace.points
            self.peak = peak
            let duration = max(0.001, points.last!.stamp.measurementTime)
            var path = Path()
            let step = max(1, points.count / 1000)
            for i in stride(from: 0, to: points.count, by: step) {
                let bucket = points[i..<min(points.count, i + step)]
                let low = bucket.min { $0[keyPath: value] < $1[keyPath: value] }!
                let high = bucket.max { $0[keyPath: value] < $1[keyPath: value] }!
                for point in (low.stamp.number <= high.stamp.number ? [low, high] : [high, low]) {
                    let p = CGPoint(x: point.stamp.measurementTime / duration, y: 1 - point[keyPath: value] / peak)
                    if path.isEmpty { path.move(to: p) } else { path.addLine(to: p) }
                }
            }
            path.addLine(to: CGPoint(x: 1, y: 1 - points.last![keyPath: value] / peak))
            self.path = path
        }
    }

    init(_ trace: ReviewTrace, settings: DetectionSettings) {
        // Input and Response share a luma axis. Progress uses its own 0–100% scale.
        let minimum = Double(max(trace.regions.input.threshold(settings.inputThreshold),
            trace.regions.response.threshold(settings.responseThreshold))) * 2
        peak = trace.points.reduce(minimum) { max($0, $1.input, $1.response) }
        input = Series(trace, \.input, peak: peak)
        response = Series(trace, \.response, peak: peak)
        progress = Series(trace, \.progress, peak: 1)
    }
}

struct SignalChart: View {
    let run: TestRun
    let trace: ReviewTrace
    let overview: SignalOverview
    let frame: Int
    let seek: (Int) -> Void
    @Binding var scrubbing: Bool
    @State private var zoomed = false
    @State private var showProgress = false
    @GestureState private var dragWindow: ClosedRange<Int>?

    private var window: ClosedRange<Int> {
        // Keep the zoomed time axis stationary under the finger until release.
        if let dragWindow { return dragWindow }
        let last = trace.points.count - 1
        let width = zoomed ? min(last, 90) : last
        let start = min(last - width, max(0, frame - width / 2))
        return start...(start + width)
    }

    var body: some View {
        let range = window
        let point = trace.points[frame]
        let start = trace.points[range.lowerBound].stamp.measurementTime
        let end = trace.points[range.upperBound].stamp.measurementTime
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Picker("Signal range", selection: $zoomed) {
                    Text("Whole run").tag(false)
                    Text("Near frame").tag(true)
                }.pickerStyle(.segmented)
                Toggle("Progress", isOn: $showProgress)
                    .toggleStyle(.button).tint(.indigo).controlSize(.small)
                    .accessibilityIdentifier("Show progress")
            }
            HStack {
                legend("Input", .lagoon, point.input)
                Spacer()
                legend("Response", .orange, point.response)
                if showProgress {
                    Spacer()
                    Label(point.progress.formatted(.percent), systemImage: "circle.fill")
                        .accessibilityIdentifier("Progress reading")
                        .foregroundStyle(.indigo).accessibilityLabel("Progress \(point.progress.formatted(.percent))")
                }
            }.font(.caption.monospacedDigit())
            GeometryReader { proxy in
                plot(range, start: start, span: max(0.001, end - start))
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .updating($dragWindow) { _, window, _ in
                                if window == nil { window = range }
                            }
                            .onChanged { touch in
                                let fraction = min(1, max(0, touch.location.x / max(1, proxy.size.width)))
                                seek(trace.frame(atMeasurementTime: start + fraction * (end - start)))
                            }
                    )
                    .onChange(of: dragWindow != nil) { _, active in scrubbing = active }
                    .accessibilityElement()
                    .accessibilityLabel("Signal timeline")
                    .accessibilityValue("Frame \(frame)")
                    .accessibilityAdjustableAction { direction in
                        seek(min(trace.points.count - 1, max(0, frame + (direction == .increment ? 1 : -1))))
                    }
            }.frame(height: 126)
            HStack {
                Text(milliseconds(start))
                Spacer()
                Text("Drag to seek")
                Spacer()
                Text(milliseconds(end))
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func legend(_ label: String, _ color: Color, _ value: Double) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 14, height: 4)
            Text(label).fontWeight(.medium)
            Text(value.formatted(.number.precision(.fractionLength(1))))
        }
    }

    private func plot(_ range: ClosedRange<Int>, start: Double, span: Double) -> some View {
        let settings = run.analysis.settings
        let points = trace.points
        let point = points[frame]
        let inputs = run.analysis.presses.compactMap(\.input)
        let responses = run.responses
        let zoomed = zoomed
        return Canvas { context, size in
            let w = size.width
            let h = size.height - 20
            func x(_ time: Double) -> CGFloat { (time - start) / span * w }
            func y(_ fraction: Double) -> CGFloat { 10 + h * (1 - fraction) }
            func line(_ from: CGPoint, _ to: CGPoint, _ color: Color, dashed: Bool = false) {
                var path = Path()
                path.move(to: from)
                path.addLine(to: to)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : []))
            }
            for i in 1...3 {
                let dx = w * CGFloat(i) / 4
                line(CGPoint(x: dx, y: 0), CGPoint(x: dx, y: size.height), .secondary.opacity(0.2))
            }
            func threshold(_ fraction: Double, _ color: Color) {
                let dy = y(fraction)
                line(CGPoint(x: 0, y: dy), CGPoint(x: w, y: dy), color.opacity(0.8), dashed: true)
            }
            let inputThreshold = run.analysis.regions.input.threshold(settings.inputThreshold)
            let responseThreshold = run.analysis.regions.response.threshold(settings.responseThreshold)
            if inputThreshold == responseThreshold {
                threshold(Double(inputThreshold) / overview.peak, .secondary)
            } else {
                threshold(Double(inputThreshold) / overview.peak, .lagoon)
                threshold(Double(responseThreshold) / overview.peak, .orange)
            }
            if showProgress { threshold(settings.actuationPoint, .indigo) }
            func markers(_ events: [Event], color: Color, top: Bool) {
                for event in events where range.contains(event.frame) {
                    let dx = max(0, x(event.time))
                    line(CGPoint(x: dx, y: 0), CGPoint(x: dx, y: size.height), color.opacity(0.55))
                    let edge = top ? 0.0 : size.height
                    var flag = Path()
                    flag.move(to: CGPoint(x: dx - 4, y: edge))
                    flag.addLine(to: CGPoint(x: dx + 4, y: edge))
                    flag.addLine(to: CGPoint(x: dx, y: edge + (top ? 7 : -7)))
                    context.fill(flag, with: .color(color))
                }
            }
            markers(inputs, color: .lagoon, top: true)
            markers(responses, color: .orange, top: false)
            let dx = x(point.stamp.measurementTime)
            line(CGPoint(x: dx, y: 0), CGPoint(x: dx, y: size.height), .primary)
            func draw(_ series: SignalOverview.Series, _ color: Color, width: CGFloat, dashed: Bool = false) {
                var path = Path()
                if zoomed {
                    for sample in points[range] {
                        let p = CGPoint(
                            x: x(sample.stamp.measurementTime), y: y(sample[keyPath: series.value] / series.peak))
                        if path.isEmpty { path.move(to: p) } else { path.addLine(to: p) }
                    }
                } else {
                    path = series.path.applying(CGAffineTransform(a: w, b: 0, c: 0, d: h, tx: 0, ty: 10))
                }
                context.stroke(
                    path, with: .color(color), style: StrokeStyle(lineWidth: width, dash: dashed ? [6, 3] : []))
                let level = y(point[keyPath: series.value] / series.peak)
                let dot = Path(ellipseIn: CGRect(x: min(w - 8, max(0, dx - 4)), y: level - 4, width: 8, height: 8))
                context.fill(dot, with: .color(color))
                context.stroke(dot, with: .color(.primary), lineWidth: 1)
            }
            draw(overview.input, .lagoon, width: 3)
            draw(overview.response, .orange, width: 1.8)
            if showProgress { draw(overview.progress, .indigo, width: 2, dashed: true) }
        }.clipped()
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
    let openPress: (Int) -> Void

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
                .chartOverlay { proxy in
                    GeometryReader { area in
                        if let plot = proxy.plotFrame {
                            let rect = area[plot]
                            Color.clear.contentShape(Rectangle()).onTapGesture { location in
                                guard rect.contains(location),
                                    let time: Double = proxy.value(atX: location.x - rect.minX),
                                    let closest = data.min(by: { abs($0.time - time) < abs($1.time - time) })
                                else { return }
                                openPress(closest.id)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tap a point to review the press.")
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
