import Foundation
import Testing

/// Allow either a short fixture name or the original export with its private timestamp.
func referenceMovie(in directory: URL, id: String) throws -> URL {
    let files = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
    let matches = files.filter { url in
        let stem = url.deletingPathExtension().lastPathComponent
        return url.pathExtension.lowercased() == "mov" && (stem == id || stem.hasSuffix("-" + id))
            && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
    try #require(matches.count == 1, "Expected exactly one movie for \(id) in LAGCAPTURE_REFERENCE_DIR")
    return matches[0]
}
