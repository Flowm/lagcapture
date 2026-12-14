import Foundation

public struct RunDraft: Sendable, Identifiable {
    public let id: String
    public let createdAt: Date
    fileprivate let directory: URL
    public var movie: URL { directory.appending(path: "recording.mov") }
}

public struct LibraryEntry: Identifiable, Sendable {
    public let run: TestRun
    public let movie: URL
    public let bytes: Int64
    public var id: String { run.id }

    public init(run: TestRun, movie: URL, bytes: Int64) {
        self.run = run
        self.movie = movie
        self.bytes = bytes
    }
}

/// Serialize scans and writes. Only complete packages have the .lagrun extension.
public actor RunStore {
    private let root: URL
    private let files = FileManager.default

    public init(root: URL) { self.root = root }

    public func begin(at date: Date = Date()) throws -> RunDraft {
        let stamp = date.ISO8601Format(
            .iso8601.year().month().day().time(includingFractionalSeconds: false)
                .timeZone(separator: .omitted).dateSeparator(.omitted).timeSeparator(.omitted))
        let id = stamp + "-" + UUID().uuidString.prefix(8).lowercased()
        let directory = root.appending(path: ".pending-" + id, directoryHint: .isDirectory)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        return RunDraft(id: id, createdAt: date, directory: directory)
    }

    public func copy(_ source: URL, into draft: RunDraft) throws {
        let granted = source.startAccessingSecurityScopedResource()
        defer { if granted { source.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        try files.copyItem(at: source, to: draft.movie)
        try Task.checkCancellation()
    }

    public func discard(_ draft: RunDraft) throws {
        if files.fileExists(atPath: draft.directory.path) { try files.removeItem(at: draft.directory) }
    }

    /// Call once at startup, before accepting new imports.
    public func clearInterruptedImports() throws {
        guard files.fileExists(atPath: root.path) else { return }
        for item in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        where item.lastPathComponent.wholeMatch(of: /\.pending-\d{8}T\d{6}Z-[a-f0-9]{8}/) != nil {
            try files.removeItem(at: item)
        }
    }

    public func commit(
        _ draft: RunDraft, recording: RecordingInfo, details: RunDetails,
        analysis: Analysis, appVersion: String
    ) throws -> TestRun {
        let run = TestRun(
            draft: draft, appVersion: appVersion, recording: recording, details: details,
            analysis: analysis)
        guard try isMovie(draft.movie) else { throw CocoaError(.fileReadCorruptFile) }
        try write(run, in: draft.directory)
        try Task.checkCancellation()
        try files.moveItem(at: draft.directory, to: folder(run))
        return run
    }

    @discardableResult public func save(_ run: TestRun) throws -> Int64 {
        let directory = try folder(run)
        let size = try movie(for: run).resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        return try Int64(size + write(run, in: directory))
    }

    public func movie(for run: TestRun) throws -> URL {
        try folder(run).appending(path: "recording.mov")
    }

    public func replaceAnalysis(for run: TestRun, with analysis: Analysis) throws {
        var updated = run
        updated.replaceAnalysis(analysis)
        try save(updated)
    }

    public func delete(_ run: TestRun) throws {
        try files.removeItem(at: folder(run))
    }

    public func library() throws -> [LibraryEntry] {
        try scanLibrary().entries
    }

    public func scanLibrary() throws -> (entries: [LibraryEntry], unreadable: [String]) {
        var unreadable: [String] = []
        guard files.fileExists(atPath: root.path) else { return ([], []) }
        let folders = try files.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles)
        var entries: [LibraryEntry] = []
        for url in folders where url.pathExtension == "lagrun" {
            let json = url.appending(path: "run.json")
            let movie = url.appending(path: "recording.mov")
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                (try? isMovie(movie)) == true,
                let data = try? Data(contentsOf: json),
                let run = try? JSONDecoder().decode(TestRun.self, from: data),
                run.formatVersion == 1, (try? folder(run).lastPathComponent) == url.lastPathComponent,
                let size = try? movie.resourceValues(forKeys: [.fileSizeKey]).fileSize
            else {
                unreadable.append(url.lastPathComponent)
                continue
            }
            entries.append(LibraryEntry(run: run, movie: movie, bytes: Int64(size) + Int64(data.count)))
        }
        return (entries.sorted { $0.run.createdAt > $1.run.createdAt }, unreadable.sorted())
    }

    private func isMovie(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        return values.isRegularFile == true && (values.fileSize ?? 0) > 0
    }

    private func folder(_ run: TestRun) throws -> URL {
        guard run.id.wholeMatch(of: /\d{8}T\d{6}Z-[a-f0-9]{4,8}/) != nil else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return root.appending(path: run.id + ".lagrun", directoryHint: .isDirectory)
    }

    @discardableResult private func write(_ run: TestRun, in directory: URL) throws -> Int {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(run)
        try Task.checkCancellation()
        try data.write(to: directory.appending(path: "run.json"), options: .atomic)
        return data.count
    }
}
