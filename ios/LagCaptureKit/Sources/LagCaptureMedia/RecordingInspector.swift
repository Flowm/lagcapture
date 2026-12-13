import AVFoundation
import LagCaptureCore

public enum DiagnosticError: LocalizedError {
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let message): message
        }
    }
}

public enum RecordingInspector {
    public static func nominalFPS(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw DiagnosticError.unavailable("This file has no video track.")
        }
        let rate = try await track.load(.nominalFrameRate)
        return Double(rate)
    }

    public static func inspect(_ url: URL, expectedFPS: Double? = nil) async throws -> FrameTiming {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw DiagnosticError.unavailable("This file has no video track.")
        }
        let nominal = try await track.load(.nominalFrameRate)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else {
            throw DiagnosticError.unavailable("The video track cannot be read.")
        }
        let provider = reader.outputProvider(for: output)
        try reader.start()
        var timestamps: [Double] = []
        while let buffer = try await provider.next() {
            try Task.checkCancellation()
            // AVAssetReader also emits timing markers with no video samples.
            guard buffer.sampleCount > 0 else { continue }
            timestamps.append(buffer.presentationTimeStamp.seconds)
        }
        guard reader.status == .completed else {
            throw reader.error ?? DiagnosticError.unavailable("Reading stopped before the end of the video.")
        }
        do {
            return try FrameTiming(timestamps: timestamps, nominalFPS: expectedFPS ?? Double(nominal))
        } catch {
            throw DiagnosticError.unavailable(
                "The video needs a known frame rate and at least two distinct, valid timestamps.")
        }
    }
}
