import LagCaptureCore
import LagCaptureMedia
import SwiftUI

enum ImportSource {
    case file(URL)
    case photos(String)
    case demo(DemoRecording)
}

extension DemoRecording {
    func movieURL() throws -> URL {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "mov") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }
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
