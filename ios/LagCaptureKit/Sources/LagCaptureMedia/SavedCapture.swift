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
        let next = Self(
            url: url, date: date, device: device, capture: updated,
            regions: regions, settings: settings, details: details)
        try next.checkpoint()
        return next
    }

    public func removeTemporaryFiles() throws {
        let files = FileManager.default
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
        if files.fileExists(atPath: manifest.path) { try files.removeItem(at: manifest) }
    }

    /// Call only after the writer has stopped. A finalized partial movie
    /// can still be recovered even when the recording stream threw.
    public func finishInterrupted(setup: SetupCheck?, metrics: CaptureMetrics?) throws {
        if try hasMovie(removingEmptyTake: true) {
            _ = try checkpoint(setup: setup, metrics: metrics, incomplete: true)
        }
    }

    private func hasMovie(removingEmptyTake: Bool) throws -> Bool {
        let files = FileManager.default
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, let size = values.fileSize else { return false }
            if size > 0 { return true }
            if removingEmptyTake { try files.removeItem(at: url) }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            // The writer may have cancelled before creating a movie.
        }
        if removingEmptyTake { try files.removeItem(at: manifest) }
        return false
    }

    // Documents can move between installs. Never read or delete a path supplied by JSON.
    // Only the launch scan can safely discard empty takes left by a terminated writer.
    public static func pending(in directory: URL, atLaunch: Bool = false) throws -> [SavedCapture] {
        let files = FileManager.default
        guard files.fileExists(atPath: directory.path) else { return [] }
        let items = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var captures = [SavedCapture]()
        for manifest in items where manifest.lastPathComponent.hasPrefix("Camera-") && manifest.pathExtension == "json" {
            let name = manifest.deletingPathExtension().lastPathComponent
            let movie = manifest.deletingPathExtension().appendingPathExtension("mov")
            guard UUID(uuidString: String(name.dropFirst(7))) != nil,
                (try? manifest.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                let bytes = try? Data(contentsOf: manifest),
                let saved = try? JSONDecoder().decode(Self.self, from: bytes),
                saved.url.lastPathComponent == movie.lastPathComponent
            else { continue }
            let local = Self(
                url: movie, date: saved.date, device: saved.device, capture: saved.capture,
                regions: saved.regions, settings: saved.settings, details: saved.details)
            // An inaccessible take must not hide other recoverable recordings.
            let cleanUp = atLaunch && saved.capture.incomplete == true
            if (try? local.hasMovie(removingEmptyTake: cleanUp)) == true {
                captures.append(local)
            }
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
