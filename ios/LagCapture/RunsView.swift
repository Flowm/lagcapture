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
    var hasTitle: Bool {
        !details.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var displayTitle: String {
        if hasTitle { return details.title }
        return recording.source == .liveCamera ? "Live run" : "Imported video"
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
    @State private var editMode = EditMode.inactive
    @State private var chosen: [String] = []
    @State private var deleting: Set<String>?
    @State private var discarding: SavedCapture?

    private var choosing: Bool { editMode.isEditing }
    private var allSelected: Bool { chosen.count == library.entries.count }
    private var canCompare: Bool { (2...6).contains(chosen.count) }

    // List supplies an unordered set. Preserve tap order for Compare and use
    // display order for rows added together by a gesture or Select All.
    private var runSelection: Binding<Set<String>> {
        Binding(
            get: { Set(chosen) },
            set: { ids in
                let added = ids.subtracting(chosen)
                chosen.removeAll { !ids.contains($0) }
                chosen.append(contentsOf: library.entries.lazy.map(\.id).filter { added.contains($0) })
            })
    }

    private func endSelection() {
        editMode = .inactive
        chosen.removeAll()
    }

    var body: some View {
        NavigationStack(path: $library.path) {
            List(selection: choosing ? runSelection : nil) {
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
                if !choosing && !library.unreadable.isEmpty {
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
                    } actions: {
                        Button("Start tutorial", systemImage: "play.circle") {
                            library.path.append(.tutorial)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.top, 20)
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(library.entries) { entry in
                            if choosing {
                                RunRow(entry: entry, baseline: canCompare && chosen.first == entry.id)
                                    .accessibilityIdentifier("Run row " + entry.id)
                                    .tag(entry.id)
                            } else {
                                NavigationLink(value: Route.review(entry.id)) {
                                    RunRow(entry: entry)
                                }
                                .swipeActions(allowsFullSwipe: false) {
                                    Button("Delete", role: .destructive) { deleting = [entry.id] }
                                }
                            }
                        }
                    } header: {
                        Text("Recent runs")
                    } footer: {
                        if choosing {
                            Text("Select 2–6 runs to compare, or any number to delete. The first run you select is the baseline.")
                        }
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .navigationTitle(choosing ? (chosen.isEmpty ? "Select Runs" : "\(chosen.count) Selected") : "Runs")
            .navigationBarTitleDisplayMode(choosing ? .inline : .large)
            .toolbar { runToolbar }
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
                case .privacy: PrivacyView()
                case .support: SupportView()
                case .tutorial:
                    TutorialView { library.start(.demo(.gameMode)) }
                case .live: LiveView(library: library)
                }
            }
            .alert(
                (deleting?.count ?? 0) == 1
                    ? "Delete this run and its recording?"
                    : "Delete \(deleting?.count ?? 0) runs and their recordings?",
                isPresented: Binding(
                    get: { deleting != nil }, set: { if !$0 { deleting = nil } }
                ), presenting: deleting
            ) { ids in
                Button(ids.count == 1 ? "Delete Run" : "Delete \(ids.count) Runs", role: .destructive) {
                    endSelection()
                    library.delete(ids)
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This can’t be undone. Original videos imported from Photos or Files are kept.")
            }
            .alert("Discard this unfinished recording?", isPresented: Binding(
                get: { discarding != nil }, set: { if !$0 { discarding = nil } }
            ), presenting: discarding) { capture in
                Button("Delete recording", role: .destructive) { library.discardCapture(capture) }
                Button("Cancel", role: .cancel) {}
            } message: { capture in
                Text("The recording from \(capture.date.formatted()) will be permanently deleted.")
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
                            Text(progress.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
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
            "Couldn’t complete the action",
            isPresented: Binding(
                get: { library.problem != nil }, set: { if !$0 { library.problem = nil } }
            )
        ) {
            Button("OK") {}
        } message: {
            Text(library.problem ?? "")
        }
    }

    @ToolbarContentBuilder private var runToolbar: some ToolbarContent {
        if choosing {
            ToolbarItem(placement: .topBarLeading) {
                Button(allSelected ? "Deselect All" : "Select All") {
                    runSelection.wrappedValue = allSelected ? [] : Set(library.entries.map(\.id))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Cancel", role: .cancel) { withAnimation { endSelection() } }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Compare") {
                    library.path.append(.compare(chosen))
                    endSelection()
                }
                .disabled(!canCompare)
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    deleting = Set(chosen)
                }
                .disabled(chosen.isEmpty)
            }
        } else {
            ToolbarItemGroup(placement: .topBarLeading) {
                NavigationLink(value: Route.diagnostics) {
                    Label("Diagnostics", systemImage: "gauge.with.dots.needle.67percent")
                }
                NavigationLink(value: Route.privacy) {
                    Label("Privacy", systemImage: "hand.raised")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: Route.support) {
                    Label("Support", systemImage: "questionmark.circle")
                }
            }
            if !library.entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Select") { withAnimation { editMode = .active } }
                }
            }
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
                Section("Try a demo") {
                    ForEach(DemoRecording.allCases, id: \.self) { demo in
                        Button(demo.rawValue, systemImage: "play.rectangle") { library.start(.demo(demo)) }
                    }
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
    // Outside selection mode the date can use the full row.
    var baseline: Bool?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let run = entry.run
        let stats = run.analysis.summary.statistics
        VStack(alignment: .leading, spacing: 6) {
            let heading = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            heading {
                Text(run.displayTitle).font(.headline).foregroundStyle(.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                if !typeSize.isAccessibilitySize { Spacer() }
                Text(stats.map { milliseconds($0.median) } ?? "—")
                    .font(.headline.monospacedDigit()).foregroundStyle(Color.lagoon)
            }
            if run.details.isDemo == true { Text("Simulated recording").foregroundStyle(.secondary) }
            let date = Text(run.createdAt.formatted(date: .abbreviated, time: .shortened))
            if let baseline {
                // Reserve the same space when the baseline moves or Compare becomes unavailable.
                let badge = Text("Baseline")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.lagoon)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.lagoon.opacity(0.12), in: Capsule())
                    .opacity(baseline ? 1 : 0)
                    .accessibilityLabel("Comparison baseline")
                    .accessibilityHidden(!baseline)
                ViewThatFits(in: .horizontal) {
                    HStack { date; Spacer(); badge }
                    VStack(alignment: .leading, spacing: 6) { date; badge }
                }
            } else {
                date
            }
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
