import LagCaptureCore
import Testing

@Test func guideStartsReleasedAndKeepsTime() {
    let guide = GuideRhythm(settings: .init())
    #expect(guide.cue(at: .zero) == (false, .milliseconds(750)))
    #expect(guide.cue(at: .milliseconds(749)) == (false, .milliseconds(750)))
    #expect(guide.cue(at: .milliseconds(750)) == (true, .milliseconds(1250)))
    #expect(guide.cue(at: .milliseconds(1250)) == (false, .seconds(2)))
    #expect(guide.cue(at: .milliseconds(50_800)) == (true, .milliseconds(51_250)))
}

@Test func guideRespectsCustomRestAndHoldLimits() {
    var settings = DetectionSettings()
    settings.minimumRest = 1.3
    settings.minimumHold = 0.9
    let slower = GuideRhythm(settings: settings)
    #expect(slower.cue(at: .zero) == (false, .milliseconds(1500)))
    #expect(slower.cue(at: .milliseconds(1500)) == (true, .milliseconds(2500)))

    settings.minimumHold = 0.25
    settings.maximumHold = 0.375
    let shorter = GuideRhythm(settings: settings)
    #expect(shorter.cue(at: .milliseconds(1500)) == (true, .microseconds(1_812_500)))

    settings.minimumHold = settings.maximumHold
    let fixed = GuideRhythm(settings: settings)
    #expect(fixed.cue(at: .milliseconds(1500)) == (true, .milliseconds(1875)))
}

@Test func guideHandlesLargeSavedLimits() {
    var settings = DetectionSettings()
    settings.minimumRest = .greatestFiniteMagnitude
    settings.minimumHold = .greatestFiniteMagnitude
    settings.maximumHold = .greatestFiniteMagnitude
    let guide = GuideRhythm(settings: settings)
    let first = guide.cue(at: .zero)
    #expect(!first.press && first.next > .seconds(1))
    #expect(guide.cue(at: first.next).next > first.next)
}
