import Accelerate

private let timeTolerance = 1e-9

/// Compare corresponding pixels even when the average brightness does not change.
func difference(_ a: [UInt8], _ b: [UInt8]) -> Float {
    let first = vDSP.integerToFloatingPoint(a, floatingPointType: Float.self)
    let second = vDSP.integerToFloatingPoint(b, floatingPointType: Float.self)
    return vDSP.meanMagnitude(vDSP.subtract(first, second))
}

func meanLuma(_ pixels: [UInt8]) -> Float {
    vDSP.mean(vDSP.integerToFloatingPoint(pixels, floatingPointType: Float.self))
}

private struct Sample {
    let stamp: FrameStamp
    let pixels: [UInt8]
}

/// Sub-threshold motion can cross a low Actuation Point before a Press
/// is confirmed. Retain the rising part of the signal, never camera buffers.
private struct Approach {
    let sample: Sample
    let change: Float
    let priorResponse: [UInt8]
}

/// Keep only the Input images needed to revisit Travel after finding the Hold.
/// Once the button is still, only the Hold reference and timing are needed.
private final class Candidate {
    let start: Int
    let legacyHold: Bool
    let inputThreshold: Float
    let restDuration: Double
    let rest: Sample
    var travel: [Sample] = []
    var anchor: Sample
    var holdEnd: Double?
    var crossing: Event?
    var overflow = false
    var noisyResponse = false
    private var recovery: Sample?
    private var holdContrast: Float = 0

    // Wait for release so a long Hold still has its true duration for slowdown detection.
    func newRest(_ sample: Sample, settings: DetectionSettings) -> Sample? {
        guard holdEnd != nil || overflow else { return nil }
        guard let recovery, difference(recovery.pixels, sample.pixels) < inputThreshold else {
            recovery = sample
            return nil
        }
        guard sample.stamp.measurementTime - recovery.stamp.measurementTime + timeTolerance >= settings.minimumRest
        else { return nil }
        guard !overflow else { return recovery }
        let fromRest = difference(rest.pixels, recovery.pixels)
        let fromHold = difference(anchor.pixels, recovery.pixels)
        // A drifting Hold can form a second plateau before release. Don't
        // invert the remaining presses by adopting it as the new Rest.
        // A return to the anchor itself can indicate a shifted baseline.
        if !legacyHold, sample.stamp.measurementTime - anchor.stamp.measurementTime <= settings.maximumHold,
            holdContrast >= 2 * inputThreshold, fromHold < fromRest, fromHold > inputThreshold / 2
        {
            return nil
        }
        // If a lighting shift started this candidate, avoid using the first real Hold as Rest.
        if fromRest > holdContrast + inputThreshold { return nil }
        return recovery
    }

    init(start: Int, restDuration: Double, rest: Sample, first: Sample, inputThreshold: Float, legacyHold: Bool) {
        self.legacyHold = legacyHold
        self.inputThreshold = inputThreshold
        self.start = start
        self.restDuration = restDuration
        self.rest = rest
        anchor = first
        travel = [first]
    }

    func update(_ sample: Sample, settings: DetectionSettings, trace: SignalRecorder?) {
        guard holdEnd == nil, !overflow else { return }
        let now = sample.stamp.measurementTime
        if crossing == nil && now - anchor.stamp.measurementTime + timeTolerance >= settings.minimumHold {
            // The first quiet frame can still be moving slowly. Look back from the
            // settled image to the beginning of its plateau before estimating Progress.
            if let settled = travel.last {
                var onset = settled
                for earlier in travel.reversed().dropFirst() {
                    guard earlier.stamp.number >= anchor.stamp.number,
                        difference(earlier.pixels, settled.pixels) <= inputThreshold / 4
                    else { break }
                    onset = earlier
                }
                if settled.stamp.measurementTime - onset.stamp.measurementTime >= settings.minimumHold / 2 {
                    anchor = onset
                }
            }
            holdContrast = difference(rest.pixels, anchor.pixels)
            crossing = inputEvent(at: settings.actuationPoint)
            record(trace, crossing: crossing)
            travel.removeAll()
        }
        // The display lighting the scene can shift an already settled Hold.
        // Allow small changes relative to travel without moving the anchor.
        let tolerance = legacyHold ? inputThreshold : max(inputThreshold, holdContrast * 0.18)
        if difference(anchor.pixels, sample.pixels) >= tolerance {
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

    func progress(_ sample: Sample) -> Double {
        let fromRest = Double(difference(rest.pixels, sample.pixels))
        let fromHold = Double(difference(anchor.pixels, sample.pixels))
        return fromRest / max(.leastNonzeroMagnitude, fromRest + fromHold)
    }

    func inputEvent(at point: Double) -> Event? {
        var previous = rest.stamp
        var lastProgress = 0.0
        for sample in travel {
            let progress = self.progress(sample)
            if progress >= point {
                let jump = lastProgress == 0 && progress == 1
                let fraction = jump ? 0.5 : (point - lastProgress) / (progress - lastProgress)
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

    private func record(_ trace: SignalRecorder?, crossing: Event?) {
        guard let trace else { return }
        for frame in travel {
            trace.points[frame.stamp.number].progress = progress(frame)
        }
        if let crossing, holdContrast >= 2 * inputThreshold {
            trace.crossings[rest.stamp.measurementTime] = crossing
        }
    }

    func result(end: Double, settings: DetectionSettings, trace: SignalRecorder?, recovered: Bool = false) -> DetectedPress {
        let holdStart = anchor.stamp.measurementTime
        let hold = (holdEnd ?? end) - holdStart
        let reason: RejectionReason?
        if recovered {
            reason = hold > settings.maximumHold ? .longHold : .unstable
        } else if restDuration + timeTolerance < settings.minimumRest {
            reason = .shortRest
        } else if overflow {
            reason = .unstable
        } else if hold + timeTolerance < settings.minimumHold {
            reason = .shortHold
        } else if hold > settings.maximumHold + timeTolerance {
            reason = .longHold
        } else if difference(rest.pixels, anchor.pixels) < 2 * inputThreshold {
            reason = .lowContrast
        } else {
            reason = nil
        }
        // A Hold can meet the minimum on the very frame that returns to Rest.
        if crossing == nil && hold + timeTolerance >= settings.minimumHold && !overflow {
            holdContrast = difference(rest.pixels, anchor.pixels)
            crossing = inputEvent(at: settings.actuationPoint)
            record(trace, crossing: crossing)
        }
        return DetectedPress(
            start: start, travel: rest.stamp.measurementTime...holdStart, hold: hold,
            rest: restDuration, rejection: reason,
            input: reason == nil ? crossing : nil, noisyResponse: noisyResponse, recovered: recovered)
    }
}

struct ResponseThreshold {
    let minimum: Float
    private let fraction: Float
    private let legacyDeadline: Bool

    init(settings: DetectionSettings, regions: FrameRegions?, revision: Int) {
        legacyDeadline = revision == 8
        let floor = regions?.response.threshold(settings.responseThreshold) ?? settings.responseThreshold
        guard revision >= 8, let regions, regions.pairedBars, let contrast = regions.response.detectedContrast else {
            minimum = floor
            fraction = 0
            return
        }
        fraction = Float(0.5 + (0.75 - settings.responseSensitivity) / 4)
        minimum = max(floor, Float(contrast) * fraction)
    }

    /// Camera lock can increase the swing after placement. For paired bars
    /// use the larger of the preview contrast and the strongest sustained
    /// rise in this press. A lone bright frame cannot raise the threshold.
    func forPress(in range: Range<Int>, after start: Double, through end: Double, sample: (Int) -> (FrameStamp, Float)) -> Float {
        guard fraction > 0, range.count >= 2 else { return minimum }
        // The deadline applies to the event midpoint. Its confirming
        // sample may follow the deadline, but never the next press.
        var before = start
        var (stamp, level) = sample(range.lowerBound)
        var peak: Float = 0
        for index in range.dropFirst() {
            let (confirmation, nextLevel) = sample(index)
            // Revision 8 required the confirmation itself by the deadline.
            let time = legacyDeadline ? confirmation.measurementTime : (before + stamp.measurementTime) / 2
            if time > end + timeTolerance { break }
            if !confirmation.gapBefore { peak = max(peak, min(level, nextLevel)) }
            before = stamp.measurementTime
            (stamp, level) = (confirmation, nextLevel)
        }
        return max(minimum, peak * fraction)
    }
}

private struct ResponseSample {
    let stamp: FrameStamp
    let level: Float
}

/// Pair after segmentation so even a rejected next Press closes the previous search window.
private struct DetectedPress {
    let start: Int
    let travel: ClosedRange<Double>
    let hold, rest: Double
    let rejection: RejectionReason?
    let input: Event?
    let noisyResponse, recovered: Bool

    func pair(in timeline: [ResponseSample], until limit: Int, threshold: ResponseThreshold) -> Press {
        func result(_ outcome: PressOutcome, response: Event? = nil) -> Press {
            Press(
                travel: travel, hold: hold, rest: rest, input: input, response: response, outcome: outcome,
                noisyResponse: noisyResponse ? true : nil, recoveredRest: recovered ? true : nil)
        }
        guard let input else { return result(.rejected(rejection ?? .unstable)) }
        let required = threshold.forPress(in: start..<limit, after: travel.lowerBound, through: input.time + 0.5) {
            (timeline[$0].stamp, timeline[$0].level)
        }
        var flagged = false
        for index in start..<limit {
            let sample = timeline[index]
            let bracket = timeline[index - 1].stamp.measurementTime...sample.stamp.measurementTime
            let time = (bracket.lowerBound + bracket.upperBound) / 2
            if time > input.time + 0.5 + timeTolerance { break }
            flagged = flagged || sample.stamp.gapBefore
            guard sample.level >= required,
                sample.level >= 2 * required || (index + 1 < limit && timeline[index + 1].level >= required && !timeline[index + 1].stamp.gapBefore)
            else { continue }
            let response = Event(
                time: time, frame: sample.stamp.number,
                bracket: bracket)
            if time < input.time { return result(.earlyResponse, response: response) }
            let measurement = Measurement.paired(input: input, response: response, travel: travel, flagged: flagged)
            return result(.measurement(measurement), response: response)
        }
        return result(.missedResponse)
    }
}

struct ButtonDetector {
    let settings: DetectionSettings
    let revision: Int
    let inputThreshold: Float
    private let responseThreshold: ResponseThreshold
    private let flashMidpoint: UInt8?
    private let pairedBars: Bool
    private var initialDark: Sample?
    private var rest: Sample?
    private var restStart = 0.0
    private var refreshRest = false
    private var candidate: Candidate?
    private var approach: [Approach] = []
    private var previousChange: Float = 0
    private var previousResponse: [UInt8] = []
    private var responseReference: [UInt8] = []
    private var timeline: [ResponseSample] = []
    private var presses: [DetectedPress] = []
    private var unstableResponse = false
    private var noisyRest = false

    private var flicker = FlickerCompensator()
    private let trace: SignalRecorder?

    init(
        settings: DetectionSettings, regions: FrameRegions? = nil, trace: SignalRecorder? = nil,
        revision: Int = Analysis.currentVersion
    ) {
        self.revision = revision
        let regions = revision >= 4 ? regions : nil
        flashMidpoint = revision >= 7 ? regions?.input.flashMidpoint : nil
        inputThreshold = regions?.input.threshold(settings.inputThreshold) ?? settings.inputThreshold
        pairedBars = revision >= 8 && regions?.pairedBars == true
        responseThreshold = ResponseThreshold(settings: settings, regions: regions, revision: revision)
        self.settings = settings
        self.trace = trace
    }

    private mutating func rememberApproach(_ sample: Sample, change: Float) {
        guard revision >= 5, !refreshRest else { return }
        if revision >= 6 {
            // A sub-threshold predecessor matters even at 90%: it distinguishes
            // an interpolated crossing from an abrupt Rest-to-Hold jump.
            defer { previousChange = change }
            guard change > previousChange else {
                // Stationary offsets belong to Rest. Remember the level even
                // after clearing the buffer so the plateau cannot start again.
                approach.removeAll(keepingCapacity: true)
                return
            }
        } else {
            // Preserve revision 5 traces and accepted event history.
            guard settings.actuationPoint < 0.5 else { return }
            if change == 0 || change < (approach.last?.change ?? 0) {
                approach.removeAll(keepingCapacity: true)
            }
        }
        let limit = min(64, 8 * 1024 * 1024 / (sample.pixels.count + previousResponse.count))
        guard change > 0, limit > 0 else { return }
        if approach.count >= limit { approach.removeFirst() }
        approach.append(Approach(sample: sample, change: change, priorResponse: previousResponse))
    }

    // A calibration step can only brighten. Reflections, a simultaneous
    // release and a moving physical button require different treatment.
    private func change(from reference: [UInt8], to pixels: [UInt8]) -> Float {
        pairedBars ? max(0, meanLuma(pixels) - meanLuma(reference)) : difference(reference, pixels)
    }

    private mutating func beginTravel(_ sample: Sample, rest: Sample) {
        previousChange = 0
        let start = timeline.count - approach.count
        let baseline = Sample(stamp: timeline[start - 1].stamp, pixels: rest.pixels)
        responseReference = approach.first?.priorResponse ?? previousResponse
        let press = Candidate(
            start: start,
            restDuration: (approach.first?.sample.stamp.measurementTime ?? sample.stamp.measurementTime) - restStart,
            rest: baseline, first: sample, inputThreshold: inputThreshold, legacyHold: revision < 4)
        if !approach.isEmpty {
            // Response search and gap flags must cover the same earlier
            // frames as interpolation, including changes during Travel.
            press.travel.insert(contentsOf: approach.map(\.sample), at: 0)
            for i in approach.indices {
                let pixels = i + 1 < approach.count ? approach[i + 1].priorResponse : previousResponse
                let change = change(from: responseReference, to: pixels)
                timeline[start + i] = ResponseSample(stamp: approach[i].sample.stamp, level: change)
                trace?.points[start + i].response = Double(change)
            }
            approach.removeAll(keepingCapacity: true)
        }
        press.noisyResponse = noisyRest
        candidate = press
        noisyRest = false
    }

    /// A looping pattern can already be lit when recording starts. Wait
    /// through the release, including a partially exposed transition frame.
    private mutating func establishRest(_ sample: Sample) {
        if let flashMidpoint {
            let mean = meanLuma(sample.pixels)
            guard mean < Float(flashMidpoint) else {
                initialDark = nil
                return
            }
            guard let initialDark, difference(initialDark.pixels, sample.pixels) < inputThreshold else {
                initialDark = sample
                return
            }
        }
        restStart = (initialDark ?? sample).stamp.measurementTime
        rest = sample
        initialDark = nil
    }

    mutating func consume(_ raw: RegionFrame) {
        let frame: RegionFrame
        if settings.flickerCompensation {
            let (input, response) = flicker.adjusted(
                input: raw.input, response: raw.response, background: raw.background)
            frame = RegionFrame(stamp: raw.stamp, input: input, response: response)
        } else {
            frame = raw
        }
        let sample = Sample(stamp: frame.stamp, pixels: frame.input)
        let now = frame.stamp.measurementTime
        let delta =
            rest.map {
                pairedBars ? meanLuma(sample.pixels) - meanLuma($0.pixels) : difference($0.pixels, sample.pixels)
            } ?? 0
        // Camera lock can put even a lit bar below the preview midpoint.
        // Recheck a sustained drop before the first press so the opening
        // hold cannot become the resting reference for the whole recording.
        let darker = revision >= 9 && pairedBars && candidate == nil && presses.isEmpty && delta <= -inputThreshold
        guard let rest, !darker else {
            establishRest(sample)
            approach.removeAll(keepingCapacity: true)
            previousChange = 0
            previousResponse = frame.response
            responseReference = frame.response
            trace?.points.append(SignalPoint(stamp: frame.stamp, input: 0, response: 0))
            timeline.append(ResponseSample(stamp: frame.stamp, level: 0))
            return
        }
        initialDark = nil
        let inputChange = max(0, delta)
        if inputChange >= inputThreshold {
            if let candidate {
                candidate.update(sample, settings: settings, trace: trace)
                if let baseline = candidate.newRest(sample, settings: settings) {
                    presses.append(candidate.result(end: now, settings: settings, trace: trace, recovered: true))
                    self.candidate = nil
                    restStart = baseline.stamp.measurementTime
                    self.rest = Sample(stamp: frame.stamp, pixels: baseline.pixels)
                    responseReference = frame.response
                    noisyRest = false
                }
            } else {
                refreshRest = false
                beginTravel(sample, rest: rest)
            }
        } else {
            if let candidate {
                presses.append(candidate.result(end: now, settings: settings, trace: trace))
                self.candidate = nil
                restStart = now
                // The first sample inside the threshold may be halfway
                // through a release. Keep the known resting image until
                // the button settles, then refresh it once.
                // Revision 3 immediately adopted the first release frame.
                refreshRest = revision >= 4
                self.rest = refreshRest ? Sample(stamp: frame.stamp, pixels: rest.pixels) : sample
            } else {
                if now - restStart > 0.1 && difference(previousResponse, frame.response) >= responseThreshold.minimum {
                    unstableResponse = true
                    noisyRest = true
                }
                if refreshRest && now - restStart >= min(0.15, settings.minimumRest / 2) {
                    self.rest = sample
                    refreshRest = false
                    approach.removeAll(keepingCapacity: true)
                } else {
                    rememberApproach(sample, change: inputChange)
                    // Keep a fixed Rest image so slow cumulative changes still start Travel.
                    self.rest = Sample(stamp: frame.stamp, pixels: rest.pixels)
                }
            }
        }
        previousResponse = frame.response
        let responseChange = change(from: responseReference, to: frame.response)
        if let trace {
            let progress = candidate.flatMap { $0.crossing == nil ? nil : $0.progress(sample) }
            trace.points.append(
                SignalPoint(
                    stamp: frame.stamp, input: Double(inputChange),
                    response: Double(responseChange), progress: progress ?? 0))
        }
        timeline.append(ResponseSample(stamp: frame.stamp, level: responseChange))
    }

    private var delivered = 0

    /// A short Hold may end before the response window closes. Wait for the
    /// deadline or the next Press before reporting a possible Missed Response.
    mutating func nextPreviewPress() -> Press? {
        guard delivered < presses.count, let now = timeline.last?.stamp.measurementTime else { return nil }
        let press = presses[delivered]
        let next = delivered + 1 < presses.count ? presses[delivered + 1].start : candidate?.start
        if let input = press.input, next == nil {
            // Wait for confirmation of a weak change at the end of the window.
            guard timeline.count > 1,
                (timeline[timeline.count - 2].stamp.measurementTime + now) / 2
                    > input.time + 0.5 + timeTolerance
            else { return nil }
        }
        delivered += 1
        return press.pair(in: timeline, until: next ?? timeline.count, threshold: responseThreshold)
    }

    mutating func finish(regions: FrameRegions) throws -> Analysis {
        guard let last = timeline.last else { throw AnalysisError.emptyRecording }
        if let candidate {
            presses.append(candidate.result(end: last.stamp.measurementTime, settings: settings, trace: trace))
        }
        let results = presses.indices.map { index in
            let end = index + 1 < presses.count ? presses[index + 1].start : timeline.count
            return presses[index].pair(in: timeline, until: end, threshold: responseThreshold)
        }
        return Analysis(
            algorithmVersion: revision, settings: settings, regions: regions,
            frameCount: timeline.count,
            gapCount: timeline.count { $0.stamp.gapBefore }, unstableResponse: unstableResponse, presses: results)
    }
}
