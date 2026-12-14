import Foundation
import LagCaptureCore
import LagCaptureFixtures
import LagCaptureMedia
import Testing

@Test func scaledTimelineRetainsOriginalSeekTimes() throws {
    var clock = try FrameClock(nominalFPS: 30, timeScale: 1.0 / 8)
    let times = [120.0, 120.033, 120.069, 120.134]
    let stamps = try times.map { try clock.next(presentationTime: $0) }
    #expect(stamps.map(\.presentationTime) == times)
    #expect(stamps.map(\.number) == [0, 1, 2, 3])
    #expect(stamps.map(\.gapBefore) == [false, false, false, true])
    #expect(stamps[0].measurementTime == 0)
    #expect(abs(stamps[3].measurementTime - 0.134 / 8) < 1e-12)
    #expect(clock.framePeriod == 1.0 / 240)
    #expect(throws: FrameClock.InvalidTiming.self) { try clock.next(presentationTime: 120) }
    #expect(throws: FrameClock.InvalidTiming.self) { try FrameClock(nominalFPS: 30, timeScale: 0) }
}

@Test func continuousMotionPrecedesSampling() async throws {
    let slow = Scenario(fps: 60, seed: 11)
    let fast = Scenario(fps: 240, seed: 11)
    #expect(slow.presses.map(\.inputEvent) == fast.presses.map(\.inputEvent))
    #expect(slow.presses[0].inputEvent != Scenario(fps: 60, seed: 12).presses[0].inputEvent)
    let event = slow.presses[0]
    #expect(abs(event.responseEvent - event.inputEvent - 0.037) < 1e-12)
    var rest = [UInt8]()
    var responseFrame: Int?
    for try await frame in try SyntheticFrames(slow) {
        if frame.stamp.number == 0 { rest = frame.input }
        if frame.stamp.number == 90 {
            #expect(rest != frame.input)
            #expect(rest.filter { $0 == 235 }.count == frame.input.filter { $0 == 235 }.count)
        }
        if frame.response[0] == 235 && responseFrame == nil { responseFrame = frame.stamp.number }
    }
    #expect(responseFrame == Int(ceil(event.responseEvent * 60)))
}

private func transitions<S: FrameSource>(_ frames: S, slow: Bool = false) async throws -> [FrameStamp] {
    var result: [FrameStamp] = []
    var crossed = false
    var white = false
    let region = frames.regions.input
    for try await frame in frames {
        if slow && frame.stamp.number.isMultiple(of: 30) { try await Task.sleep(for: .milliseconds(1)) }
        // Probe just inside the halfway mark. A compressed white pixel need not be exactly 235.
        let input = frame.input[region.width * (region.height / 2) + region.width / 2 - 1] > 128
        let response = frame.response[frame.response.count / 2] > 128
        if input && !crossed { result.append(frame.stamp) }
        if response && !white { result.append(frame.stamp) }
        crossed = input
        white = response
    }
    return result
}

@Test(arguments: [60, 120, 240])
func calibrationMatchesDisplayRefreshes(fps: Int) async throws {
    let scenario = Scenario(fps: fps, seed: 0, pattern: CalibrationPattern())
    let source = try SyntheticFrames(scenario)
    let events = try await transitions(source)
    // 60 refreshes at rest, then the third of six steps crosses 50%. Response follows three ticks later.
    #expect(events.map(\.number) == [62, 65, 182, 185].map { $0 * (fps / 60) })
    #expect(events.map(\.measurementTime) == scenario.presses.flatMap { [$0.inputEvent, $0.responseEvent] })
    #expect(scenario.expectedLatency == 0.05)
    let slower = try await transitions(source, slow: true)
    #expect(slower == events)
}

@Test func decodedCalibrationMatchesOriginalFrames() async throws {
    let scenario = Scenario(fps: 120, seed: 0, pattern: CalibrationPattern())
    let url = URL.temporaryDirectory.appending(path: "\(UUID()).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await FixtureWriter.write(scenario, to: url)
    let decoded = try RecordingFrames(url: url, regions: scenario.regions, nominalFPS: 120)
    let events = try await transitions(decoded)
    #expect(events.map(\.number) == [124, 130, 364, 370])
    #expect(events.map(\.measurementTime) == scenario.presses.flatMap { [$0.inputEvent, $0.responseEvent] })
    let invalid = FrameRegions(input: .init(x: 500, y: 120, width: 20, height: 40), response: scenario.regions.response)
    var frames = try RecordingFrames(url: url, regions: invalid, nominalFPS: 120).makeAsyncIterator()
    await #expect(throws: DiagnosticError.self) { try await frames.next() }
}

@Test func offsetPatternWithCustomCrossing() async throws {
    let pattern = CalibrationPattern(
        refreshHz: 120, travelFrames: 8, crossingPercent: 90, delayFrames: 2, position: .higher)
    let scenario = Scenario(fps: 240, seed: 0, pattern: pattern)
    #expect(scenario.regions.input.y > scenario.regions.response.y)
    #expect(scenario.presses[0].inputEvent == 127.0 / 120)
    var firstWhite: Int?
    for try await frame in try SyntheticFrames(scenario) {
        if frame.response[0] == 235 {
            firstWhite = frame.stamp.number
            break
        }
    }
    #expect(firstWhite == 258)
}

@Test func calibrationReservesMinimumHold() {
    for (hz, limit) in [(60, 55), (120, 109), (75, 68)] {
        #expect(CalibrationPattern.maximumTravelFrames(refreshHz: hz, delayFrames: 0) == limit)
        let pattern = CalibrationPattern(refreshHz: hz, travelFrames: limit, delayFrames: 0)
        let scenario = Scenario(fps: 240, seed: 1, pattern: pattern)
        for press in scenario.presses {
            #expect(press.release - press.holdStart + 1e-9 >= DetectionSettings().minimumHold)
        }
    }
    #expect(CalibrationPattern.maximumTravelFrames(refreshHz: 60, delayFrames: 12) == 48)
}
