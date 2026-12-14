import Charts
import LagCaptureCore
import SwiftUI

/// Cache the overview paths for playback and draw exact samples at high zoom.
nonisolated struct SignalOverview: Sendable {
    let input, response: Series
    let peak: Double

    struct Series: Sendable {
        let path: Path
        let downsampled: Bool
        let value: KeyPath<SignalPoint, Double> & Sendable

        init(_ trace: ReviewTrace, _ value: KeyPath<SignalPoint, Double> & Sendable, peak: Double) {
            self.value = value
            let points = trace.points
            let duration = points.count == 1 ? 1 : points.last!.stamp.measurementTime
            var path = Path()
            let step = max(1, points.count / 1000)
            downsampled = step > 1
            for i in stride(from: 0, to: points.count, by: step) {
                let bucket = points[i..<min(points.count, i + step)]
                let low = bucket.min { $0[keyPath: value] < $1[keyPath: value] }!
                let high = bucket.max { $0[keyPath: value] < $1[keyPath: value] }!
                for point in (low.stamp.number <= high.stamp.number ? [low, high] : [high, low]) {
                    let p = CGPoint(x: point.stamp.measurementTime / duration, y: 1 - point[keyPath: value] / peak)
                    if path.isEmpty { path.move(to: p) } else { path.addLine(to: p) }
                }
            }
            if downsampled { path.addLine(to: CGPoint(x: 1, y: 1 - points.last![keyPath: value] / peak)) }
            self.path = path
        }
    }

    init(_ trace: ReviewTrace, settings: DetectionSettings) {
        let minimum =
            Double(
                max(
                    trace.regions.input.threshold(settings.inputThreshold),
                    trace.regions.response.threshold(settings.responseThreshold))) * 2
        peak = trace.points.reduce(minimum) { max($0, $1.input, $1.response) }
        input = Series(trace, \.input, peak: peak)
        response = Series(trace, \.response, peak: peak)
    }
}

struct SignalChart: View {
    let run: TestRun
    let trace: ReviewTrace
    let overview: SignalOverview
    let frame: Int
    let seek: (Int) -> Void
    @Binding var scrubbing: Bool
    @State private var zoom = 1.0
    @State private var dragTime: Double?

    private var timeline: ReviewTimeline {
        ReviewTimeline(trace: trace, center: dragTime ?? trace.points[frame].stamp.measurementTime, zoom: zoom)
    }

    var body: some View {
        let elapsed = milliseconds(trace.points[frame].stamp.measurementTime)
        VStack(spacing: 7) {
            HStack {
                legend("Input", .lagoon).frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 1) {
                    Text("Frame \(frame)").fontWeight(.semibold)
                    Text(elapsed).foregroundStyle(.secondary)
                }
                legend("Response", .orange).frame(maxWidth: .infinity, alignment: .trailing)
            }.font(.caption.monospacedDigit())
            plot(timeline)
                .frame(height: 126)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
            Text("Drag to scrub · Pinch to zoom").font(.caption).foregroundStyle(.secondary)
        }
        .overlay {
            TimelineGestures(drag: drag, magnify: magnify)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Signal timeline")
        .accessibilityValue("Frame \(frame), \(elapsed)")
        .accessibilityHint("Adjust to move one frame at a time.")
        .accessibilityAdjustableAction { direction in
            seek(min(trace.points.count - 1, max(0, frame + (direction == .increment ? 1 : -1))))
        }
        .accessibilityAction(named: "Zoom in") { magnify(2) }
        .accessibilityAction(named: "Zoom out") { magnify(0.5) }
    }

    private func drag(_ distance: Double?) {
        guard let distance else {
            dragTime = nil
            scrubbing = false
            return
        }
        let moved = timeline.dragged(by: distance)
        dragTime = moved.center
        let target = moved.nearestFrame
        if !scrubbing || target != frame { seek(target) }
        scrubbing = true
    }

    private func magnify(_ scale: Double) {
        zoom = ReviewTimeline(trace: trace, center: timeline.center, zoom: zoom * scale).zoom
    }

    private func legend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 14, height: 4)
            Text(label).fontWeight(.medium)
        }
    }

    private func plot(_ timeline: ReviewTimeline) -> some View {
        let settings = run.analysis.settings
        let points = trace.points
        let point = points[frame]
        let inputs = run.analysis.presses.compactMap(\.input)
        let responses = run.responses
        let range = timeline.drawingRange
        return Canvas { context, size in
            let w = size.width
            let h = size.height - 20
            func x(_ time: Double) -> CGFloat { timeline.position(of: time) * w }
            func y(_ fraction: Double) -> CGFloat { 10 + h * (1 - fraction) }
            func line(_ from: CGPoint, _ to: CGPoint, _ color: Color, dashed: Bool = false) {
                var path = Path()
                path.move(to: from)
                path.addLine(to: to)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : []))
            }
            let left = max(0, x(0))
            let right = min(w, x(timeline.duration))
            if range.count < 32 {
                for sample in points[range] {
                    let dx = x(sample.stamp.measurementTime)
                    line(CGPoint(x: dx, y: 0), CGPoint(x: dx, y: size.height), .secondary.opacity(0.2))
                }
            }
            func threshold(_ fraction: Double, _ color: Color) {
                let dy = y(fraction)
                line(CGPoint(x: left, y: dy), CGPoint(x: right, y: dy), color.opacity(0.8), dashed: true)
            }
            let inputThreshold = run.analysis.regions.input.threshold(settings.inputThreshold)
            let responseThreshold = run.analysis.regions.response.threshold(settings.responseThreshold)
            if inputThreshold == responseThreshold {
                threshold(Double(inputThreshold) / overview.peak, .secondary)
            } else {
                threshold(Double(inputThreshold) / overview.peak, .lagoon)
                threshold(Double(responseThreshold) / overview.peak, .orange)
            }
            func markers(_ events: [Event], color: Color, top: Bool) {
                for event in events {
                    let dx = x(event.time)
                    guard dx >= -4 && dx <= w + 4 else { continue }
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
            func draw(_ series: SignalOverview.Series, _ color: Color, width: CGFloat) {
                var path = Path()
                if series.downsampled && range.count <= 4000 {
                    for sample in points[range] {
                        let p = CGPoint(
                            x: x(sample.stamp.measurementTime), y: y(sample[keyPath: series.value] / overview.peak))
                        if path.isEmpty { path.move(to: p) } else { path.addLine(to: p) }
                    }
                } else {
                    let transform = CGAffineTransform(a: w * timeline.zoom, b: 0, c: 0, d: h, tx: x(0), ty: 10)
                    path = series.path.applying(transform)
                }
                context.stroke(path, with: .color(color), lineWidth: width)
                let level = y(point[keyPath: series.value] / overview.peak)
                let dot = Path(
                    ellipseIn: CGRect(
                        x: x(point.stamp.measurementTime) - 4, y: level - 4, width: 8, height: 8))
                context.fill(dot, with: .color(color))
                context.stroke(dot, with: .color(.primary), lineWidth: 1)
            }
            draw(overview.input, .lagoon, width: 3)
            draw(overview.response, .orange, width: 1.8)
            line(CGPoint(x: w / 2, y: 0), CGPoint(x: w / 2, y: size.height), .primary)
        }.clipped()
    }
}

/// One finger moves the chart, two fingers change its scale. Leave vertical
/// drags to the surrounding ScrollView and never interpret taps as seeks.
private struct TimelineGestures: UIViewRepresentable {
    let drag: (Double?) -> Void
    let magnify: (Double) -> Void

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        let pan = UIPanGestureRecognizer(target: view, action: #selector(Surface.pan))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: view, action: #selector(Surface.pinch)))
        return view
    }

    func updateUIView(_ view: Surface, context: Context) { view.gestures = self }

    final class Surface: UIView {
        var gestures: TimelineGestures?

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: self)
            return abs(velocity.x) > abs(velocity.y)
        }

        @objc func pan(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .began || gesture.state == .changed || gesture.state == .ended {
                let distance = gesture.translation(in: self).x / max(1, bounds.width)
                gestures?.drag(distance)
                gesture.setTranslation(.zero, in: self)
            }
            if gesture.state == .ended || gesture.state == .cancelled { gestures?.drag(nil) }
        }

        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            gestures?.magnify(gesture.scale)
            gesture.scale = 1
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
