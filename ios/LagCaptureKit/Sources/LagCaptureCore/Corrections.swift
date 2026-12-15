import Foundation

public enum CorrectionError: LocalizedError {
    case invalidFrame, missingEvent, duplicate, manualInput, invalidPair

    public var errorDescription: String? {
        switch self {
        case .invalidFrame: "The frame does not belong to this Analysis."
        case .missingEvent: "Select a Press with the event you want to change."
        case .duplicate: "An event of this kind already exists on that frame."
        case .manualInput: "No usable Hold. Choose the Input Event frame by hand."
        case .invalidPair:
            "Choose a Response during Travel or within 500 ms after the Input Event, before the next Press."
        }
    }
}

extension Press {
    fileprivate var lastFrameBeforePress: Double {
        // Moving an automatic Input preserves its observed Travel, but
        // can close the preceding Response window before that Travel.
        min(travel.lowerBound, input?.bracket.lowerBound ?? .infinity)
    }
}

extension TestRun {
    public var responses: [Event] {
        (analysis.presses.compactMap(\.response) + (unpairedResponses ?? [])).sorted { $0.frame < $1.frame }
    }

    /// One tap saves the new event and any unambiguous pairing together.
    /// Never replace an existing pair to make room for a new Response.
    public func addingEvent(_ kind: Correction.Kind, at frame: Int, trace: ReviewTrace) throws -> Self {
        let added = try applying(.add(event: kind, frame: frame), trace: trace)
        let presses = added.analysis.presses
        let time = try trace.event(frame, algorithmVersion: analysis.algorithmVersion).time
        // An Early Response is compatible from the start of Travel, before actuation.
        guard
            let index = presses.lastIndex(where: {
                min($0.travel.lowerBound, $0.input?.time ?? .infinity) <= time
            }),
            let input = presses[index].input, presses[index].response == nil
        else { return added }
        let next = presses.dropFirst(index + 1).first?.lastFrameBeforePress ?? .infinity
        let end = min(input.time + 0.5 + 1e-9, next)
        let responseFrame: Int
        switch kind {
        case .response:
            guard time <= end else { return added }
            responseFrame = frame
        case .input:
            let candidates = (added.unpairedResponses ?? []).filter { $0.time >= time && $0.time <= end }
            guard input.frame == frame, candidates.count == 1, let response = candidates.first else { return added }
            responseFrame = response.frame
        }
        return try added.applying(.pair(inputFrame: input.frame, responseFrame: responseFrame), trace: trace)
    }

    /// The saved Analysis is the current snapshot. Corrections record the user's
    /// actions in order. Press numbers are one-based at the time of each action.
    public func applying(_ correction: Correction, trace: ReviewTrace) throws -> Self {
        guard trace.points.count == analysis.frameCount, trace.settings == analysis.settings,
            trace.regions == analysis.regions
        else {
            throw CorrectionError.invalidFrame
        }
        var copy = self
        var recorded = correction
        var presses = analysis.presses
        var loose = unpairedResponses ?? []

        func index(_ number: Int) throws -> Int {
            guard number > 0, number <= presses.count else { throw CorrectionError.missingEvent }
            return number - 1
        }
        func unique(_ kind: Correction.Kind, _ frame: Int, except: Int? = nil) throws -> Event {
            let exists =
                kind == .input
                ? presses.contains { $0.input?.frame == frame }
                : responses.contains { $0.frame == frame }
            if exists && frame != except { throw CorrectionError.duplicate }
            return try trace.event(frame, algorithmVersion: analysis.algorithmVersion)
        }
        func revise(_ old: Press, input: Event, response: Event?) throws -> Press {
            let travel = old.manualInput == true ? input.time...input.time : old.travel
            let outcome: PressOutcome
            if let response {
                guard response.time >= min(travel.lowerBound, input.time),
                    response.time <= input.time + 0.5 + 1e-9
                else { throw CorrectionError.invalidPair }
                if response.time < input.time {
                    outcome = .earlyResponse
                } else {
                    let start = min(travel.lowerBound, input.bracket.lowerBound)
                    let flagged = trace.points.prefix(response.frame + 1).contains {
                        $0.stamp.gapBefore && $0.stamp.measurementTime > start
                    }
                    outcome = .measurement(.paired(input: input, response: response, travel: travel, flagged: flagged))
                }
            } else {
                outcome = .missedResponse
            }
            var press = Press(
                travel: travel, hold: old.hold, rest: old.rest, input: input,
                response: response, outcome: outcome, manualInput: old.manualInput,
                noisyResponse: old.noisyResponse, recoveredRest: old.recoveredRest)
            if case .measurement = outcome { press.excluded = old.excluded }
            return press
        }
        switch correction {
        case .exclude(let number), .include(let number):
            let i = try index(number)
            guard case .measurement = presses[i].outcome else { throw CorrectionError.missingEvent }
            presses[i].excluded = correction == .exclude(press: number)
        case .add(let kind, let frame):
            let event = try unique(kind, frame)
            if kind == .response {
                loose.append(event)
            } else {
                presses.append(
                    Press(
                        travel: event.time...event.time, hold: 0, rest: 0, input: event,
                        response: nil, outcome: .missedResponse, manualInput: true))
            }
        case .move(let number, let kind, let frame):
            let i = try index(number)
            let old = presses[i]
            guard let input = old.input else { throw CorrectionError.missingEvent }
            if kind == .input {
                presses[i] = try revise(old, input: unique(kind, frame, except: input.frame), response: old.response)
            } else {
                guard let response = old.response else { throw CorrectionError.missingEvent }
                presses[i] = try revise(old, input: input, response: unique(kind, frame, except: response.frame))
            }
        case .delete(let number, let kind):
            let i = try index(number)
            let old = presses[i]
            guard let input = old.input else { throw CorrectionError.missingEvent }
            if kind == .input {
                if let response = old.response { loose.append(response) }
                presses.remove(at: i)
            } else {
                guard old.response != nil else { throw CorrectionError.missingEvent }
                presses[i] = try revise(old, input: input, response: nil)
            }
        case .removeResponse(let frame):
            guard let i = loose.firstIndex(where: { $0.frame == frame }) else { throw CorrectionError.missingEvent }
            loose.remove(at: i)
        case .moveResponse(let from, let to):
            guard let i = loose.firstIndex(where: { $0.frame == from }) else { throw CorrectionError.missingEvent }
            loose[i] = try unique(.response, to, except: from)
        case .pair(let from, let to):
            guard let i = presses.firstIndex(where: { $0.input?.frame == from }), let input = presses[i].input,
                let response = responses.first(where: { $0.frame == to })
            else { throw CorrectionError.missingEvent }
            if let other = presses.firstIndex(where: { $0.response?.frame == to }),
                other != i, let previous = presses[other].input
            {
                presses[other] = try revise(presses[other], input: previous, response: nil)
            }
            loose.removeAll { $0.frame == to }
            if let old = presses[i].response, old.frame != to { loose.append(old) }
            presses[i] = try revise(presses[i], input: input, response: response)
        case .accept(let number, let frame, let resolvedInput, let resolvedResponse):
            let i = try index(number)
            let old = presses[i]
            guard case .rejected = old.outcome else { throw CorrectionError.missingEvent }
            // Replay the original event estimates, including a deliberate absence
            // of a Response. Only older histories need to consult the detector.
            if let resolvedInput {
                _ = try unique(.input, resolvedInput.frame)
                if let resolvedResponse { _ = try unique(.response, resolvedResponse.frame) }
                presses[i] = try revise(old, input: resolvedInput, response: resolvedResponse)
                break
            }
            let input: Event
            if let frame {
                input = try unique(.input, frame)
            } else if let crossing = trace.suggestedInput(for: old) {
                _ = try unique(.input, crossing.frame)
                input = crossing
            } else {
                throw CorrectionError.manualInput
            }
            let next = presses.dropFirst(i + 1).first?.lastFrameBeforePress ?? .infinity
            let end = min(input.time + 0.5, next)
            let used = Set(responses.map(\.frame))
            let rule = ResponseThreshold(settings: analysis.settings, regions: analysis.regions, revision: analysis.algorithmVersion)
            let start = trace.frame(atMeasurementTime: old.travel.lowerBound) + 1
            let limit = next.isFinite ? trace.frame(atMeasurementTime: next) + 1 : trace.points.count
            let threshold = Double(
                rule.forPress(in: start..<max(start, limit), after: old.travel.lowerBound, through: end) {
                    (trace.points[$0].stamp, Float(trace.points[$0].response))
                })
            var response: Event?
            for point in trace.points where point.stamp.measurementTime > old.travel.lowerBound {
                let index = point.stamp.number
                let event = try trace.event(index, algorithmVersion: analysis.algorithmVersion)
                if event.time > end + 1e-9 { break }
                guard point.response >= threshold, !used.contains(index) else { continue }
                if analysis.algorithmVersion >= 3, point.response < 2 * threshold {
                    guard index + 1 < trace.points.count, !trace.points[index + 1].stamp.gapBefore,
                        trace.points[index + 1].response >= threshold,
                        trace.points[index + 1].stamp.measurementTime <= next
                    else { continue }
                }
                response = event
                break
            }
            presses[i] = try revise(old, input: input, response: response)
            recorded = .accept(press: number, inputFrame: frame, resolvedInput: input, resolvedResponse: response)
        }
        presses.sort {
            ($0.input?.time ?? $0.travel.lowerBound) < ($1.input?.time ?? $1.travel.lowerBound)
        }
        // Inserting an Input can close an existing response window. Preserve
        // the displaced Response for pairing instead of losing the event.
        for i in presses.indices.dropLast() {
            let limit = presses[i + 1].lastFrameBeforePress
            guard let input = presses[i].input, let response = presses[i].response, response.time > limit else {
                continue
            }
            switch correction {
            case .add(.input, _), .move(_, .input, _), .accept:
                loose.append(response)
                presses[i] = try revise(presses[i], input: input, response: nil)
            default: throw CorrectionError.invalidPair
            }
        }
        copy.analysis.presses = presses
        copy.unpairedResponses = loose.isEmpty ? nil : loose
        copy.corrections.append(recorded)
        return copy
    }
}

/// The baseline can include edits made by an older app. Never invent an automatic
/// result for those runs. Each group represents one user action, including auto-pair.
struct CorrectionHistory: Codable, Equatable, Sendable {
    let presses: [Press]
    let loose: [Event]?
    let previous: [Correction]
    var groups: [[Correction]] = []
    var position = 0
}

extension TestRun {
    public var canUndo: Bool { (history?.position ?? 0) > 0 }
    public var canRedo: Bool { (history?.position ?? 0) < (history?.groups.count ?? 0) }

    public func recordingEdit(_ updated: Self) throws -> Self {
        guard id == updated.id, updated.corrections.starts(with: corrections),
            updated.corrections.count > corrections.count
        else { throw CorrectionError.missingEvent }
        var copy = updated
        var edits = history ?? CorrectionHistory(presses: analysis.presses, loose: unpairedResponses, previous: corrections)
        guard (0...edits.groups.count).contains(edits.position) else { throw CorrectionError.missingEvent }
        edits.groups = Array(edits.groups.prefix(edits.position))
        edits.groups.append(Array(updated.corrections.dropFirst(corrections.count)))
        edits.position += 1
        copy.history = edits
        return copy
    }

    public func restoringBaseline() -> Self {
        guard let history else { return self }
        var copy = self
        copy.analysis.presses = history.presses
        copy.unpairedResponses = history.loose
        copy.corrections = history.previous
        copy.history = nil
        return copy
    }

    public func changingHistory(redo: Bool, trace: ReviewTrace) throws -> Self {
        guard var edits = history, (0...edits.groups.count).contains(edits.position),
            redo ? canRedo : canUndo
        else { throw CorrectionError.missingEvent }
        edits.position += redo ? 1 : -1
        var copy = restoringBaseline()
        for i in 0..<edits.position {
            for j in edits.groups[i].indices {
                copy = try copy.applying(edits.groups[i][j], trace: trace)
                // Upgrade legacy accepts on the first successful replay.
                edits.groups[i][j] = copy.corrections[copy.corrections.count - 1]
            }
        }
        copy.history = edits
        return copy
    }
}
