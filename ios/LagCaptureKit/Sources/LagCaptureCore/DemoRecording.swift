/// The tutorial demo and the slower comparison fixture share the same scene.
public enum DemoRecording: String, CaseIterable, Sendable {
    case standard = "Standard"
    case gameMode = "Game Mode"

    public var resource: String {
        switch self {
        case .standard: "DemoStandard"
        case .gameMode: "DemoGameMode"
        }
    }

    public static let regions = FrameRegions(
        input: FrameRegion(x: 96, y: 120, width: 144, height: 128),
        response: FrameRegion(x: 414, y: 116, width: 142, height: 126))

    public static var settings: DetectionSettings {
        var settings = DetectionSettings()
        settings.actuationPoint = 0.5
        return settings
    }
}
