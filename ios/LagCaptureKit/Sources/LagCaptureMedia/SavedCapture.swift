import Foundation
import LagCaptureCore

public struct SavedCapture: Sendable {
    public let url: URL
    public let date: Date
    public let device: String
    public let capture: LiveCapture
    public let regions: FrameRegions
    public let settings: DetectionSettings
    public let details: RunDetails

    public init(
        url: URL, date: Date, device: String, capture: LiveCapture, regions: FrameRegions,
        settings: DetectionSettings, details: RunDetails
    ) {
        self.url = url
        self.date = date
        self.device = device
        self.capture = capture
        self.regions = regions
        self.settings = settings
        self.details = details
    }

    /// Keep the camera movie available for retry. The caller owns it until a complete run exists.
    public func analyze(in store: RunStore, appVersion: String) async throws -> TestRun {
        let draft = try await store.begin()
        do {
            try await store.copy(url, into: draft)
            let info = try await Replay.info(
                for: draft.movie, source: .liveCamera,
                originalDate: date, device: device, liveCapture: capture)
            let analysis = try await Replay.analyze(
                draft.movie, nominalFPS: info.fps,
                regions: regions, settings: settings)
            return try await store.commit(
                draft, recording: info, details: details,
                analysis: analysis, appVersion: appVersion)
        } catch {
            try await store.discard(draft)
            throw error
        }
    }
}
