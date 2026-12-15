import Foundation
import LagCaptureCore
import LagCaptureFixtures
import LagCaptureMedia
import Testing

@Test(arguments: [60, 120, 240])
func discoverCalibrationAtDifferentRates(fps: Int) async throws {
    let source = Scenario(fps: fps, seed: 1, pattern: CalibrationPattern(position: .higher))
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let store = RunStore(root: root)
    defer { try? FileManager.default.removeItem(at: root) }
    let draft = try await store.begin()
    try await FixtureWriter.write(source, to: draft.movie)
    let found = try #require(try await Replay.discoverRegions(draft.movie, from: 0.25))
    // Progress requires the full bar, including its last step.
    #expect(found.input.x == source.regions.input.x)
    #expect(found.input.width == source.regions.input.width)
    #expect(found.response.y >= source.regions.response.y)
    #expect(found.response.y + found.response.height <= source.regions.response.y + source.regions.response.height)
    var settings = DetectionSettings()
    settings.actuationPoint = source.actuationPoint
    let report = try await Replay.analyze(draft.movie, nominalFPS: Double(fps), regions: found, settings: settings)
    #expect(report.summary.measurements == 2)
    #expect(abs(try #require(report.summary.statistics?.median) - 0.05) < 0.0001)
    let info = try await Replay.info(for: draft.movie, source: .file)
    let saved = try await store.commit(draft, recording: info, details: RunDetails(), analysis: report, appVersion: "1")
    #expect(saved.regions.map(\.placement) == [.automatic, .automatic])
    #expect(try await store.library().first?.run.analysis.regions == found)
    #expect(try await Replay.discoverRegions(try await store.movie(for: saved), from: 2.5) == nil)
}

@Test func requireTwoIndependentChanges() throws {
    for mode in ["static", "ambient", "screen only", "single", "together", "ambiguous", "pair"] {
        var scan = RegionDiscovery(width: 80, height: 48)
        for t in 0..<240 {
            let tick = t % 120
            var luma = [UInt8](repeating: 25, count: 96 * 48)
            if mode != "static", mode != "single" || t < 120 {
                for y in 0..<48 {
                    for x in 0..<80 {
                        let candidate = (12..<19).contains(x) || (mode == "ambiguous" && (28..<35).contains(x))
                        let key = candidate && (15..<26).contains(y)
                        let screen = (53..<61).contains(x) && (6..<14).contains(y)
                        if key && mode != "screen only" && mode != "ambient"
                            && ((mode == "together" ? 51 : 45)..<100).contains(tick)
                        {
                            luma[y * 96 + x] = 146
                        }
                        if (mode == "ambient" || screen) && (51..<100).contains(tick) {
                            luma[y * 96 + x] = 222
                        }
                    }
                }
            }
            luma.withUnsafeBytes {
                scan.sample($0.baseAddress!, stride: 96, time: Double(t) / 60, width: 80, height: 48)
            }
        }
        let early = try scan.discover(early: true)
        let found = try scan.discover()
        if mode == "ambiguous" {
            #expect(early == nil)
            #expect(found != nil)
        } else if mode == "pair" {
            let pair = try #require(found)
            #expect(early == pair)
            #expect((12..<19).contains(pair.input.x))
            #expect((53..<61).contains(pair.response.x))
            #expect(pair.response.threshold(6) > 20)
        } else {
            #expect(early == nil, "Premature match for \(mode)")
            #expect(found == nil, "Unexpected pair for \(mode)")
        }
    }
}

@Test func earlyDiscoveryRequiresMoreEvidenceForMotionAndSmallFlashes() throws {
    for mode in ["stable", "small flash", "moving edge"] {
        var scan = RegionDiscovery(width: 80, height: 48)
        for press in 0..<4 {
            for tick in 0..<75 {
                var plane = [UInt8](repeating: 130, count: 80 * 48)
                // A key darkens before the screen flash, then lifts gradually
                // so its release doesn't look like another bright step.
                if tick >= 45 {
                    let travel = min(10, 75 - tick)
                    let depth = mode == "moving edge" && press >= 2 ? 3 : 10
                    for y in 12..<17 {
                        for x in 10..<15 { plane[y * 80 + x] = UInt8(130 - travel * depth) }
                        // On press three another edge becomes the better candidate.
                        if mode == "moving edge" {
                            for x in 24..<29 { plane[y * 80 + x] = UInt8(130 - travel * (press >= 2 ? 12 : 7)) }
                        }
                    }
                }
                if (48..<72).contains(tick) {
                    let size = mode == "small flash" ? 4 : 12
                    for y in 5..<(5 + size) {
                        for x in 46..<(46 + size) { plane[y * 80 + x] = 235 }
                    }
                }
                plane.withUnsafeBytes {
                    scan.sample(
                        $0.baseAddress!, stride: 80, time: Double(press * 75 + tick) / 60,
                        width: 80, height: 48)
                }
            }
            let early = try scan.discover(early: true)
            let full = try scan.discover()
            let ready = mode == "stable" ? press >= 2 : mode == "moving edge" && press == 3
            #expect((early != nil) == ready, "\(mode), press \(press + 1)")
            #expect((full != nil) == (press >= 1))
            if let full {
                #expect(full.input.x == (mode == "moving edge" && press >= 2 ? 24 : 10))
                #expect(full.response.x >= 46)
            }
            if let early { #expect(early == full) }
        }
    }
}

@Test func driftDuringHoldAndPartialReleaseDoNotInvertTheNextPress() async throws {
    let frames = try SequenceFrames(
        end: 410, response: { $0 % 200 >= 65 ? 200 : 0 },
        input: { t in
            switch t % 200 {
            case 50..<80: 100
            case 80..<150: 78
            case 150: 5
            default: 0
            }
        })
    let report = try await Analysis.run(frames)
    #expect(report.presses.map { $0.input?.frame } == [50, 250])
    #expect(report.presses.map { $0.response?.frame } == [65, 265])
}

private let recordings = ProcessInfo.processInfo.environment["LAGCAPTURE_REFERENCE_DIR"]

/// Approximate rising edges read from independent 60 Hz samples of the display.
/// They check which flashes were paired, not the physical actuation timestamp.
/// Keep the original, private phone videos outside the repository.
@Test(.enabled(if: recordings != nil, "Set LAGCAPTURE_REFERENCE_DIR to the six reference movies"))
func recordedRegionDiscovery() async throws {
    let directory = URL(filePath: try #require(recordings))
    let cases: [(String, Double, [Double])] = [
        // The last Hold is cut off.
        (
            "0c0f104b", 0.5,
            [
                0.53, 2.53, 4.53, 6.53, 8.53, 10.53, 12.53, 14.53, 16.53, 18.28, 20.28, 22.28,
                24.30, 26.28, 28.30, 30.30, 32.30, 34.30,
            ]
        ),
        (
            "42473154", 0.9,
            [
                1.82, 3.38, 5.33, 7.35, 9.20, 11.02, 12.85, 14.77, 16.90, 18.67, 20.43, 22.42,
                24.35, 26.30, 28.15, 29.87, 31.75,
            ]
        ),
        (
            "53656ecd", 0.5,
            [
                1.62, 3.35, 5.05, 6.78, 8.55, 10.68, 12.95, 14.92, 16.92, 18.88, 20.87, 22.77,
                24.92, 26.85, 28.93, 30.88, 32.87, 34.75, 36.65, 38.77,
            ]
        ),
        // The first Press starts before the minimum Rest.
        (
            "8b96cfd5", 0.5,
            [
                2.22, 4.22, 6.22, 8.22, 10.22, 12.23, 14.23, 16.23, 18.23, 20.23, 22.23, 24.23,
                26.23, 28.23, 30.23, 32.25, 34.25, 36.25, 38.25, 40.27,
            ]
        ),
        (
            "408246c1", 0.5,
            [
                1.80, 3.60, 5.28, 7.25, 9.30, 10.98, 12.77, 14.50, 16.57, 19.00, 21.20, 23.27,
                25.32, 27.35, 29.33, 31.30, 33.18, 34.90, 36.50, 38.40, 40.17,
            ]
        ),
        // Short Rest before the second tap.
        (
            "video", 0.9,
            [
                0.82, 2.10, 2.77, 3.37, 4.00, 4.57, 5.23, 5.87, 6.52, 7.20,
                7.85, 8.48, 9.15, 9.73, 10.35, 11.03, 11.63, 12.27, 12.90,
            ]
        ),
    ]
    for (name, point, expected) in cases {
        let url = try referenceMovie(in: directory, id: name)
        let found = try #require(try await Replay.discoverRegions(url), "No pair in \(name)")
        var settings = DetectionSettings()
        settings.actuationPoint = point
        let result = try await Replay.analyze(url, nominalFPS: 240, regions: found, settings: settings)
        let times = result.presses.compactMap { press -> Double? in
            guard case .measurement = press.outcome else { return nil }
            return press.response?.time
        }
        #expect(times.count == expected.count, "\(name)")
        #expect(result.summary.early + result.summary.missed == 0, "\(name)")
        for (observed, target) in zip(times, expected) {
            #expect(abs(observed - target) < 0.035, "\(name) near \(target) s")
        }
        print("\(name): \(times.count) measured, \(result.summary.flagged) flagged, \(result.summary.rejected) rejected")
    }
}
