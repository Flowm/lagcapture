#if DEBUG
    import Foundation
    import LagCaptureCore
    import LagCaptureMedia

    /// The simulator plays the calibration movie into the preview queue in real time.
    /// Stop always hands the complete source movie to Replay, even if preview fell behind.
    final class FixtureCamera {
        let url: URL
        let format = CaptureFormat(width: 512, height: 288, fps: 240)
        // The format-menu test exercises the real setup flow with a still
        // preview. Recording tests always use the source movie's native format.
        let previewOnly = UserDefaults.standard.bool(forKey: "LAGCAPTURE_UI_TEST_FORMATS")
        var formats: [CaptureFormat] { previewOnly ? CaptureFormat.supported { _ in true } : [format] }

        private var feed: LiveFeed?
        private var playback: Task<Void, Error>?
        private var stopped = false

        init?() {
            guard let movie = Bundle.main.url(forResource: "UITestCalibration", withExtension: "mov") else {
                return nil
            }
            url = movie
        }

        func lock() async throws -> CameraLock {
            if UserDefaults.standard.bool(forKey: "LAGCAPTURE_UI_TEST_FAIL_LOCK") {
                throw DiagnosticError.unavailable("Camera lock failed.")
            }
            if UserDefaults.standard.bool(forKey: "LAGCAPTURE_UI_TEST_SLOW_LOCK") {
                try await Task.sleep(for: .seconds(5))
            }
            return CameraLock(
                exposureSeconds: 0.001, iso: 100, lensPosition: 0.5,
                redGain: 1.5, greenGain: 1, blueGain: 1.2)
        }

        func monitor(_ next: LiveFeed) {
            guard !previewOnly else {
                next.finish()
                return
            }
            stopped = false
            playback?.cancel()
            feed = next
            playback = Task {
                let frames = try RecordingFrames(
                    url: url, regions: next.regions, nominalFPS: 240, needsBackground: next.needsBackground)
                for try await sample in frames {
                    if sample.stamp.measurementTime > 0.6 { break }
                    next.send(
                        .init(
                            time: sample.stamp.measurementTime, input: sample.input,
                            response: sample.response, recording: false, background: sample.background))
                    try await Task.sleep(for: .milliseconds(4))
                }
            }
        }

        func record(to destination: URL, tick: @escaping (Double) -> Void) async throws {
            guard let feed else { throw AnalysisError.emptyRecording }
            playback?.cancel()
            defer { feed.finish() }
            try FileManager.default.copyItem(at: url, to: destination)
            guard !stopped else { return }
            playback = Task {
                let frames = try RecordingFrames(
                    url: url, regions: feed.regions, nominalFPS: 240, needsBackground: feed.needsBackground)
                let start = ContinuousClock.now
                for try await sample in frames {
                    let t = sample.stamp.measurementTime
                    try await Task.sleep(until: start + .seconds(t), clock: .continuous)
                    feed.send(
                        .init(
                            time: t + 1, input: sample.input, response: sample.response, recording: true,
                            background: sample.background))
                    if sample.stamp.number.isMultiple(of: 24) { tick(t) }
                }
                while !Task.isCancelled { try await Task.sleep(for: .seconds(1)) }
            }
            do { try await playback?.value } catch is CancellationError {}
        }

        func stop() {
            stopped = true
            playback?.cancel()
        }
    }
#endif
