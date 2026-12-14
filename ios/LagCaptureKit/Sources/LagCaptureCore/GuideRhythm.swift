/// Each cycle starts released so the detector can establish a resting baseline.
public struct GuideRhythm: Sendable {
    private let rest: Duration
    private let hold: Duration

    public init(settings: DetectionSettings) {
        // Leave time for travel and small variations in the user's response.
        let margin = min(0.1, (settings.maximumHold - settings.minimumHold) / 2)
        let target = max(0.5, settings.minimumHold + margin)
        // Saved limits are Doubles. Keep even extreme values representable
        // when adding the two intervals to a clock instant.
        let limit = Double(Int64.max / 4)
        hold = .seconds(min(target, settings.maximumHold - margin, limit))
        rest = .seconds(min(max(0.75, settings.minimumRest + 0.2), limit))
    }

    /// Anchor deadlines to the take, skipping missed cues after a late wakeup.
    public func cue(at elapsed: Duration) -> (press: Bool, next: Duration) {
        let cycle = rest + hold
        let start = cycle * Int(elapsed / cycle)
        let press = elapsed >= start + rest
        return (press, start + (press ? cycle : rest))
    }
}
