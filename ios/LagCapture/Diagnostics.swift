import Foundation
import LagCaptureCore
import LagCaptureMedia
import Observation
import UIKit

@Observable
final class Diagnostics {
    enum Phase: Equatable {
        case idle, starting, recording, saving, importing, inspecting

        var message: String {
            switch self {
            case .idle: "Ready"
            case .starting: "Starting camera…"
            case .recording: "Recording"
            case .saving: "Saving Recording…"
            case .importing: "Loading original from Photos…"
            case .inspecting: "Reading frame timestamps…"
            }
        }
    }

    private(set) var phase = Phase.idle
    private(set) var metrics: CaptureMetrics?
    private(set) var timing: FrameTiming?
    private(set) var source = ""
    var problem: String?
    private var camera: CameraDiagnostic?

    func record() async {
        guard phase == .idle else { return }
        phase = .starting
        defer {
            phase = .idle
            camera = nil
        }
        guard CameraDiagnostic.hasCamera else {
            problem = "This test needs a rear camera on an iPhone. You can still inspect a video."
            return
        }
        guard await CameraDiagnostic.requestAccess() else {
            problem = "Allow camera access in Settings to record video."
            return
        }
        let idleTimerWasDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = idleTimerWasDisabled }
        let camera = CameraDiagnostic()
        self.camera = camera
        let url = URL.documentsDirectory.appending(path: "Camera-\(UUID()).mov")
        clearResults()
        do {
            for try await update in camera.record(to: url) {
                if phase == .starting { phase = .recording }
                metrics = update
            }
            try await inspect(url, source: "Camera · 1080p HEVC", expectedFPS: 240)
        } catch {
            problem = error.localizedDescription
        }
    }

    func stop() {
        guard phase == .recording else { return }
        phase = .saving
        camera?.stop()
    }

    func readPhoto(_ identifier: String?) async {
        guard phase == .idle else { return }
        guard let identifier else {
            problem = "Photos did not provide a video identifier. Check access to this video in Settings."
            return
        }
        phase = .importing
        defer { phase = .idle }
        clearResults()
        let url = URL.documentsDirectory.appending(path: "Photos-\(UUID()).mov")
        do {
            try await PhotoRecording.copyOriginal(identifier: identifier, to: url)
            try await inspect(url, source: "Photos · original resource")
        } catch {
            problem = error.localizedDescription
        }
    }

    func readFile(_ url: URL) async {
        guard phase == .idle else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access { url.stopAccessingSecurityScopedResource() }
            phase = .idle
        }
        clearResults()
        do {
            try await inspect(url, source: url.lastPathComponent)
        } catch {
            problem = error.localizedDescription
        }
    }

    private func clearResults() {
        timing = nil
        metrics = nil
        problem = nil
    }

    private func inspect(_ url: URL, source: String, expectedFPS: Double? = nil) async throws {
        phase = .inspecting
        self.source = source
        timing = try await RecordingInspector.inspect(url, expectedFPS: expectedFPS)
    }
}
