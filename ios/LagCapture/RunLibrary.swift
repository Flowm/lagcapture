import LagCaptureCore
import LagCaptureMedia
import SwiftUI

enum Route: Hashable {
    case editor
    case review(String)
    case player(String)
    case compare([String])
    case live, diagnostics
}

enum ImportSource {
    case file(URL)
    case photos(String)
}

@Observable
final class ReplaySession {
    let draft: RunDraft
    let info: RecordingInfo
    var regions: FrameRegions
    var settings = DetectionSettings()
    var details = RunDetails()
    var suggestedScale: Double?
    var originalAnalysis: Analysis?

    init(draft: RunDraft, info: RecordingInfo) {
        self.draft = draft
        self.info = info
        self.regions = Self.initialRegions(width: info.width, height: info.height)
    }

    static func initialRegions(width: Int, height: Int) -> FrameRegions {
        let w = max(1, width * 3 / 8)
        let h = max(1, height / 6)
        func region(center: Int) -> FrameRegion {
            FrameRegion(x: min(width - w, max(0, center - w / 2)), y: (height - h) / 2, width: w, height: h)
        }
        return FrameRegions(input: region(center: width / 4), response: region(center: width * 3 / 4))
    }
}

@Observable
final class RunLibrary {
    let store: RunStore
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
    var ready = false
    private var work: Task<Void, Never>?

    init() {
        var root = URL.documentsDirectory.appending(path: "Runs", directoryHint: .isDirectory)
        #if DEBUG
            if let testID = Self.testID {
                root = URL.applicationSupportDirectory.appending(path: "Tests-\(testID.uuidString)")
            }
        #endif
        store = RunStore(root: root)
    }

    #if DEBUG
        static var testID: UUID? {
            UserDefaults.standard.string(forKey: "LAGCAPTURE_UI_TEST_ID").flatMap(UUID.init(uuidString:))
        }
    #endif

    func launch() async {
        guard !ready else { return }
        do {
            try await store.clearInterruptedImports()
            entries = try await store.library()
        } catch { problem = error.localizedDescription }
        ready = true
    }

    private func perform(_ activity: Activity, _ operation: @escaping () async throws -> Void) {
        guard work == nil else { return }
        self.activity = activity
        work = Task {
            defer {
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
                case .photos(let id):
                    date = try await PhotoRecording.copyOriginal(identifier: id, to: draft.movie)
                    timing = .photosOriginal
                }
                try Task.checkCancellation()
                let info = try await Replay.info(for: draft.movie, source: timing, originalDate: date)
                try Task.checkCancellation()
                let session = ReplaySession(draft: draft, info: info)
                session.details.title = title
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

    func analyze(_ session: ReplaySession, keepOriginal: Bool = false) {
        perform(.analyzing) { [self] in
            let analysis: Analysis
            if keepOriginal, let original = session.originalAnalysis {
                analysis = original
            } else {
                analysis = try await Replay.analyze(
                    session.draft.movie, nominalFPS: session.info.fps,
                    regions: session.regions, settings: session.settings)
                if session.settings.timeScale == 1, let scale = analysis.suggestedTimeScale {
                    session.originalAnalysis = analysis
                    session.suggestedScale = scale
                    return
                }
            }
            let run = try await store.commit(
                session.draft, recording: session.info, details: session.details,
                analysis: analysis, appVersion: appVersion)
            try await review(run)
        }
    }

    func finishLive(_ saved: SavedCapture) {
        perform(.analyzing) { [self] in
            let run = try await saved.analyze(in: store, appVersion: appVersion)
            try? FileManager.default.removeItem(at: saved.url)
            try await review(run)
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private func review(_ run: TestRun) async throws {
        entries = try await store.library()
        editor = nil
        path = [.review(run.id)]
    }

    func reprocess(_ run: TestRun, settings: DetectionSettings, regions: FrameRegions) {
        perform(.analyzing) { [self] in
            try await Replay.reprocess(run, settings: settings, regions: regions, in: store)
            entries = try await store.library()
        }
    }

    func save(_ run: TestRun) async throws {
        try await store.save(run)
        entries = try await store.library()
    }

    func delete(_ run: TestRun) {
        perform(.deleting) { [self] in
            try await store.delete(run)
            entries.removeAll { $0.id == run.id }
            path = []
        }
    }
}
