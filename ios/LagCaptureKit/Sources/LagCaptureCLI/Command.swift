import Foundation
import LagCaptureCore
import LagCaptureMedia

struct UsageError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct RegionFile: Decodable {
    let regions: FrameRegions
    let actuationPoint: Double?
}

private struct Options {
    let video: URL
    let regions: FrameRegions?
    var settings = DetectionSettings()
    var fps: Double?
    var json = false
    var exclusions: Set<Int> = []

    init(_ arguments: [String]) throws {
        guard arguments.count >= 2, arguments[0] == "analyze" else { throw UsageError(Command.help) }
        video = URL(filePath: arguments[1])
        var args = arguments.dropFirst(2).makeIterator()
        var regionFile: RegionFile?
        var automatic = false
        var point: Double?
        func number(_ value: String) throws -> Double {
            guard let n = Double(value), n.isFinite else { throw UsageError("Invalid number: \(value)") }
            return n
        }
        while let flag = args.next() {
            if flag == "--json" {
                json = true
                continue
            }
            guard let value = args.next() else { throw UsageError("Missing value for \(flag)") }
            switch flag {
            case "--regions":
                automatic = value == "auto"
                regionFile = automatic ? nil : try Self.parseRegions(value)
            case "--actuation":
                switch value {
                case "mechanical": point = 0.5
                case "mouse", "gamepad": point = 0.9
                default: point = try number(value)
                }
            case "--input-sensitivity": settings.inputSensitivity = try number(value)
            case "--response-sensitivity": settings.responseSensitivity = try number(value)
            case "--time-scale": settings.timeScale = try number(value)
            case "--fps": fps = try number(value)
            case "--exclude":
                guard let index = Int(value), index >= 1 else { throw UsageError("Press numbers start at 1.") }
                exclusions.insert(index)
            default: throw UsageError("Unknown option: \(flag)")
            }
        }
        guard automatic || regionFile != nil else { throw UsageError("Specify --regions.\n" + Command.help) }
        regions = regionFile?.regions
        settings.actuationPoint = point ?? regionFile?.actuationPoint ?? settings.actuationPoint
    }

    private static func parseRegions(_ value: String) throws -> RegionFile {
        if FileManager.default.fileExists(atPath: value) {
            let data = try Data(contentsOf: URL(filePath: value))
            do { return try JSONDecoder().decode(RegionFile.self, from: data) } catch {
                throw UsageError("Expected a JSON object with regions.input and regions.response rectangles.")
            }
        }
        let pair = value.split(separator: ":", omittingEmptySubsequences: false)
        guard pair.count == 2 else { throw UsageError("Use a regions JSON file or x,y,w,h:x,y,w,h.") }
        func rectangle(_ text: Substring) throws -> FrameRegion {
            let fields = text.split(separator: ",", omittingEmptySubsequences: false)
            let numbers = fields.compactMap { Int($0) }
            guard fields.count == 4, numbers.count == 4 else { throw UsageError("Invalid rectangle: \(text)") }
            return FrameRegion(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        }
        return try RegionFile(
            regions: FrameRegions(input: rectangle(pair[0]), response: rectangle(pair[1])),
            actuationPoint: nil)
    }
}

@main
struct Command {
    static let help = """
        lagcapture analyze <video> --regions <auto|file.json|x,y,w,h:x,y,w,h> [options]
          Input first, Response second, in encoded pixels. JSON may specify actuationPoint.
          --actuation mechanical|mouse|gamepad|<fraction in (0,1]>   Default mouse
          --input-sensitivity <0...1>    --response-sensitivity <0...1>   Default 0.75
          --fps <nominal file fps>       --time-scale <positive multiplier>   Default 1
          --exclude <Press number>       Repeat to omit Measurements from statistics
          --json                         Machine-readable report in seconds
        """

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--help") {
            print(help)
            return
        }
        do {
            let options = try Options(arguments)
            let fps: Double
            if let rate = options.fps {
                fps = rate
            } else {
                fps = try await RecordingInspector.nominalFPS(options.video)
            }
            let regions: FrameRegions
            if let manual = options.regions {
                regions = manual
            } else if let detected = try await Replay.discoverRegions(options.video) {
                regions = detected
                if !options.json {
                    for (label, r) in [("Input", regions.input), ("Response", regions.response)] {
                        print("\(label) · \(r.x),\(r.y),\(r.width),\(r.height)")
                    }
                }
            } else {
                throw UsageError("No repeated press and screen change found. Specify --regions manually.")
            }
            var analysis = try await Replay.analyze(
                options.video, nominalFPS: fps, regions: regions, settings: options.settings)
            for index in options.exclusions.sorted() {
                guard analysis.presses.indices.contains(index - 1),
                    case .measurement = analysis.presses[index - 1].outcome
                else { throw UsageError("Press \(index) is not a Measurement.") }
                analysis.presses[index - 1].excluded = true
            }
            let report = Report(
                analysis: analysis, summary: analysis.summary, nominalFPS: fps, timeScale: options.settings.timeScale)
            if options.json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                print(String(decoding: try encoder.encode(report), as: UTF8.self))
            } else {
                report.display()
            }
        } catch {
            let message: String
            switch error {
            case AnalysisError.invalidSettings: message = "Actuation must be in (0, 1] and Sensitivity in [0, 1]."
            case AnalysisError.emptyRecording: message = "No video frames found."
            case FrameClock.InvalidTiming.invalidRate: message = "Specify a positive nominal rate with --fps."
            case FrameClock.InvalidTiming.invalidScale: message = "Time Scale must be positive."
            case FrameClock.InvalidTiming.invalidTimestamp:
                message = "Video timestamps must increase in presentation order."
            default: message = error.localizedDescription
            }
            FileHandle.standardError.write(Data("lagcapture: \(message)\n".utf8))
            exit(1)
        }
    }
}
