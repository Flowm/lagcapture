/// A fixed playhead with room outside the recording at either end.
/// Distances are fractions of the viewport, times are measurement seconds.
public struct ReviewTimeline: Sendable {
    private let trace: ReviewTrace
    public let duration: Double
    public let center: Double
    public let zoom: Double

    public init(trace: ReviewTrace, center: Double, zoom: Double) {
        self.trace = trace
        duration = trace.points.last!.stamp.measurementTime
        self.center = min(duration, max(0, center))
        // At full magnification a typical frame takes about a sixth of the plot.
        // Keep even a two-frame clip traversable with a single swipe.
        let maximum = max(1.5, Double(trace.points.count - 1) / 6)
        self.zoom = min(maximum, max(1, zoom))
    }

    public var span: Double { duration > 0 ? duration / zoom : 1 }

    public func position(of time: Double) -> Double {
        0.5 + (time - center) / span
    }

    public func dragged(by distance: Double) -> Self {
        Self(trace: trace, center: center - distance * span, zoom: zoom)
    }

    public var nearestFrame: Int {
        let i = trace.frame(atMeasurementTime: center)
        guard i + 1 < trace.points.count else { return i }
        let midpoint = (trace.points[i].stamp.measurementTime + trace.points[i + 1].stamp.measurementTime) / 2
        return center < midpoint ? i : i + 1
    }

    /// Retain the neighbors just outside the plot so lines reach the edges.
    public var drawingRange: ClosedRange<Int> {
        let first = trace.frame(atMeasurementTime: center - span / 2)
        let last = trace.frame(atMeasurementTime: center + span / 2)
        return first...min(trace.points.count - 1, last + 1)
    }
}
