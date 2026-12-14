import Foundation
import LagCaptureCore

public struct SavedCapture: Sendable, Codable {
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

    private var manifest: URL { url.deletingPathExtension().appendingPathExtension("json") }

    public func checkpoint() throws {
        try JSONEncoder().encode(self).write(to: manifest, options: .atomic)
    }

    /// Keep the identity and settings from the start of this take, even if
    /// the Setup Check finishes after the first frame has been written.
    public func checkpoint(setup: SetupCheck?, metrics: CaptureMetrics?, incomplete: Bool) throws -> Self {
        var updated = LiveCapture(
            format: capture.format, lock: capture.lock, setup: setup ?? capture.setup,
            cameraDrops: metrics?.cameraDrops ?? capture.cameraDrops,
            writerStalls: metrics?.writerStalls ?? capture.writerStalls,
            previewDrops: metrics?.previewDrops ?? capture.previewDrops,
            maxCallbackMS: metrics?.maxCallbackMS ?? capture.maxCallbackMS)
        if incomplete { updated.incomplete = true }
        let next = Self(url: url, date: date, device: device, capture: updated,
            regions: regions, settings: settings, details: details)
        try next.checkpoint()
        return next
    }

    public func removeTemporaryFiles() throws {
        let files = FileManager.default
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
        if files.fileExists(atPath: manifest.path) { try files.removeItem(at: manifest) }
    }

    // Documents can move between installs. Never read or delete a path supplied by JSON.
    public static func pending(in directory: URL) throws -> [SavedCapture] {
        let files = FileManager.default
        guard files.fileExists(atPath: directory.path) else { return [] }
        let items = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var captures = [SavedCapture]()
        for movie in items where movie.lastPathComponent.hasPrefix("Camera-") && movie.pathExtension == "mov" {
            let name = movie.deletingPathExtension().lastPathComponent
            let manifest = movie.deletingPathExtension().appendingPathExtension("json")
            guard UUID(uuidString: String(name.dropFirst(7))) != nil,
                let values = try? movie.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                values.isRegularFile == true, (values.fileSize ?? 0) > 0,
                (try? manifest.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                let bytes = try? Data(contentsOf: manifest),
                let saved = try? JSONDecoder().decode(Self.self, from: bytes),
                saved.url.lastPathComponent == movie.lastPathComponent else { continue }
            captures.append(Self(
                url: movie, date: saved.date, device: saved.device, capture: saved.capture,
                regions: saved.regions, settings: saved.settings, details: saved.details))
        }
        return captures.sorted { $0.date > $1.date }
    }

    /// Keep the camera movie available for retry. The caller owns it until a complete run exists.
    public func analyze(in store: RunStore, appVersion: String, progress: (@Sendable (Double) -> Void)? = nil) async throws -> TestRun {
        let draft = try await store.begin(at: date)
        do {
            try await store.copy(url, into: draft)
            let info = try await Replay.info(
                for: draft.movie, source: .liveCamera,
                originalDate: date, device: device, liveCapture: capture)
            let analysis = try await Replay.analyze(
                draft.movie, nominalFPS: info.fps,
                regions: regions, settings: settings, progress: { progress?($0 / info.duration) })
            return try await store.commit(
                draft, recording: info, details: details,
                analysis: analysis, appVersion: appVersion)
        } catch {
            try await store.discard(draft)
            throw error
        }
    }
}
