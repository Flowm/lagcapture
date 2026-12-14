import LagCaptureCore
import LagCaptureFixtures
import Testing

@Test(arguments: [0, 1, 5, 1200, 12_000])
func centeredTimeline(last: Int) async throws {
    let trace = try await ReviewTrace.read(SequenceFrames(end: last), settings: DetectionSettings())
    let start = ReviewTimeline(trace: trace, center: 0, zoom: 0.5)
    #expect(start.zoom == 1)
    #expect(start.position(of: 0) == 0.5)
    #expect(start.dragged(by: 1).nearestFrame == 0)
    let end = start.dragged(by: -2)
    #expect(end.nearestFrame == last)
    #expect(end.position(of: end.duration) == 0.5)
    #expect(end.dragged(by: 1).nearestFrame == 0)
    #expect(start.drawingRange.lowerBound == 0)
    #expect(end.drawingRange.upperBound == last)
    if last == 1 {
        let detail = ReviewTimeline(trace: trace, center: 0, zoom: 100)
        #expect(detail.dragged(by: -0.8).nearestFrame == 1)
    }
    guard last >= 12 else { return }

    let halfway = start.dragged(by: -0.5)
    #expect(halfway.nearestFrame == last / 2)
    let detail = ReviewTimeline(trace: trace, center: halfway.center, zoom: 1e6)
    #expect(detail.nearestFrame == halfway.nearestFrame)
    #expect(detail.drawingRange.count <= 9)
    #expect(detail.dragged(by: -0.15).nearestFrame == last / 2 + 1)
    #expect(detail.dragged(by: 0.15).nearestFrame == last / 2 - 1)
    #expect(detail.dragged(by: -0.05).dragged(by: -0.05).nearestFrame == last / 2 + 1)
}

@Test func timelineUsesMeasuredTimesAcrossGaps() async throws {
    let trace = try await ReviewTrace.read(SequenceFrames(end: 100, gaps: [49, 50, 51]), settings: DetectionSettings())
    let start = ReviewTimeline(trace: trace, center: 0, zoom: 1)
    #expect(start.dragged(by: -0.499).nearestFrame == 48)
    #expect(start.dragged(by: -0.501).nearestFrame == 49)
}
