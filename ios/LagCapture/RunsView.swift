import LagCaptureCore
import LagCaptureMedia
import PhotosUI
import SwiftUI

extension Color {
    static let lagoon = Color(
        uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.26, green: 0.90, blue: 0.79, alpha: 1)
                : UIColor(red: 0, green: 0.43, blue: 0.40, alpha: 1)
        })
}

extension TestRun {
    var displayTitle: String {
        details.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Run · " + createdAt.formatted(date: .abbreviated, time: .shortened) : details.title
    }
}

func milliseconds(_ value: Double) -> String {
    (value * 1000).formatted(.number.precision(.fractionLength(2))) + " ms"
}

struct RunsView: View {
    @State private var library = RunLibrary()
    @State private var filePicker = false
    @State private var photoPicker = false
    @State private var selection: PhotosPickerItem?
    @State private var choosing = false
    @State private var chosen: [String] = []
    @State private var deleting: TestRun?
    @State private var discarding: SavedCapture?

    var body: some View {
        NavigationStack(path: $library.path) {
            List {
                if !choosing {
                    actions
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .disabled(!library.ready)
                }
                if !choosing && !library.pending.isEmpty {
                    Section("Unfinished recordings") {
                        ForEach(library.pending, id: \.url) { capture in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(capture.date.formatted()).font(.headline)
                                if !capture.details.title.isEmpty { Text(capture.details.title) }
                                if capture.capture.incomplete == true {
                                    Text("Recording interrupted. The movie may be incomplete.").font(.caption)
                                }
                                HStack {
                                    Button("Recover recording") { library.finishLive(capture) }
                                    Spacer()
                                    Button("Discard", role: .destructive) { discarding = capture }
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if !library.unreadable.isEmpty {
                    DisclosureGroup("Unreadable runs (\(library.unreadable.count))") {
                        Text("These folders are still in Files. Check for missing movies or a newer app version.")
                        ForEach(library.unreadable, id: \.self) { Text($0).font(.caption) }
                    }
                }
                if library.entries.isEmpty && library.ready && library.pending.isEmpty {
                    ContentUnavailableView {
                        Label("No runs yet", systemImage: "waveform.path.ecg.rectangle")
                            .symbolRenderingMode(.hierarchical).foregroundStyle(Color.lagoon)
                    } description: {
                        Text("Capture or import a video that shows both the button and the screen.")
                    }
                    .padding(.top, 44)
                    .listRowBackground(Color.clear)
                } else {
                    Section("Recent runs") {
                        ForEach(library.entries) { entry in
                            if choosing {
                                Button {
                                    if let position = chosen.firstIndex(of: entry.id) {
                                        chosen.remove(at: position)
                                    } else if chosen.count < 6 {
                                        chosen.append(entry.id)
                                    }
                                } label: {
                                    HStack {
                                        if let position = chosen.firstIndex(of: entry.id) {
                                            Text("\(position+1)").bold().foregroundStyle(.white)
                                                .frame(width: 26, height: 26).background(Color.lagoon, in: Circle())
                                        } else {
                                            Image(systemName: "circle").font(.title2)
                                        }
                                        RunRow(entry: entry)
                                    }.contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(chosen.count == 6 && !chosen.contains(entry.id))
                                .accessibilityIdentifier("Select " + entry.run.displayTitle)
                            } else {
                                NavigationLink(value: Route.review(entry.id)) {
                                    RunRow(entry: entry)
                                }
                                .swipeActions {
                                    Button("Delete", role: .destructive) { deleting = entry.run }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(choosing ? "Select 2–6 runs" : "Runs")
            .safeAreaInset(edge: .bottom) {
                if choosing {
                    Button("Compare (\(chosen.count))") {
                        library.path.append(.compare(chosen))
                        chosen.removeAll()
                        choosing = false
                    }.buttonStyle(.borderedProminent).controlSize(.large).disabled(chosen.count < 2)
                        .padding()
                }
            }
            .toolbar {
                if library.entries.count >= 2 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(choosing ? "Cancel" : "Compare") {
                            chosen.removeAll()
                            choosing.toggle()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Route.diagnostics) {
                        Label("Diagnostics", systemImage: "gauge.with.dots.needle.67percent")
                    }
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .editor:
                    if let session = library.editor { EditorView(session: session, library: library) }
                case .review(let id):
                    if let entry = library.entries.first(where: { $0.id == id }) {
                        ReviewView(entry: entry, library: library)
                    }
                case .player(let id, let press):
                    if let entry = library.entries.first(where: { $0.id == id }) {
                        ReviewPlayer(run: entry.run, library: library, initialPress: press)
                    }
                case .compare(let ids):
                    CompareView(entries: ids.compactMap { id in library.entries.first { $0.id == id } })
                case .diagnostics: DiagnosticsView()
                case .live: LiveView(library: library)
                }
            }
            .confirmationDialog(
                "Delete this run and its Recording?",
                isPresented: Binding(
                    get: { deleting != nil }, set: { if !$0 { deleting = nil } }
                ), titleVisibility: .visible, presenting: deleting
            ) { run in
                Button("Delete Run", role: .destructive) { library.delete(run) }
            }
            .confirmationDialog("Discard this unfinished recording?", isPresented: Binding(
                get: { discarding != nil }, set: { if !$0 { discarding = nil } }
            ), titleVisibility: .visible, presenting: discarding) { capture in
                Button("Delete recording", role: .destructive) { library.discardCapture(capture) }
            }
            .onChange(of: library.path) { _, path in
                if path.isEmpty { library.refreshRecovery() }
            }
            .fileImporter(isPresented: $filePicker, allowedContentTypes: [.movie]) { result in
                switch result {
                case .success(let url): library.start(.file(url))
                case .failure(let error): library.problem = error.localizedDescription
                }
            }
            .photosPicker(isPresented: $photoPicker, selection: $selection, matching: .videos, photoLibrary: .shared())
            .onChange(of: selection) { _, item in
                guard let item else { return }
                selection = nil
                guard let id = item.itemIdentifier else {
                    library.problem = "Allow access to this video in Photos settings."
                    return
                }
                library.start(.photos(id))
            }
        }
        .tint(.lagoon)
        .task { await library.launch() }
        .disabled(library.activity != nil)
        .overlay {
            if let activity = library.activity {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea()
                    VStack(spacing: 16) {
                        if let progress = library.progress {
                            ProgressView(value: progress).frame(width: 180)
                            Text(progress.formatted(.percent)).monospacedDigit()
                        } else {
                            ProgressView()
                        }
                        Text(activity.rawValue).font(.headline)
                        if activity == .preparing || activity == .analyzing {
                            Button("Cancel") { library.cancelTask() }
                        }
                    }
                    .padding(28)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                }
            }
        }
        .alert(
            "Couldn’t complete the run",
            isPresented: Binding(
                get: { library.problem != nil }, set: { if !$0 { library.problem = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(library.problem ?? "")
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                library.path.append(.live)
            } label: {
                Label("New Live Run", systemImage: "video.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            Menu {
                Button("Photos", systemImage: "photo.on.rectangle") { photoPicker = true }
                Button("Files", systemImage: "folder") { filePicker = true }
                if let url = Bundle.main.url(forResource: "UITestCalibration", withExtension: "mov") {
                    Button("Try demo", systemImage: "play.rectangle") { library.start(.demo(url)) }
                }
                #if DEBUG
                    if RunLibrary.testID != nil,
                        let url = Bundle.main.url(forResource: "UITestCalibration", withExtension: "mov")
                    {
                        Button("Calibration fixture") { library.start(.file(url)) }
                    }
                #endif
            } label: {
                Label("Import Video", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .labelStyle(.titleAndIcon)
        .font(.headline)
        .controlSize(.large)
        .padding(.vertical, 4)
    }
}

private struct RunRow: View {
    let entry: LibraryEntry

    var body: some View {
        let run = entry.run
        let stats = run.analysis.summary.statistics
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(run.displayTitle).font(.headline).foregroundStyle(.primary).lineLimit(1)
                Spacer()
                Text(stats.map { milliseconds($0.median) } ?? "—")
                    .font(.headline.monospacedDigit()).foregroundStyle(Color.lagoon)
            }
            if run.details.isDemo == true { Text("Synthetic calibration").foregroundStyle(.secondary) }
            Text(run.createdAt.formatted(date: .abbreviated, time: .shortened))
            HStack {
                Text("\(stats?.count ?? 0) measurements")
                Text("·")
                Text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
