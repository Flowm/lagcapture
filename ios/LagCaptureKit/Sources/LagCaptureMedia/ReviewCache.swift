import CoreGraphics
import Foundation
import LagCaptureCore

actor FrameCache {
    private let images = NSCache<NSNumber, CGImage>()

    init() {
        images.totalCostLimit = 32 * 1024 * 1024
        images.countLimit = 8
    }

    func get(_ index: Int) -> CGImage? { images.object(forKey: NSNumber(value: index)) }

    func put(_ image: CGImage, at index: Int) {
        let bytes = image.bytesPerRow * image.height
        guard bytes <= images.totalCostLimit else { return }
        images.setObject(image, forKey: NSNumber(value: index), cost: bytes)
    }
}

/// Disposable scalars only. A cache miss or a write failure must never prevent review.
struct TraceCache: Codable {
    let revision: Int
    let fps: Double
    let size: Int
    let modified: Date
    let trace: ReviewTrace

    static func location(_ url: URL) -> URL {
        URL.cachesDirectory.appending(path: "LagCaptureSignals", directoryHint: .isDirectory)
            .appending(path: url.deletingLastPathComponent().lastPathComponent + ".plist")
    }

    @concurrent static func load(url: URL, analysis: Analysis, fps: Double) async throws -> ReviewTrace {
        let file = location(url)
        let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let current = analysis.algorithmVersion == Analysis.currentVersion
        if current, let data = try? Data(contentsOf: file),
            let cache = try? PropertyListDecoder().decode(Self.self, from: data),
            cache.revision == Analysis.currentVersion, cache.fps == fps,
            cache.size == attributes.fileSize, cache.modified == attributes.contentModificationDate,
            cache.trace.matches(analysis)
        {
            try Task.checkCancellation()
            return cache.trace
        }
        let frames = try RecordingFrames(
            url: url, regions: analysis.regions, nominalFPS: fps,
            timeScale: analysis.settings.timeScale, needsBackground: analysis.settings.flickerCompensation)
        // Undo histories first shipped with revision 3. Older runs could
        // also be edited in that release, using its crossing detector.
        let trace = try await ReviewTrace.read(
            frames, settings: analysis.settings, revision: max(3, analysis.algorithmVersion))
        guard trace.matches(analysis) else {
            throw DiagnosticError.unavailable("The movie no longer matches this Analysis.")
        }
        try Task.checkCancellation()
        if current, let size = attributes.fileSize, let modified = attributes.contentModificationDate {
            let cache = Self(revision: Analysis.currentVersion, fps: fps, size: size, modified: modified, trace: trace)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? PropertyListEncoder().encode(cache).write(to: file, options: .atomic)
        }
        return trace
    }
}
