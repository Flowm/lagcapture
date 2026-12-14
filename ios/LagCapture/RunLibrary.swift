import LagCaptureCore
import LagCaptureMedia
import SwiftUI

enum Route: Hashable {
    case editor
    case review(String)
    case player(String, press: Int? = nil)
    case compare([String])
    case live, diagnostics
}

enum ImportSource {
    case file(URL)
    case photos(String)
    case demo(URL)
}

@Observable
final class ReplaySession {
    let draft: RunDraft
    let info: RecordingInfo
    var regions: FrameRegions
    var settings = DetectionSettings()
    var details = RunDetails()
    var slowMotionHint: SlowMotionHint?
    var originalAnalysis: Analysis?

    init(draft: RunDraft, info: RecordingInfo) {
        self.draft = draft
        self.info = info
        self.regions = VideoGeometry.importRegions(
            size: CGSize(width: info.width, height: info.height), orientation: info.transform)
    }

}

@Observable
final class RunLibrary {
    let store: RunStore
    let captureDirectory: URL
    private(set) var pending: [SavedCapture] = []
    private(set) var unreadable: [String] = []
    var entries: [LibraryEntry] = []
    var path: [Route] = []
    var editor: ReplaySession?
    var problem: String?
    enum Activity: String {
        case preparing = "Preparing video…"
        case analyzing = "Analyzing Recording…"
        case cancelling = "Cancelling…"
        case deleting = "Deleting…"
    }
    private(set) var activity: Activity?
    private(set) var progress: Double?
    private var progressID: UUID?
    var ready = false
    private var work: Task<Void, Never>?

    init() {
        var directory = URL.documentsDirectory
        #if DEBUG
            if let testID = Self.testID {
                directory = URL.applicationSupportDirectory.appending(path: "Tests-\(testID.uuidString)")
            }
        #endif
        captureDirectory = directory
        store = RunStore(root: directory.appending(path: "Runs", directoryHint: .isDirectory))
    }

    #if DEBUG
        static var testID: UUID? {
            UserDefaults.standard.string(forKey: "LAGCAPTURE_UI_TEST_ID").flatMap(UUID.init(uuidString:))
        }
    #endif

    private func refreshLibrary() async throws {
        (entries, unreadable) = try await store.scanLibrary()
    }

    func launch() async {
        guard !ready else { return }
        do {
            try await store.clearInterruptedImports()
            try await refreshLibrary()
            pending = try SavedCapture.pending(in: captureDirectory, atLaunch: true)
        } catch { problem = error.localizedDescription }
        ready = true
    }

    private func perform(_ activity: Activity, _ operation: @escaping () async throws -> Void) {
        guard work == nil else { return }
        self.activity = activity
        work = Task {
            defer {
                self.progressID = nil
                self.progress = nil
                self.activity = nil
                work = nil
            }
            do { try await operation() } catch is CancellationError {} catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    func cancelTask() {
        activity = .cancelling
        work?.cancel()
    }

    func start(_ source: ImportSource) {
        perform(.preparing) { [self] in
            let draft = try await store.begin()
            do {
                var date: Date?
                let timing: TimingSource
                var title = ""
                switch source {
                case .file(let url):
                    try await store.copy(url, into: draft)
                    timing = .file
                    title = url.deletingPathExtension().lastPathComponent
                case .demo(let url):
                    try await store.copy(url, into: draft)
                    timing = .file
                    title = "Demo · 50 ms"
                case .photos(let id):
                    date = try await PhotoRecording.copyOriginal(identifier: id, to: draft.movie)
                    timing = .photosResource
                }
                try Task.checkCancellation()
                let info = try await Replay.info(for: draft.movie, source: timing, originalDate: date)
                try Task.checkCancellation()
                let session = ReplaySession(draft: draft, info: info)
                session.details.title = title
                if case .demo = source {
                    session.details.isDemo = true
                    session.details.expectedLatency = 0.05
                    session.settings.actuationPoint = 0.5
                    session.regions = FrameRegions(
                        input: FrameRegion(x: 32, y: 120, width: 192, height: 48),
                        response: FrameRegion(x: 288, y: 120, width: 192, height: 48))
                }
                editor = session
                path = [.editor]
            } catch {
                try await store.discard(draft)
                throw error
            }
        }
    }

    func discard() {
        guard let editor else { return }
        perform(.cancelling) { [self] in
            try await store.discard(editor.draft)
            self.editor = nil
            path = []
        }
    }

    private func reporter(duration: Double) -> @Sendable (Double) -> Void {
        let id = UUID()
        progressID = id
        progress = 0
        return { [weak self] elapsed in
            Task { @MainActor in
                guard let self, self.progressID == id, duration > 0 else { return }
                self.progress = max(self.progress ?? 0, min(0.99, elapsed / duration))
            }
        }
    }

    func analyze(_ session: ReplaySession, keepOriginal: Bool = false) {
        perform(.analyzing) { [self] in
            let analysis: Analysis
            if keepOriginal, let original = session.originalAnalysis {
                analysis = original
            } else {
                analysis = try await Replay.analyze(
                    session.draft.movie, nominalFPS: session.info.fps,
                    regions: session.regions, settings: session.settings, frameHeight: session.info.height,
                    progress: reporter(duration: session.info.duration * session.settings.timeScale))
                if session.settings.timeScale == 1, let hint = analysis.slowMotionHint {
                    session.originalAnalysis = analysis
                    session.slowMotionHint = hint
                    return
                }
            }
            let run = try await store.commit(
                session.draft, recording: session.info, details: session.details,
                analysis: analysis, appVersion: appVersion)
            try await review(run)
        }
    }

    func refreshRecovery() {
        do { pending = try SavedCapture.pending(in: captureDirectory) }
        catch { problem = error.localizedDescription }
    }

    func discardCapture(_ capture: SavedCapture) {
        do {
            try capture.removeTemporaryFiles()
            refreshRecovery()
        } catch { problem = error.localizedDescription }
    }

    func finishLive(_ saved: SavedCapture) {
        perform(.analyzing) { [self] in
            let run = try await saved.analyze(in: store, appVersion: appVersion, progress: reporter(duration: 1))
            discardCapture(saved)
            try await review(run)
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private func review(_ run: TestRun) async throws {
        try await refreshLibrary()
        editor = nil
        path = [.review(run.id)]
    }

    func reprocess(_ run: TestRun, settings: DetectionSettings, regions: FrameRegions) {
        perform(.analyzing) { [self] in
            try await Replay.reprocess(run, settings: settings, regions: regions, in: store,
                progress: reporter(duration: run.recording.duration * settings.timeScale))
            try await refreshLibrary()
        }
    }

    func save(_ run: TestRun) async throws {
        let bytes = try await store.save(run)
        if let index = entries.firstIndex(where: { $0.id == run.id }) {
            entries[index] = LibraryEntry(run: run, movie: entries[index].movie, bytes: bytes)
        }
    }

    func delete(_ ids: Set<String>) {
        let targets = entries.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        perform(.deleting) { [self] in
            var removed = Set<String>()
            var failures = [String]()
            for entry in targets {
                do {
                    try await store.delete(entry.run)
                    ReviewMovie.discardCache(for: entry.movie)
                    removed.insert(entry.id)
                } catch {
                    failures.append("\(entry.run.displayTitle) — \(error.localizedDescription)")
                }
            }
            entries.removeAll { removed.contains($0.id) }
            if !removed.isEmpty { path = [] }
            if !failures.isEmpty {
                problem = "Deleted \(removed.count) of \(targets.count) runs.\n" + failures.joined(separator: "\n")
            }
        }
    }
}
