import Accelerate

private let timeTolerance = 1e-9

/// Compare corresponding pixels even when the average brightness does not change.
func difference(_ a: [UInt8], _ b: [UInt8]) -> Float {
    let first = vDSP.integerToFloatingPoint(a, floatingPointType: Float.self)
    let second = vDSP.integerToFloatingPoint(b, floatingPointType: Float.self)
    return vDSP.meanMagnitude(vDSP.subtract(first, second))
}

private struct Sample {
    let stamp: FrameStamp
    let pixels: [UInt8]
}

/// Keep only the Input images needed to revisit Travel after finding the Hold.
/// Once the button is still, only the Hold reference and timing are needed.
private final class Candidate {
    let start: Int
    let restDuration: Double
    let rest: Sample
    var travel: [Sample] = []
    var anchor: Sample
    var holdEnd: Double?
    var crossing: Event?
    var overflow = false

    init(start: Int, restDuration: Double, rest: Sample, first: Sample) {
        self.start = start
        self.restDuration = restDuration
        self.rest = rest
        anchor = first
        travel = [first]
    }

    func update(_ sample: Sample, settings: DetectionSettings) {
        guard holdEnd == nil, !overflow else { return }
        let now = sample.stamp.measurementTime
        if crossing == nil && now - anchor.stamp.measurementTime + timeTolerance >= settings.minimumHold {
            // The first quiet frame can still be moving slowly. Look back from the
            // settled image to the beginning of its plateau before estimating Progress.
            if let settled = travel.last {
                var onset = settled
                for earlier in travel.reversed().dropFirst() {
                    guard earlier.stamp.number >= anchor.stamp.number,
                        difference(earlier.pixels, settled.pixels) <= settings.inputThreshold / 4
                    else { break }
                    onset = earlier
                }
                if settled.stamp.measurementTime - onset.stamp.measurementTime >= settings.minimumHold / 2 {
                    anchor = onset
                }
            }
            crossing = inputEvent(at: settings.actuationPoint)
            travel.removeAll()
        }
        if difference(anchor.pixels, sample.pixels) >= settings.inputThreshold {
            if crossing != nil {
                holdEnd = now
                return
            }
            anchor = sample
        }
        if crossing == nil {
            // Bound memory if a moving camera never produces a stable Hold.
            guard travel.count < 64 * 1024 * 1024 / sample.pixels.count else {
                overflow = true
                travel.removeAll()
                return
            }
            travel.append(sample)
        }
    }

    func inputEvent(at point: Double) -> Event? {
        var previous = rest.stamp
        var lastProgress = 0.0
        for sample in travel {
            let fromRest = Double(difference(rest.pixels, sample.pixels))
            let fromHold = Double(difference(anchor.pixels, sample.pixels))
            let progress = fromRest / (fromRest + fromHold)
            if progress >= point {
                let fraction = (point - lastProgress) / (progress - lastProgress)
                let lower = previous.measurementTime
                let upper = sample.stamp.measurementTime
                return Event(
                    time: lower + fraction * (upper - lower), frame: sample.stamp.number, bracket: lower...upper)
            }
            lastProgress = progress
            previous = sample.stamp
        }
        return nil
    }

    func result(end: Double, settings: DetectionSettings) -> DetectedPress {
        let holdStart = anchor.stamp.measurementTime
        let hold = (holdEnd ?? end) - holdStart
        let reason: RejectionReason?
        if restDuration + timeTolerance < settings.minimumRest {
            reason = .shortRest
        } else if overflow {
            reason = .unstable
        } else if hold + timeTolerance < settings.minimumHold {
            reason = .shortHold
        } else if hold > settings.maximumHold + timeTolerance {
            reason = .longHold
        } else if difference(rest.pixels, anchor.pixels) < 2 * settings.inputThreshold {
            reason = .lowContrast
        } else {
            reason = nil
        }
        return DetectedPress(
            start: start, travel: rest.stamp.measurementTime...holdStart, hold: hold,
            rest: restDuration, rejection: reason,
            input: reason == nil ? (crossing ?? inputEvent(at: settings.actuationPoint)) : nil)
    }
}

private struct ResponseSample {
    let stamp: FrameStamp
    let changed: Bool
}

/// Pair after segmentation so even a rejected next Press closes the previous search window.
private struct DetectedPress {
    let start: Int
    let travel: ClosedRange<Double>
    let hold, rest: Double
    let rejection: RejectionReason?
    let input: Event?

    func pair(in timeline: [ResponseSample], until limit: Int) -> Press {
        func result(_ outcome: PressOutcome, response: Event? = nil) -> Press {
            Press(travel: travel, hold: hold, rest: rest, input: input, response: response, outcome: outcome)
        }
        guard let input else { return result(.rejected(rejection ?? .unstable)) }
        var flagged = false
        for index in start..<limit {
            let sample = timeline[index]
            let time = sample.stamp.measurementTime
            if time > input.time + 0.5 + timeTolerance { break }
            flagged = flagged || sample.stamp.gapBefore
            guard sample.changed else { continue }
            let response = Event(
                time: time, frame: sample.stamp.number,
                bracket: timeline[index - 1].stamp.measurementTime...time)
            if time < input.time { return result(.earlyResponse, response: response) }
            let lower = response.bracket.lowerBound - input.bracket.upperBound
            let upper = response.bracket.upperBound - input.bracket.lowerBound
            let measurement = Measurement(
                latency: time - input.time, uncertainty: lower...upper,
                travelRange: (time - travel.upperBound)...(time - travel.lowerBound), flagged: flagged)
            return result(.measurement(measurement), response: response)
        }
        return result(.missedResponse)
    }
}

struct ButtonDetector {
    let settings: DetectionSettings
    private var rest: Sample?
    private var restStart = 0.0
    private var candidate: Candidate?
    private var previousResponse: [UInt8] = []
    private var responseReference: [UInt8] = []
    private var timeline: [ResponseSample] = []
    private var presses: [DetectedPress] = []
    private var unstableResponse = false

    init(settings: DetectionSettings) { self.settings = settings }

    mutating func consume(_ frame: RegionFrame) {
        let sample = Sample(stamp: frame.stamp, pixels: frame.input)
        let now = frame.stamp.measurementTime
        guard let rest else {
            self.rest = sample
            restStart = now
            previousResponse = frame.response
            responseReference = frame.response
            timeline.append(ResponseSample(stamp: frame.stamp, changed: false))
            return
        }

        if difference(rest.pixels, sample.pixels) >= settings.inputThreshold {
            if let candidate {
                candidate.update(sample, settings: settings)
            } else {
                responseReference = previousResponse
                candidate = Candidate(start: timeline.count, restDuration: now - restStart, rest: rest, first: sample)
            }
        } else {
            if let candidate {
                presses.append(candidate.result(end: now, settings: settings))
                self.candidate = nil
                restStart = now
                self.rest = sample
            } else {
                if now - restStart > 0.1 && difference(previousResponse, frame.response) >= settings.responseThreshold {
                    unstableResponse = true
                }
                // Keep a fixed Rest image so small, cumulative changes still start Travel.
                self.rest = Sample(stamp: frame.stamp, pixels: rest.pixels)
            }
        }
        previousResponse = frame.response
        let changed = difference(responseReference, frame.response) >= settings.responseThreshold
        timeline.append(ResponseSample(stamp: frame.stamp, changed: changed))
    }

    private var delivered = 0

    /// A short Hold may end before the response window closes. Wait for the
    /// deadline or the next Press before reporting a possible Missed Response.
    mutating func nextPreviewPress() -> Press? {
        guard delivered < presses.count, let now = timeline.last?.stamp.measurementTime else { return nil }
        let press = presses[delivered]
        let next = delivered + 1 < presses.count ? presses[delivered + 1].start : candidate?.start
        if let input = press.input, next == nil, now < input.time + 0.5 { return nil }
        delivered += 1
        return press.pair(in: timeline, until: next ?? timeline.count)
    }

    mutating func finish(regions: FrameRegions) throws -> Analysis {
        guard let last = timeline.last else { throw AnalysisError.emptyRecording }
        if let candidate {
            presses.append(candidate.result(end: last.stamp.measurementTime, settings: settings))
        }
        let results = presses.indices.map { index in
            let end = index + 1 < presses.count ? presses[index + 1].start : timeline.count
            return presses[index].pair(in: timeline, until: end)
        }
        return Analysis(
            algorithmVersion: 1, settings: settings, regions: regions, frameCount: timeline.count,
            gapCount: timeline.count { $0.stamp.gapBefore }, unstableResponse: unstableResponse, presses: results)
    }
}
