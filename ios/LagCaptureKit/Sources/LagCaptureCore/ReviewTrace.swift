import Foundation

public struct SignalPoint: Codable, Sendable {
    public let stamp: FrameStamp
    public let input: Double
    public internal(set) var response: Double
    public internal(set) var progress = 0.0
}

/// Used only when opening the player. Keep scalars, never the decoded movie.
final class SignalRecorder {
    var points: [SignalPoint] = []
    var crossings: [Double: Event] = [:]
}

public struct ReviewTrace: Codable, Sendable {
    public let points: [SignalPoint]
    let crossings: [Double: Event]
    let settings: DetectionSettings
    public let regions: FrameRegions

    public func matches(_ analysis: Analysis) -> Bool {
        guard points.count == analysis.frameCount, !points.isEmpty,
            settings == analysis.settings, regions == analysis.regions
        else { return false }
        for (index, point) in points.enumerated() {
            let stamp = point.stamp
            guard stamp.number == index, stamp.presentationTime.isFinite, stamp.measurementTime.isFinite,
                point.input.isFinite, point.response.isFinite, point.progress.isFinite,
                index == 0
                    || (stamp.presentationTime > points[index - 1].stamp.presentationTime
                        && stamp.measurementTime > points[index - 1].stamp.measurementTime)
            else { return false }
        }
        return crossings.values.allSatisfy { points.indices.contains($0.frame) && $0.time.isFinite }
    }

    public static func read<S: FrameSource>(
        _ frames: S, settings: DetectionSettings, revision: Int = Analysis.currentVersion
    ) async throws -> Self {
        try settings.validate()
        let recorder = SignalRecorder()
        var detector = ButtonDetector(settings: settings, regions: frames.regions, trace: recorder, revision: revision)
        for try await frame in frames {
            try Task.checkCancellation()
            guard frame.stamp.number == recorder.points.count,
                frames.regions.input.matches(frame.input), frames.regions.response.matches(frame.response)
            else { throw AnalysisError.invalidRegion }
            detector.consume(frame)
        }
        _ = try detector.finish(regions: frames.regions)
        return Self(points: recorder.points, crossings: recorder.crossings, settings: settings, regions: frames.regions)
    }

    public func frame(atPresentationTime time: Double) -> Int {
        frame(at: time, by: \.presentationTime)
    }

    public func frame(atMeasurementTime time: Double) -> Int {
        frame(at: time, by: \.measurementTime)
    }

    private func frame(at time: Double, by key: KeyPath<FrameStamp, Double>) -> Int {
        var low = 0
        var high = points.count
        while low < high {
            let mid = (low + high) / 2
            if points[mid].stamp[keyPath: key] <= time + 1e-9 { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }

    public func suggestedInput(for press: Press) -> Event? {
        guard press.hold + 1e-9 >= settings.minimumHold, case .rejected(let reason) = press.outcome,
            reason == .longHold || reason == .shortRest
        else { return nil }
        return crossings[press.travel.lowerBound]
    }

    func event(_ index: Int, algorithmVersion: Int) throws -> Event {
        guard points.indices.contains(index) else { throw CorrectionError.invalidFrame }
        let time = points[index].stamp.measurementTime
        let start = points[max(0, index - 1)].stamp.measurementTime
        let end = index == 0 && points.count > 1 ? points[1].stamp.measurementTime : time
        let estimate = algorithmVersion >= 3 ? (start + time) / 2 : time
        return Event(time: estimate, frame: index, bracket: start...end)
    }
}

extension Measurement {
    static func paired(input: Event, response: Event, travel: ClosedRange<Double>, flagged: Bool) -> Self {
        let lower = response.bracket.lowerBound - input.bracket.upperBound
        let upper = response.bracket.upperBound - input.bracket.lowerBound
        return Self(
            latency: response.time - input.time, uncertainty: lower...upper,
            travelRange: (response.time - travel.upperBound)...(response.time - travel.lowerBound), flagged: flagged)
    }
}
