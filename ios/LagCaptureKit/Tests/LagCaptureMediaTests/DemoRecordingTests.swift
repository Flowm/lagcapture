import Foundation
import LagCaptureCore
import LagCaptureMedia
import Testing

// Exercise the demo and comparison fixture, including HEVC compression. A bright
// key returning to rest used to be mistaken for the monitor flashing.
@Test(arguments: DemoRecording.allCases)
func bundledDemoTiming(demo: DemoRecording) async throws {
    var ios = URL(filePath: #filePath)
    for _ in 0..<4 { ios.deleteLastPathComponent() }
    let movie = ios.appending(path: "LagCapture/Resources/\(demo.resource).mov")
    let info = try await Replay.info(for: movie, source: .file)
    #expect(info.fps == 240)
    let found = try #require(try await Replay.discoverRegions(movie))
    #expect(found.input.x + found.input.width < info.width / 2)
    #expect(found.response.x > info.width / 2)

    let expected = demo == .standard ? 0.060 : 0.030
    for regions in [DemoRecording.regions, found] {
        let analysis = try await Replay.analyze(
            movie, nominalFPS: info.fps, regions: regions,
            settings: DemoRecording.settings, frameHeight: info.height)
        #expect(analysis.presses.count == 12)
        #expect(analysis.summary.measurements == 12)
        #expect(analysis.summary.flagged == 0)
        if demo == .gameMode && regions == DemoRecording.regions {
            // The tutorial steps through these frames of the first press.
            let first = try #require(analysis.presses.first)
            #expect(first.input?.frame == 126)
            #expect(first.response?.frame == 134)
        }
        let check = try #require(analysis.initialCheck)
        #expect(check.warnings.isEmpty, "\(regions)")
        #expect(!analysis.unstableResponse)
        let median = try #require(analysis.summary.statistics?.median)
        #expect(abs(median - expected) < 1 / info.fps)
    }
}
