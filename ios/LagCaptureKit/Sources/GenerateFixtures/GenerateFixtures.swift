import Foundation
import LagCaptureFixtures

@main
struct GenerateFixtures {
    static func main() async throws {
        guard CommandLine.arguments.count == 2 else {
            print("Usage: lagcapture-fixtures <output-directory>")
            exit(2)
        }
        let directory = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        for fps in [60, 120, 240] {
            for scenario in [
                Scenario(fps: fps, seed: 20_261_213),
                Scenario(fps: fps, seed: 0, pattern: CalibrationPattern()),
            ] {
                let kind = scenario.pattern == nil ? "button" : "calibration"
                let base = directory.appending(path: "\(kind)-\(fps)")
                try await FixtureWriter.write(scenario, to: base.appendingPathExtension("mov"))
                try encoder.encode(scenario).write(to: base.appendingPathExtension("json"), options: .atomic)
                print("\(base.lastPathComponent) · \(scenario.frameCount) frames")
            }
        }
    }
}
