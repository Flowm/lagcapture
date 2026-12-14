import Foundation
import LagCaptureFixtures

@main
struct GenerateFixtures {
    static func main() async throws {
        var arguments = CommandLine.arguments.dropFirst()
        let demos = arguments.first == "--demos"
        if demos { arguments.removeFirst() }
        guard arguments.count == 1, let path = arguments.first, !path.isEmpty, !path.hasPrefix("--") else {
            print("Usage: lagcapture-fixtures [--demos] <output-directory>")
            exit(2)
        }
        let directory = URL(filePath: path, directoryHint: .isDirectory)
        if demos {
            try await DemoMovies.generate(in: directory)
            return
        }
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
